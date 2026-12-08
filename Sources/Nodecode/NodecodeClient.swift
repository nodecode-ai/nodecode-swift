import Foundation

/// Swift SDK client for the Nodecode API (Cyber v1, Decide v1, Image v1) and agent billing endpoints.
public final class NodecodeClient: Sendable {
    public let configuration: NodecodeConfiguration
    private let transport: HTTPTransport
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        configuration: NodecodeConfiguration,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.configuration = configuration
        self.transport = transport
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    public convenience init(
        apiKey: String? = nil,
        baseURL: URL = NodecodeDefaults.apiBaseURL,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) throws {
        let config = try NodecodeConfiguration(apiKey: apiKey, baseURL: baseURL)
        self.init(configuration: config, transport: transport)
    }

    /// Initializes a client from environment variables (`NODECODE_API_KEY`, `NODECODE_BASE_URL`, etc.).
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) throws -> NodecodeClient {
        let config = try NodecodeConfiguration.fromEnvironment(environment)
        return NodecodeClient(configuration: config, transport: transport)
    }

    // MARK: - Models

    /// Lists available models and live pricing from `GET /v1/models`.
    public func listModels() async throws -> ModelListResponse {
        let url = endpointURL(base: configuration.baseURL, path: "/models")
        return try await requestJSON(
            method: .get,
            url: url,
            auth: .optionalBearer,
            body: Optional<String>.none
        )
    }

    /// Retrieves metadata for a single model from `GET /v1/models/{id}`.
    public func getModel(id: String) async throws -> NodecodeModel {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let url = endpointURL(base: configuration.baseURL, path: "/models/\(encoded)")
        return try await requestJSON(
            method: .get,
            url: url,
            auth: .optionalBearer,
            body: Optional<String>.none
        )
    }

    // MARK: - OpenAI Chat Completions

    /// Executes `POST /v1/chat/completions` (non-streaming).
    public func chatCompletions(_ request: ChatCompletionRequest) async throws -> ChatCompletionResponse {
        var payload = request
        payload.stream = false
        let url = endpointURL(base: configuration.baseURL, path: "/chat/completions")
        return try await requestJSON(method: .post, url: url, auth: .requiredBearer, body: payload)
    }

    /// Convenience helper for single-turn chat completions on Cyber v1 (or any selected model).
    public func chat(
        _ prompt: String,
        system: String? = nil,
        model: String = NodecodeModelID.cyberV1,
        maxTokens: Int? = 1024,
        temperature: Double? = nil
    ) async throws -> ChatCompletionResponse {
        var messages: [ChatMessage] = []
        if let system, !system.isEmpty {
            messages.append(.system(system))
        }
        messages.append(.user(prompt))
        return try await chatCompletions(
            ChatCompletionRequest(
                model: model,
                messages: messages,
                maxTokens: maxTokens,
                temperature: temperature
            )
        )
    }

    /// Streams chat completion deltas over SSE from `POST /v1/chat/completions` (`stream: true`).
    public func streamChatCompletions(
        _ request: ChatCompletionRequest
    ) async throws -> AsyncThrowingStream<ChatCompletionChunk, Error> {
        var payload = request
        payload.stream = true
        let bodyData = try encodeJSON(payload)
        let url = endpointURL(base: configuration.baseURL, path: "/chat/completions")
        let headers = try buildHeaders(auth: .requiredBearer, accept: "text/event-stream", hasJSONBody: true)
        let httpReq = HTTPRequest(
            method: .post,
            url: url,
            headers: headers,
            body: bodyData,
            timeoutInterval: configuration.timeoutInterval
        )

        let streamResp = try await transport.stream(httpReq, maxResponseBytes: configuration.maxResponseBytes)
        guard (200...299).contains(streamResp.statusCode) else {
            var errorBody = Data()
            for try await chunk in streamResp.chunks {
                errorBody.append(chunk)
                if errorBody.count > 65_536 { break }
            }
            throw parseError(statusCode: streamResp.statusCode, headers: streamResp.headers, body: errorBody)
        }

        let localDecoder = self.decoder
        return AsyncThrowingStream { continuation in
            let readerTask = Task {
                var parser = SSEParser()
                do {
                    for try await data in streamResp.chunks {
                        try Task.checkCancellation()
                        for event in parser.feed(data) {
                            let trimmed = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty { continue }
                            if trimmed == "[DONE]" {
                                continuation.finish()
                                return
                            }
                            let chunk = try Self.decodeChunk(trimmed, decoder: localDecoder)
                            continuation.yield(chunk)
                        }
                    }
                    for event in parser.finish() {
                        let trimmed = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty || trimmed == "[DONE]" { continue }
                        let chunk = try Self.decodeChunk(trimmed, decoder: localDecoder)
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                readerTask.cancel()
            }
        }
    }

    // MARK: - Anthropic Messages & OpenAI Responses

    /// Executes `POST /v1/messages` using Anthropic-compatible headers (`x-api-key`, `anthropic-version`).
    public func anthropicMessages(_ request: AnthropicMessageRequest) async throws -> AnthropicMessageResponse {
        var payload = request
        payload.stream = false
        let url = endpointURL(base: configuration.baseURL, path: "/messages")
        return try await requestJSON(method: .post, url: url, auth: .requiredAnthropic, body: payload)
    }

    /// Executes `POST /v1/responses` (OpenAI Responses wire).
    public func responses(_ request: ResponsesRequest) async throws -> ResponsesResponse {
        var payload = request
        payload.stream = false
        let url = endpointURL(base: configuration.baseURL, path: "/responses")
        return try await requestJSON(method: .post, url: url, auth: .requiredBearer, body: payload)
    }

    // MARK: - Decide v1 & Image v1

    /// Convenience helper calling Decide v1 (`nodecode-decide-v1`) via `/v1/chat/completions`.
    public func decide(
        _ prompt: String,
        system: String? = nil,
        maxTokens: Int? = 512,
        temperature: Double? = 0
    ) async throws -> ChatCompletionResponse {
        try await chat(
            prompt,
            system: system,
            model: NodecodeModelID.decideV1,
            maxTokens: maxTokens,
            temperature: temperature
        )
    }

    /// Executes `POST /v1/images/generations` (Image v1).
    public func generateImage(_ request: ImageGenerationRequest) async throws -> ImageGenerationResponse {
        let url = endpointURL(base: configuration.baseURL, path: "/images/generations")
        return try await requestJSON(method: .post, url: url, auth: .requiredBearer, body: request)
    }

    // MARK: - Usage, Balance & Agent Coins

    /// Reads remaining key usage/balance from `GET /v1/usage`.
    public func usage() async throws -> JSONValue {
        let url = endpointURL(base: configuration.baseURL, path: "/usage")
        return try await requestJSON(
            method: .get,
            url: url,
            auth: .requiredBearer,
            body: Optional<String>.none
        )
    }

    /// Reads account balance and top-up endpoints from `GET /api/v1/agent/balance`.
    public func agentBalance() async throws -> AgentBalanceResponse {
        let url = endpointURL(base: configuration.siteBaseURL, path: "/api/v1/agent/balance")
        return try await requestJSON(
            method: .get,
            url: url,
            auth: .requiredBearer,
            body: Optional<String>.none
        )
    }

    /// Lists accepted cryptocurrencies and order bounds from `GET /api/v1/agent/coins`.
    public func listCryptoCoins() async throws -> AgentCoinsResponse {
        let url = endpointURL(base: configuration.siteBaseURL, path: "/api/v1/agent/coins")
        return try await requestJSON(
            method: .get,
            url: url,
            auth: .none,
            body: Optional<String>.none
        )
    }

    // MARK: - Internal Request Execution

    private enum AuthMode {
        case none
        case optionalBearer
        case requiredBearer
        case requiredAnthropic
    }

    private func endpointURL(base: URL, path: String) -> URL {
        let baseStr = base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: baseStr + cleanPath) ?? base.appendingPathComponent(path)
    }

    private func buildHeaders(auth: AuthMode, accept: String, hasJSONBody: Bool) throws -> [String: String] {
        var headers = configuration.extraHeaders
        headers["User-Agent"] = configuration.userAgent
        headers["Accept"] = accept
        if hasJSONBody {
            headers["Content-Type"] = "application/json"
        }

        switch auth {
        case .none:
            break
        case .optionalBearer:
            if let key = configuration.apiKey {
                headers["Authorization"] = "Bearer \(key)"
            }
        case .requiredBearer:
            guard let key = configuration.apiKey else {
                throw NodecodeError.missingAPIKey
            }
            headers["Authorization"] = "Bearer \(key)"
        case .requiredAnthropic:
            guard let key = configuration.apiKey else {
                throw NodecodeError.missingAPIKey
            }
            headers["x-api-key"] = key
            headers["anthropic-version"] = NodecodeDefaults.anthropicVersion
        }
        return headers
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        do {
            return try encoder.encode(value)
        } catch {
            throw NodecodeError.decodingError("Request encoding failed: \(error.localizedDescription)")
        }
    }

    private func requestJSON<Req: Encodable, Resp: Decodable>(
        method: HTTPMethod,
        url: URL,
        auth: AuthMode,
        body: Req?
    ) async throws -> Resp {
        let bodyData = try body.map { try encodeJSON($0) }
        let headers = try buildHeaders(auth: auth, accept: "application/json", hasJSONBody: bodyData != nil)
        let httpReq = HTTPRequest(
            method: method,
            url: url,
            headers: headers,
            body: bodyData,
            timeoutInterval: configuration.timeoutInterval
        )

        var attempt = 0
        while true {
            let response = try await transport.send(httpReq, maxResponseBytes: configuration.maxResponseBytes)

            if (200...299).contains(response.statusCode) {
                do {
                    return try decoder.decode(Resp.self, from: response.body)
                } catch {
                    throw NodecodeError.decodingError(error.localizedDescription)
                }
            }

            let mapped = parseError(statusCode: response.statusCode, headers: response.headers, body: response.body)
            let retryable = response.statusCode == 429 || (500...504).contains(response.statusCode)

            if retryable && attempt < configuration.maxRetries {
                let delay = retryDelay(attempt: attempt, error: mapped)
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                continue
            }

            throw mapped
        }
    }

    private func retryDelay(attempt: Int, error: NodecodeError) -> TimeInterval {
        if case .rateLimited(let retryAfter?, _) = error, retryAfter > 0 {
            return min(retryAfter, 30.0)
        }
        let backoff = configuration.initialRetryDelay * pow(2.0, Double(attempt))
        return min(backoff, 30.0)
    }

    private func parseError(statusCode: Int, headers: [String: String], body: Data) -> NodecodeError {
        let parsed = try? decoder.decode(JSONValue.self, from: body)
        let nestedError = parsed?["error"]

        let message: String
        let type: String?
        let code: String?
        var refillInfo: RefillInfo?

        if let errObj = nestedError?.objectValue {
            message = errObj["message"]?.stringValue ?? fallbackMessage(body: body, statusCode: statusCode)
            type = errObj["type"]?.stringValue
            code = errObj["code"]?.stringValue
            if let refill = errObj["refill"] {
                refillInfo = RefillInfo(
                    refillURL: NodecodeConfiguration.sanitizeExternalHTTPSURL(
                        refill["refill_url"]?.stringValue ?? refill["url"]?.stringValue
                    ),
                    stripeTopupURL: NodecodeConfiguration.sanitizeExternalHTTPSURL(
                        refill["stripe_topup_url"]?.stringValue
                    ),
                    x402TopupURL: NodecodeConfiguration.sanitizeExternalHTTPSURL(
                        refill["x402_topup_url"]?.stringValue
                    ),
                    raw: refill
                )
            }
        } else {
            message = parsed?["message"]?.stringValue ?? fallbackMessage(body: body, statusCode: statusCode)
            type = nil
            code = nestedError?.stringValue ?? parsed?["code"]?.stringValue
        }

        let safeMessage = NodecodeRedactor.redact(message)

        switch statusCode {
        case 300...399:
            let loc = headers.first(where: { $0.key.lowercased() == "location" })?.value
            return .redirectRefused(statusCode: statusCode, location: loc)
        case 401:
            return .unauthorized(message: safeMessage, code: code)
        case 402:
            return .paymentRequired(message: safeMessage, refill: refillInfo)
        case 429:
            let retryRaw = headers.first(where: { $0.key.lowercased() == "retry-after" })?.value
            let retryAfter = retryRaw.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return .rateLimited(retryAfter: retryAfter, message: safeMessage)
        default:
            return .httpError(statusCode: statusCode, message: safeMessage, type: type, code: code)
        }
    }

    private func fallbackMessage(body: Data, statusCode: Int) -> String {
        if let text = String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(400))
        }
        return "HTTP \(statusCode)"
    }

    private static func decodeChunk(_ jsonString: String, decoder: JSONDecoder) throws -> ChatCompletionChunk {
        guard let data = jsonString.data(using: .utf8) else {
            throw NodecodeError.decodingError("Invalid UTF-8 in SSE chunk.")
        }
        do {
            return try decoder.decode(ChatCompletionChunk.self, from: data)
        } catch {
            throw NodecodeError.decodingError("SSE chunk decode failed: \(error.localizedDescription)")
        }
    }
}
