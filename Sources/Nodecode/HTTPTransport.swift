import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// HTTP request verb.
public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case delete = "DELETE"
}

/// Outbound HTTP request passed to an ``HTTPTransport``.
public struct HTTPRequest: Sendable, Equatable {
    public var method: HTTPMethod
    public var url: URL
    public var headers: [String: String]
    public var body: Data?
    public var timeoutInterval: TimeInterval

    public init(
        method: HTTPMethod,
        url: URL,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeoutInterval: TimeInterval = 120
    ) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.timeoutInterval = timeoutInterval
    }
}

/// Buffered HTTP response returned by ``HTTPTransport/send(_:maxResponseBytes:)``.
public struct HTTPResponse: Sendable, Equatable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    /// Case-insensitive HTTP response header lookup.
    public func header(_ name: String) -> String? {
        let needle = name.lowercased()
        for (key, value) in headers where key.lowercased() == needle {
            return value
        }
        return nil
    }
}

/// Incremental streaming HTTP response returned by ``HTTPTransport/stream(_:maxResponseBytes:)``.
public struct HTTPStreamResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let chunks: AsyncThrowingStream<Data, Error>

    public init(statusCode: Int, headers: [String: String] = [:], chunks: AsyncThrowingStream<Data, Error>) {
        self.statusCode = statusCode
        self.headers = headers
        self.chunks = chunks
    }

    /// Case-insensitive HTTP response header lookup.
    public func header(_ name: String) -> String? {
        let needle = name.lowercased()
        for (key, value) in headers where key.lowercased() == needle {
            return value
        }
        return nil
    }
}

/// Abstraction over HTTP networking to support testing and custom transports.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest, maxResponseBytes: Int) async throws -> HTTPResponse
    func stream(_ request: HTTPRequest, maxResponseBytes: Int) async throws -> HTTPStreamResponse
}

/// Default `URLSession`-backed transport working across Apple platforms and Linux.
/// Refuses HTTP `3xx` redirects so `Authorization` and `x-api-key` headers are never leaked.
public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession
    private let delegate: SessionDelegate

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        let config = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil

        let queue = OperationQueue()
        queue.name = "ai.nodecode.swift.http"
        queue.maxConcurrentOperationCount = 1

        let delegate = SessionDelegate()
        self.delegate = delegate
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func send(_ request: HTTPRequest, maxResponseBytes: Int) async throws -> HTTPResponse {
        let urlRequest = makeURLRequest(request)
        let box = TaskBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: urlRequest)
                box.set(task)
                delegate.registerBuffered(
                    taskIdentifier: task.taskIdentifier,
                    maxBytes: maxResponseBytes,
                    continuation: continuation
                )
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }

    public func stream(_ request: HTTPRequest, maxResponseBytes: Int) async throws -> HTTPStreamResponse {
        let urlRequest = makeURLRequest(request)
        let box = TaskBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: urlRequest)
                box.set(task)
                delegate.registerStreaming(
                    taskIdentifier: task.taskIdentifier,
                    task: task,
                    maxBytes: maxResponseBytes,
                    headerContinuation: continuation
                )
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }

    private func makeURLRequest(_ request: HTTPRequest) -> URLRequest {
        var req = URLRequest(url: request.url, timeoutInterval: request.timeoutInterval)
        req.httpMethod = request.method.rawValue
        req.httpBody = request.body
        for (key, value) in request.headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        return req
    }
}

private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false

    func set(_ task: URLSessionDataTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = task
        lock.unlock()
        active?.cancel()
    }
}

