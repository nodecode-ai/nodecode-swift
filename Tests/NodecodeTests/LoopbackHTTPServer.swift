import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

struct CapturedHTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    func header(_ name: String) -> String? {
        let lower = name.lowercased()
        for (k, v) in headers where k.lowercased() == lower {
            return v
        }
        return nil
    }
}

struct StubHTTPResponse: Sendable {
    let statusCode: Int
    let reason: String
    let headers: [String: String]
    let chunks: [Data]
    let chunkDelayMillis: UInt32

    init(
        statusCode: Int = 200,
        reason: String = "OK",
        headers: [String: String] = ["Content-Type": "application/json"],
        body: Data = Data()
    ) {
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.chunks = [body]
        self.chunkDelayMillis = 0
    }

    init(
        statusCode: Int = 200,
        reason: String = "OK",
        headers: [String: String],
        chunks: [Data],
        chunkDelayMillis: UInt32 = 5
    ) {
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.chunks = chunks
        self.chunkDelayMillis = chunkDelayMillis
    }
}

/// Minimal POSIX loopback HTTP/1.1 test server working on macOS and Linux with zero dependencies.
final class LoopbackHTTPServer: @unchecked Sendable {
    private let listenFD: Int32
    let port: UInt16
    private let handler: @Sendable (CapturedHTTPRequest) -> StubHTTPResponse
    private let lock = NSLock()
    private var stopped = false
    private var recordedRequests: [CapturedHTTPRequest] = []

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    init(handler: @escaping @Sendable (CapturedHTTPRequest) -> StubHTTPResponse) throws {
        self.handler = handler

        #if canImport(Darwin)
        let streamType = SOCK_STREAM
        #else
        let streamType = Int32(SOCK_STREAM.rawValue)
        #endif

        let fd = socket(AF_INET, streamType, 0)
        guard fd >= 0 else {
            throw NSError(domain: "LoopbackHTTPServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "socket() failed"])
        }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            close(fd)
            throw NSError(domain: "LoopbackHTTPServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "bind() failed"])
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                getsockname(fd, sockPtr, &addrLen)
            }
        }
        guard nameRes == 0 else {
            close(fd)
            throw NSError(domain: "LoopbackHTTPServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "getsockname() failed"])
        }

        guard listen(fd, 16) == 0 else {
            close(fd)
            throw NSError(domain: "LoopbackHTTPServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "listen() failed"])
        }

        self.listenFD = fd
        self.port = UInt16(bigEndian: boundAddr.sin_port)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop()
        }
    }

    func requests() -> [CapturedHTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        lock.unlock()

        // Wake any blocked accept() via a self-connect before closing listenFD.
        #if canImport(Darwin)
        let streamType = SOCK_STREAM
        #else
        let streamType = Int32(SOCK_STREAM.rawValue)
        #endif
        let wakeFD = socket(AF_INET, streamType, 0)
        if wakeFD >= 0 {
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            _ = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    connect(wakeFD, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            close(wakeFD)
        }
        close(listenFD)
    }

    deinit {
        stop()
    }

    private func isStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func acceptLoop() {
        while !isStopped() {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(listenFD, sockPtr, &len)
                }
            }
            if clientFD < 0 {
                if isStopped() { break }
                continue
            }
            if isStopped() {
                close(clientFD)
                break
            }
            handleClient(clientFD)
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        guard let req = readRequest(fd) else { return }

        lock.lock()
        recordedRequests.append(req)
        lock.unlock()

        let stub = handler(req)
        let isChunked = stub.chunks.count > 1

        var headerLines = ["HTTP/1.1 \(stub.statusCode) \(stub.reason)"]
        var hasConnection = false
        for (k, v) in stub.headers {
            if k.lowercased() == "connection" { hasConnection = true }
            headerLines.append("\(k): \(v)")
        }
        if !hasConnection {
            headerLines.append("Connection: close")
        }
        if isChunked {
            headerLines.append("Transfer-Encoding: chunked")
        } else {
            let totalLen = stub.chunks.first?.count ?? 0
            headerLines.append("Content-Length: \(totalLen)")
        }

        let headStr = headerLines.joined(separator: "\r\n") + "\r\n\r\n"
        writeAll(fd, Data(headStr.utf8))

        if isChunked {
            for chunk in stub.chunks {
                if !chunk.isEmpty {
                    let prefix = String(chunk.count, radix: 16) + "\r\n"
                    writeAll(fd, Data(prefix.utf8))
                    writeAll(fd, chunk)
                    writeAll(fd, Data("\r\n".utf8))
                }
                if stub.chunkDelayMillis > 0 {
                    usleep(stub.chunkDelayMillis * 1000)
                }
            }
            writeAll(fd, Data("0\r\n\r\n".utf8))
        } else if let body = stub.chunks.first, !body.isEmpty {
            writeAll(fd, body)
        }
    }

    private func readRequest(_ fd: Int32) -> CapturedHTTPRequest? {
        var raw = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let separator = Data("\r\n\r\n".utf8)
        var headerEndRange: Range<Data.Index>?

        while headerEndRange == nil {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { return nil }
            raw.append(buf, count: n)
            headerEndRange = raw.range(of: separator)
            if raw.count > 1_048_576 { return nil }
        }

        guard let range = headerEndRange else { return nil }
        let headerText = String(decoding: raw[..<range.lowerBound], as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        let contentLength = headers.first(where: { $0.key.lowercased() == "content-length" })
            .flatMap { Int($0.value) } ?? 0

        var body = Data(raw[range.upperBound...])
        while body.count < contentLength {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            body.append(buf, count: n)
        }
        if body.count > contentLength {
            body = Data(body.prefix(contentLength))
        }

        return CapturedHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func writeAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < data.count {
                #if canImport(Darwin)
                let n = send(fd, base.advanced(by: sent), data.count - sent, 0)
                #else
                let n = send(fd, base.advanced(by: sent), data.count - sent, Int32(MSG_NOSIGNAL))
                #endif
                if n <= 0 { break }
                sent += n
            }
        }
    }
}