private final class SessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private enum Mode {
        case buffered(
            continuation: CheckedContinuation<HTTPResponse, Error>,
            buffer: Data,
            statusCode: Int,
            headers: [String: String],
            maxBytes: Int,
            redirectError: NodecodeError?,
            sizeExceeded: Bool
        )
        case streaming(
            headerContinuation: CheckedContinuation<HTTPStreamResponse, Error>?,
            streamContinuation: AsyncThrowingStream<Data, Error>.Continuation?,
            task: URLSessionDataTask,
            receivedBytes: Int,
            maxBytes: Int,
            redirectError: NodecodeError?,
            sizeExceeded: Bool
        )
    }

    private let lock = NSLock()
    private var states: [Int: Mode] = [:]

    func registerBuffered(
        taskIdentifier: Int,
        maxBytes: Int,
        continuation: CheckedContinuation<HTTPResponse, Error>
    ) {
        lock.lock()
        states[taskIdentifier] = .buffered(
            continuation: continuation,
            buffer: Data(),
            statusCode: 0,
            headers: [:],
            maxBytes: maxBytes,
            redirectError: nil,
            sizeExceeded: false
        )
        lock.unlock()
    }

    func registerStreaming(
        taskIdentifier: Int,
        task: URLSessionDataTask,
        maxBytes: Int,
        headerContinuation: CheckedContinuation<HTTPStreamResponse, Error>
    ) {
        lock.lock()
        states[taskIdentifier] = .streaming(
            headerContinuation: headerContinuation,
            streamContinuation: nil,
            task: task,
            receivedBytes: 0,
            maxBytes: maxBytes,
            redirectError: nil,
            sizeExceeded: false
        )
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let location = response.value(forHTTPHeaderField: "Location") ?? request.url?.absoluteString
        let err = NodecodeError.redirectRefused(statusCode: response.statusCode, location: location)

        lock.lock()
        if let state = states[task.taskIdentifier] {
            switch state {
            case .buffered(let cont, let buf, _, let hdrs, let maxB, _, let exceeded):
                states[task.taskIdentifier] = .buffered(
                    continuation: cont,
                    buffer: buf,
                    statusCode: response.statusCode,
                    headers: hdrs,
                    maxBytes: maxB,
                    redirectError: err,
                    sizeExceeded: exceeded
                )
            case .streaming(let hCont, let sCont, let dTask, let recv, let maxB, _, let exceeded):
                states[task.taskIdentifier] = .streaming(
                    headerContinuation: hCont,
                    streamContinuation: sCont,
                    task: dTask,
                    receivedBytes: recv,
                    maxBytes: maxB,
                    redirectError: err,
                    sizeExceeded: exceeded
                )
            }
        }
        lock.unlock()

        // Never follow redirects automatically.
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        let statusCode = http?.statusCode ?? 0
        let headers = extractHeaders(http)

        var pendingHeaderCont: CheckedContinuation<HTTPStreamResponse, Error>?
        var streamResponseToResume: HTTPStreamResponse?
        var errorToResume: Error?
        var disposition: URLSession.ResponseDisposition = .allow

        lock.lock()
        if let state = states[dataTask.taskIdentifier] {
            switch state {
            case .buffered(let cont, let buf, _, _, let maxB, let redirErr, let exceeded):
                let effectiveRedir = redirErr ?? ((300...399).contains(statusCode)
                    ? NodecodeError.redirectRefused(statusCode: statusCode, location: headers["Location"] ?? headers["location"])
                    : nil)
                states[dataTask.taskIdentifier] = .buffered(
                    continuation: cont,
                    buffer: buf,
                    statusCode: statusCode,
                    headers: headers,
                    maxBytes: maxB,
                    redirectError: effectiveRedir,
                    sizeExceeded: exceeded
                )
            case .streaming(let hCont, _, let dTask, let recv, let maxB, let redirErr, let exceeded):
                if let effectiveRedir = redirErr ?? ((300...399).contains(statusCode)
                    ? NodecodeError.redirectRefused(statusCode: statusCode, location: headers["Location"] ?? headers["location"])
                    : nil) {
                    states.removeValue(forKey: dataTask.taskIdentifier)
                    pendingHeaderCont = hCont
                    errorToResume = effectiveRedir
                    disposition = .cancel
                } else {
                    var capturedCont: AsyncThrowingStream<Data, Error>.Continuation?
                    let stream = AsyncThrowingStream<Data, Error> { cont in
                        capturedCont = cont
                        cont.onTermination = { _ in
                            dTask.cancel()
                        }
                    }
                    states[dataTask.taskIdentifier] = .streaming(
                        headerContinuation: nil,
                        streamContinuation: capturedCont,
                        task: dTask,
                        receivedBytes: recv,
                        maxBytes: maxB,
                        redirectError: nil,
                        sizeExceeded: exceeded
                    )
                    pendingHeaderCont = hCont
                    streamResponseToResume = HTTPStreamResponse(statusCode: statusCode, headers: headers, chunks: stream)
                }
            }
        }
        lock.unlock()

        if let pendingHeaderCont {
            if let errorToResume {
                pendingHeaderCont.resume(throwing: errorToResume)
            } else if let streamResponseToResume {
                pendingHeaderCont.resume(returning: streamResponseToResume)
            }
        }
        completionHandler(disposition)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var streamCont: AsyncThrowingStream<Data, Error>.Continuation?
        var shouldCancelForSize = false
        var sizeLimit = 0

        lock.lock()
        if let state = states[dataTask.taskIdentifier] {
            switch state {
            case .buffered(let cont, var buf, let status, let hdrs, let maxB, let redirErr, let exceeded):
                if !exceeded {
                    if buf.count + data.count > maxB {
                        shouldCancelForSize = true
                        sizeLimit = maxB
                        states[dataTask.taskIdentifier] = .buffered(
                            continuation: cont,
                            buffer: Data(),
                            statusCode: status,
                            headers: hdrs,
                            maxBytes: maxB,
                            redirectError: redirErr,
                            sizeExceeded: true
                        )
                    } else {
                        buf.append(data)
                        states[dataTask.taskIdentifier] = .buffered(
                            continuation: cont,
                            buffer: buf,
                            statusCode: status,
                            headers: hdrs,
                            maxBytes: maxB,
                            redirectError: redirErr,
                            sizeExceeded: false
                        )
                    }
                }
            case .streaming(let hCont, let sCont, let dTask, let recv, let maxB, let redirErr, let exceeded):
                if !exceeded {
                    let nextTotal = recv + data.count
                    if nextTotal > maxB {
                        shouldCancelForSize = true
                        sizeLimit = maxB
                        streamCont = sCont
                        states[dataTask.taskIdentifier] = .streaming(
                            headerContinuation: hCont,
                            streamContinuation: nil,
                            task: dTask,
                            receivedBytes: nextTotal,
                            maxBytes: maxB,
                            redirectError: redirErr,
                            sizeExceeded: true
                        )
                    } else {
                        streamCont = sCont
                        states[dataTask.taskIdentifier] = .streaming(
                            headerContinuation: hCont,
                            streamContinuation: sCont,
                            task: dTask,
                            receivedBytes: nextTotal,
                            maxBytes: maxB,
                            redirectError: redirErr,
                            sizeExceeded: false
                        )
                    }
                }
            }
        }
        lock.unlock()

        if shouldCancelForSize {
            streamCont?.finish(throwing: NodecodeError.responseTooLarge(limit: sizeLimit))
            dataTask.cancel()
        } else if let streamCont {
            streamCont.yield(data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let removed = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()

        guard let state = removed else { return }

        switch state {
        case .buffered(let cont, let buf, let status, let hdrs, let maxB, let redirErr, let exceeded):
            if let redirErr {
                cont.resume(throwing: redirErr)
            } else if exceeded {
                cont.resume(throwing: NodecodeError.responseTooLarge(limit: maxB))
            } else if let error {
                cont.resume(throwing: NodecodeError.transportError(error.localizedDescription))
            } else if (300...399).contains(status) {
                cont.resume(throwing: NodecodeError.redirectRefused(statusCode: status, location: hdrs["Location"] ?? hdrs["location"]))
            } else {
                cont.resume(returning: HTTPResponse(statusCode: status, headers: hdrs, body: buf))
            }

        case .streaming(let hCont, let sCont, _, _, let maxB, let redirErr, let exceeded):
            if let hCont {
                if let redirErr {
                    hCont.resume(throwing: redirErr)
                } else if exceeded {
                    hCont.resume(throwing: NodecodeError.responseTooLarge(limit: maxB))
                } else if let error {
                    hCont.resume(throwing: NodecodeError.transportError(error.localizedDescription))
                } else {
                    hCont.resume(throwing: NodecodeError.transportError("Connection closed before receiving HTTP headers."))
                }
            } else if let sCont {
                if let redirErr {
                    sCont.finish(throwing: redirErr)
                } else if exceeded {
                    sCont.finish(throwing: NodecodeError.responseTooLarge(limit: maxB))
                } else if let error {
                    let nsErr = error as NSError
                    if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                        sCont.finish()
                    } else {
                        sCont.finish(throwing: NodecodeError.transportError(error.localizedDescription))
                    }
                } else {
                    sCont.finish()
                }
            }
        }
    }

    private func extractHeaders(_ response: HTTPURLResponse?) -> [String: String] {
        guard let all = response?.allHeaderFields else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in all {
            out[String(describing: k)] = String(describing: v)
        }
        return out
    }
}
