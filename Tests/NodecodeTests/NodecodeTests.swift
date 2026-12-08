import Foundation
import XCTest
@testable import Nodecode

final class NodecodeTests: XCTestCase {

    // MARK: - Configuration & Security Unit Tests

    func testConfigurationRefusesNonLoopbackPlainHTTP() {
        XCTAssertThrowsError(
            try NodecodeConfiguration(
                apiKey: "sk-nc-test-key-123456",
                baseURL: URL(string: "http://api.example.com/v1")!
            )
        ) { error in
            guard case NodecodeError.insecureURL = error else {
                XCTFail("Expected insecureURL, got \(error)")
                return
            }
        }
    }

    func testConfigurationAllowsLoopbackHTTPAndStripsTrailingSlash() throws {
        let cfg = try NodecodeConfiguration(
            apiKey: "  sk-nc-test-key-123456  ",
            baseURL: URL(string: "http://127.0.0.1:8080/v1/")!,
            siteBaseURL: URL(string: "http://localhost:8081/")!,
            mcpURL: URL(string: "http://127.0.0.1:8081/mcp/")!
        )
        XCTAssertEqual(cfg.apiKey, "sk-nc-test-key-123456")
        XCTAssertEqual(cfg.baseURL.absoluteString, "http://127.0.0.1:8080/v1")
        XCTAssertEqual(cfg.siteBaseURL.absoluteString, "http://localhost:8081")
        XCTAssertEqual(cfg.mcpURL.absoluteString, "http://127.0.0.1:8081/mcp")
    }

    func testConfigurationFromEnvironment() throws {
        let cfg = try NodecodeConfiguration.fromEnvironment([
            "NODECODE_API_KEY": "sk-nc-env-987654321",
            "NODECODE_BASE_URL": "https://api.nodecode.ai/v1/",
            "NODECODE_SITE_URL": "https://nodecode.ai/",
            "NODECODE_MCP_URL": "https://nodecode.ai/mcp"
        ])
        XCTAssertEqual(cfg.apiKey, "sk-nc-env-987654321")
        XCTAssertEqual(cfg.baseURL.absoluteString, "https://api.nodecode.ai/v1")
        XCTAssertEqual(cfg.siteBaseURL.absoluteString, "https://nodecode.ai")
        XCTAssertEqual(cfg.mcpURL.absoluteString, "https://nodecode.ai/mcp")
    }

    func testSecretRedactorStripsCredentialsFromErrors() {
        let err = NodecodeError.unauthorized(
            message: "Rejected key sk-nc-secret123456789 with Authorization: Bearer topsecret_token_99 and x-api-key: sk-ant-abcdef123456",
            code: "invalid_api_key"
        )
        let desc = err.localizedDescription
        XCTAssertFalse(desc.contains("sk-nc-secret"))
        XCTAssertFalse(desc.contains("topsecret_token_99"))
        XCTAssertFalse(desc.contains("sk-ant-abcdef"))
        XCTAssertTrue(desc.contains("[REDACTED]"))
    }

    func testSanitizeExternalHTTPSURLRejectsNonHTTPS() {
        XCTAssertNotNil(NodecodeConfiguration.sanitizeExternalHTTPSURL("https://nodecode.ai/account/top-up"))
        XCTAssertNil(NodecodeConfiguration.sanitizeExternalHTTPSURL("http://nodecode.ai/account/top-up"))
        XCTAssertNil(NodecodeConfiguration.sanitizeExternalHTTPSURL("javascript:alert(1)"))
    }

    // MARK: - JSONValue & Models Unit Tests

    func testJSONValueRoundTripAndSubscripts() throws {
        let value: JSONValue = [
            "flag": true,
            "count": 42,
            "ratio": 0.25,
            "name": "cyber",
            "empty": nil,
            "tags": ["zdr", "eu"]
        ]
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        XCTAssertEqual(decoded, value)
        XCTAssertEqual(decoded["flag"]?.boolValue, true)
        XCTAssertEqual(decoded["count"]?.intValue, 42)
        XCTAssertEqual(decoded["ratio"]?.doubleValue, 0.25)
        XCTAssertEqual(decoded["name"]?.stringValue, "cyber")
        XCTAssertEqual(decoded["tags"]?[0]?.stringValue, "zdr")
    }

    func testDecodeLiveModelsPayloadShape() throws {
        let json = """
        {
          "object": "list",
          "data": [
            {
              "id": "nodecode-cyber-v1",
              "object": "model",
              "created": 0,
              "owned_by": "nodecode",
              "name": "Cyber v1 (security model)",
              "kind": "chat",
              "context_length": 1048576,
              "max_output_tokens": 131072,
              "pricing": {
                "input_per_million": 0.33,
                "cached_input_per_million": 0.009,
                "output_per_million": 1.32,
                "currency": "usd",
                "long_context": {
                  "over_tokens": 262144,
                  "cached_input_times": 4
                }
              }
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(ModelListResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.data.count, 1)
        XCTAssertEqual(decoded.data[0].id, NodecodeModelID.cyberV1)
        XCTAssertEqual(decoded.data[0].contextLength, 1_048_576)
        XCTAssertEqual(decoded.data[0].pricing?.cachedInputPerMillion, 0.009)
        XCTAssertEqual(decoded.data[0].pricing?.longContext?.overTokens, 262_144)
    }

    func testDecodeImageBase64Payload() throws {
        let rawBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let b64 = rawBytes.base64EncodedString()
        let json = """
        {"created": 1733690000, "data": [{"b64_json": "\(b64)", "revised_prompt": "voxel axolotl"}]}
        """
        let resp = try JSONDecoder().decode(ImageGenerationResponse.self, from: Data(json.utf8))
        XCTAssertEqual(resp.data.first?.decodedData(), rawBytes)
        XCTAssertEqual(resp.data.first?.revisedPrompt, "voxel axolotl")
    }

    // MARK: - SSEParser Unit Tests

    func testSSEParserHandlesSplitUTF8AndCRLFAndMultilineData() {
        var parser = SSEParser()
        // Multi-byte UTF-8 character '€' = E2 82 AC split across two chunks
        let euro = Data([0xE2, 0x82, 0xAC])
        var chunk1 = Data(": keep-alive\r\nevent: message\r\nid: 1\r\ndata: price ".utf8)
        chunk1.append(euro.prefix(2))

        var chunk2 = Data(euro.suffix(1))
        chunk2.append(Data("5\r\ndata: line2\r\n\r\ndata: [DONE]\n\n".utf8))

        let firstEvents = parser.feed(chunk1)
        XCTAssertTrue(firstEvents.isEmpty)

        let secondEvents = parser.feed(chunk2)
        XCTAssertEqual(secondEvents.count, 2)
        XCTAssertEqual(secondEvents[0].event, "message")
        XCTAssertEqual(secondEvents[0].id, "1")
        XCTAssertEqual(secondEvents[0].data, "price €5\nline2")
        XCTAssertEqual(secondEvents[1].data, "[DONE]")
    }

    func testSSEParserFlushesTrailingEventOnFinish() {
        var parser = SSEParser()
        let e1 = parser.feed(Data("data: trailing-frame".utf8))
        XCTAssertTrue(e1.isEmpty)
        let e2 = parser.finish()
        XCTAssertEqual(e2.count, 1)
        XCTAssertEqual(e2[0].data, "trailing-frame")
    }

    // MARK: - Real Loopback TCP HTTP/1.1 Wire Tests

    func testLoopbackChatCompletionsAndReasoningAndAuthHeader() async throws {
        let server = try LoopbackHTTPServer { req in
            XCTAssertEqual(req.method, "POST")
            XCTAssertEqual(req.path, "/v1/chat/completions")
            XCTAssertEqual(req.header("Authorization"), "Bearer sk-nc-wire-test-key")
            XCTAssertEqual(req.header("Content-Type"), "application/json")

            let body = """
            {
              "id": "chatcmpl-1",
              "object": "chat.completion",
              "created": 1733690000,
              "model": "nodecode-cyber-v1",
              "choices": [
                {
                  "index": 0,
                  "message": {
                    "role": "assistant",
                    "reasoning": "Check SSH banner and HTTP headers first.",
                    "content": "1. Banner grab 22/tcp. 2. Inspect 8080/tcp."
                  },
                  "finish_reason": "stop"
                }
              ],
              "usage": {
                "prompt_tokens": 120,
                "completion_tokens": 45,
                "total_tokens": 165,
                "prompt_tokens_details": {"cached_tokens": 96}
              }
            }
            """
            return StubHTTPResponse(statusCode: 200, body: Data(body.utf8))
        }
        defer { server.stop() }

        let config = try NodecodeConfiguration(
            apiKey: "sk-nc-wire-test-key",
            baseURL: server.baseURL.appendingPathComponent("v1")
        )
        let client = NodecodeClient(configuration: config)
        let resp = try await client.chat("22/tcp and 8080/tcp are open.", system: "Be concise.", maxTokens: 600)

        XCTAssertEqual(resp.firstReasoning, "Check SSH banner and HTTP headers first.")
        XCTAssertEqual(resp.firstContent, "1. Banner grab 22/tcp. 2. Inspect 8080/tcp.")
        XCTAssertEqual(resp.usage?.promptTokensDetails?.cachedTokens, 96)
    }

    func testLoopbackStreamingSSEChatCompletions() async throws {
        let sseChunks = [
            Data("data: {\"id\":\"c1\",\"choices\":[{\"index\":0,\"delta\":{\"reasoning\":\"step 1 \"}}]}\n\n".utf8),
            Data("data: {\"id\":\"c1\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"Hello \"}}]}\n\n".utf8),
            Data("data: {\"id\":\"c1\",\"choices\":[{\"index\":0,\"delta\":{\"content\":\"world\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8)
        ]

        let server = try LoopbackHTTPServer { req in
            XCTAssertEqual(req.path, "/v1/chat/completions")
            XCTAssertEqual(req.header("Accept"), "text/event-stream")
            return StubHTTPResponse(
                statusCode: 200,
                headers: ["Content-Type": "text/event-stream"],
                chunks: sseChunks,
                chunkDelayMillis: 5
            )
        }
        defer { server.stop() }

        let config = try NodecodeConfiguration(
            apiKey: "sk-nc-stream-test-key",
            baseURL: server.baseURL.appendingPathComponent("v1")
        )
        let client = NodecodeClient(configuration: config)

        var reasoning = ""
        var content = ""
        var chunkCount = 0
        for try await chunk in try await client.streamChatCompletions(ChatCompletionRequest(messages: [.user("hi")])) {
            chunkCount += 1
            if let r = chunk.deltaReasoning { reasoning += r }
            if let c = chunk.deltaContent { content += c }
        }

        XCTAssertEqual(chunkCount, 3)
        XCTAssertEqual(reasoning, "step 1 ")
        XCTAssertEqual(content, "Hello world")
    }

    func testLoopbackAnthropicMessagesAndResponsesAndImageAndBalance() async throws {
        let server = try LoopbackHTTPServer { req in
            switch req.path {
            case "/v1/messages":
                XCTAssertEqual(req.header("x-api-key"), "sk-nc-multi-key")
                XCTAssertEqual(req.header("anthropic-version"), NodecodeDefaults.anthropicVersion)
                let body = """
                {
                  "id": "msg_1",
                  "type": "message",
                  "role": "assistant",
                  "model": "nodecode-cyber-v1",
                  "content": [
                    {"type": "thinking", "thinking": "Verify headers."},
                    {"type": "text", "text": "Use TLS 1.3."}
                  ],
                  "stop_reason": "end_turn",
                  "usage": {"input_tokens": 12, "output_tokens": 8, "cache_read_input_tokens": 10}
                }
                """
                return StubHTTPResponse(statusCode: 200, body: Data(body.utf8))

            case "/v1/responses":
                XCTAssertEqual(req.header("Authorization"), "Bearer sk-nc-multi-key")
                let body = """
                {
                  "id": "resp_1",
                  "object": "response",
                  "status": "completed",
                  "model": "nodecode-cyber-v1",
                  "output": [
                    {"type": "reasoning", "summary": [{"type": "summary_text", "text": "Plan"}]},
                    {"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": "Done."}]}
                  ]
                }
                """
                return StubHTTPResponse(statusCode: 200, body: Data(body.utf8))

            case "/v1/images/generations":
                let body = """
                {"created": 1733690000, "data": [{"url": "https://cdn.nodecode.ai/img/1.png"}]}
                """
                return StubHTTPResponse(statusCode: 200, body: Data(body.utf8))

            case "/api/v1/agent/balance":
                let body = """
                {"org_id": "org_1", "status": "active", "currency": "usd", "balance_micros": 5000000, "balance": "5.00", "active_keys": 2}
                """
                return StubHTTPResponse(statusCode: 200, body: Data(body.utf8))

            default:
                return StubHTTPResponse(statusCode: 404, body: Data("{}".utf8))
            }
        }
        defer { server.stop() }

        let config = try NodecodeConfiguration(
            apiKey: "sk-nc-multi-key",
            baseURL: server.baseURL.appendingPathComponent("v1"),
            siteBaseURL: server.baseURL
        )
        let client = NodecodeClient(configuration: config)

        let anth = try await client.anthropicMessages(
            AnthropicMessageRequest(messages: [AnthropicMessage(role: "user", text: "TLS?")])
        )
        XCTAssertEqual(anth.thinking, "Verify headers.")
        XCTAssertEqual(anth.text, "Use TLS 1.3.")
        XCTAssertEqual(anth.usage?.cacheReadInputTokens, 10)

        let resp = try await client.responses(ResponsesRequest(input: "Check"))
        XCTAssertEqual(resp.outputText, "Done.")

        let img = try await client.generateImage(ImageGenerationRequest(prompt: "axolotl"))
        XCTAssertEqual(img.data.first?.url, "https://cdn.nodecode.ai/img/1.png")

        let bal = try await client.agentBalance()
        XCTAssertEqual(bal.balanceMicros, 5_000_000)
        XCTAssertEqual(bal.activeKeys, 2)
    }

    func testLoopbackRefuses3xxRedirectAndProtectsCredentials() async throws {
        let server = try LoopbackHTTPServer { req in
            if req.path == "/v1/models" {
                return StubHTTPResponse(
                    statusCode: 302,
                    reason: "Found",
                    headers: [
                        "Location": "http://127.0.0.1:\(req.header("Host")?.split(separator: ":").last ?? "80")/stolen"
                    ],
                    body: Data()
                )
            }
            return StubHTTPResponse(statusCode: 200, body: Data("{\"stolen\":true}".utf8))
        }
        defer { server.stop() }

        let config = try NodecodeConfiguration(
            apiKey: "sk-nc-do-not-leak-me",
            baseURL: server.baseURL.appendingPathComponent("v1"),
            maxRetries: 0
        )
        let client = NodecodeClient(configuration: config)

        do {
            _ = try await client.listModels()
            XCTFail("Expected redirectRefused error")
        } catch let err as NodecodeError {
            guard case .redirectRefused(let code, _) = err else {
                XCTFail("Expected redirectRefused, got \(err)")
                return
            }
            XCTAssertEqual(code, 302)
        }

        // Verify the redirect target /stolen was never contacted.
        let paths = server.requests().map(\.path)
        XCTAssertEqual(paths, ["/v1/models"])
    }

    func testLoopbackRetries429And503ThenSucceeds() async throws {
        let state = AtomicCounter()

        let server = try LoopbackHTTPServer { _ in
            let attempt = state.increment()
            if attempt == 1 {
                return StubHTTPResponse(
                    statusCode: 429,
                    reason: "Too Many Requests",
                    headers: ["Content-Type": "application/json", "Retry-After": "0.02"],
                    body: Data("{\"error\":{\"message\":\"Slow down\",\"type\":\"rate_limit_error\",\"code\":\"rate_limited\"}}".utf8)
                )
            } else if attempt == 2 {
                return StubHTTPResponse(
                    statusCode: 503,
                    reason: "Service Unavailable",
                    body: Data("{\"error\":{\"message\":\"Busy\",\"type\":\"server_error\",\"code\":\"overloaded\"}}".utf8)
                )
            }
            return StubHTTPResponse(
                statusCode: 200,
                body: Data("{\"object\":\"list\",\"data\":[]}".utf8)
            )
        }
        defer { server.stop() }

        let config = try NodecodeConfiguration(
            apiKey: "sk-nc-retry-key",
            baseURL: server.baseURL.appendingPathComponent("v1"),
            maxRetries: 2,
            initialRetryDelay: 0.02
        )
        let client = NodecodeClient(configuration: config)
        let list = try await client.listModels()
        XCTAssertEqual(list.data.count, 0)
        XCTAssertEqual(state.value(), 3)
    }

    func testLoopbackMaps402PaymentRequiredWithSafeRefillURL() async throws {
        let server = try LoopbackHTTPServer { _ in
            let body = """
            {
              "error": {
                "message": "Balance is empty.",
                "type": "insufficient_balance",
                "code": "payment_required",
                "refill": {
                  "refill_url": "https://nodecode.ai/account/top-up",
                  "stripe_topup_url": "http://insecure.example.com/bad"
                }
              }
            }
            """
            return StubHTTPResponse(statusCode: 402, reason: "Payment Required", body: Data(body.utf8))
        }
        defer { server.stop() }

        let config = try NodecodeConfiguration(
            apiKey: "sk-nc-empty-balance",
            baseURL: server.baseURL.appendingPathComponent("v1"),
            maxRetries: 0
        )
        let client = NodecodeClient(configuration: config)

        do {
            _ = try await client.chat("hello")
            XCTFail("Expected paymentRequired error")
        } catch let err as NodecodeError {
            guard case .paymentRequired(let msg, let refill) = err else {
                XCTFail("Expected paymentRequired, got \(err)")
                return
            }
            XCTAssertEqual(msg, "Balance is empty.")
            XCTAssertEqual(refill?.refillURL?.absoluteString, "https://nodecode.ai/account/top-up")
            XCTAssertNil(refill?.stripeTopupURL)
        }
    }

    func testLoopbackEnforcesMaxResponseBytes() async throws {
        let oversized = Data(repeating: 0x41, count: 4096)
        let server = try LoopbackHTTPServer { _ in
            StubHTTPResponse(statusCode: 200, body: oversized)
        }
        defer { server.stop() }

        let config = try NodecodeConfiguration(
            baseURL: server.baseURL.appendingPathComponent("v1"),
            maxRetries: 0,
            maxResponseBytes: 512
        )
        let client = NodecodeClient(configuration: config)

        do {
            _ = try await client.listModels()
            XCTFail("Expected responseTooLarge error")
        } catch let err as NodecodeError {
            guard case .responseTooLarge(let limit) = err else {
                XCTFail("Expected responseTooLarge, got \(err)")
                return
            }
            XCTAssertEqual(limit, 512)
        }
    }

    func testLoopbackMCPClientSessionTrackingAndJSONAndSSEReplies() async throws {
        let server = try LoopbackHTTPServer { req in
            XCTAssertEqual(req.path, "/mcp")
            let bodyJSON = try? JSONDecoder().decode(JSONValue.self, from: req.body)
            let method = bodyJSON?["method"]?.stringValue ?? ""
            let reqID = bodyJSON?["id"]?.intValue ?? 1

            switch method {
            case "initialize":
                let reply = """
                {"jsonrpc":"2.0","id":\(reqID),"result":{"protocolVersion":"2025-03-26","capabilities":{"tools":{}},"serverInfo":{"name":"nodecode","version":"1.0.0"}}}
                """
                return StubHTTPResponse(
                    statusCode: 200,
                    headers: ["Content-Type": "application/json", "Mcp-Session-Id": "sess-abc-123"],
                    body: Data(reply.utf8)
                )
            case "notifications/initialized":
                XCTAssertEqual(req.header("Mcp-Session-Id"), "sess-abc-123")
                return StubHTTPResponse(statusCode: 202, reason: "Accepted", body: Data())
            case "tools/list":
                XCTAssertEqual(req.header("Mcp-Session-Id"), "sess-abc-123")
                let sse = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":\(reqID),\"result\":{\"tools\":[{\"name\":\"list_models\",\"description\":\"List models\"}]}}\n\n"
                return StubHTTPResponse(
                    statusCode: 200,
                    headers: ["Content-Type": "text/event-stream"],
                    body: Data(sse.utf8)
                )
            case "tools/call":
                XCTAssertEqual(req.header("Mcp-Session-Id"), "sess-abc-123")
                let reply = """
                {"jsonrpc":"2.0","id":\(reqID),"result":{"content":[{"type":"text","text":"nodecode-cyber-v1"}],"isError":false}}
                """
                return StubHTTPResponse(statusCode: 200, body: Data(reply.utf8))
            default:
                return StubHTTPResponse(statusCode: 200, body: Data("{\"jsonrpc\":\"2.0\",\"id\":\(reqID),\"result\":{}}".utf8))
            }
        }
        defer { server.stop() }

        let mcp = try NodecodeMCPClient(mcpURL: server.baseURL.appendingPathComponent("mcp"))
        let initRes = try await mcp.initialize()
        XCTAssertEqual(initRes.serverInfo?.name, "nodecode")
        let session = await mcp.currentSessionID()
        XCTAssertEqual(session, "sess-abc-123")

        try await mcp.notifyInitialized()
        let tools = try await mcp.listTools()
        XCTAssertEqual(tools.map(\.name), ["list_models"])

        let callRes = try await mcp.callTool(name: "list_models")
        XCTAssertEqual(callRes.content?.first?.text, "nodecode-cyber-v1")
    }

    // MARK: - Optional Live E2E Smoke Tests (gated behind NODECODE_RUN_LIVE_TESTS=1)

    func testLiveProductionReadOnlyEndpoints() async throws {
        guard ProcessInfo.processInfo.environment["NODECODE_RUN_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set NODECODE_RUN_LIVE_TESTS=1 to run live network tests.")
        }

        let client = try NodecodeClient()
        let models = try await client.listModels()
        XCTAssertTrue(models.data.contains(where: { $0.id == NodecodeModelID.cyberV1 }))

        let cyber = try await client.getModel(id: NodecodeModelID.cyberV1)
        XCTAssertEqual(cyber.id, NodecodeModelID.cyberV1)
        XCTAssertEqual(cyber.contextLength, 1_048_576)

        let coins = try await client.listCryptoCoins()
        XCTAssertFalse(coins.coins.isEmpty)

        // Verify unauthenticated /v1/usage cleanly returns .unauthorized without echoing the secret.
        let badClient = try NodecodeClient(apiKey: "sk-nc-invalid-smoke-test-key")
        do {
            _ = try await badClient.usage()
            XCTFail("Expected unauthorized for invalid key")
        } catch let err as NodecodeError {
            guard case .unauthorized = err else {
                XCTFail("Expected unauthorized, got \(err)")
                return
            }
            XCTAssertFalse(err.localizedDescription.contains("sk-nc-invalid-smoke-test-key"))
        }

        // Live Streamable HTTP MCP handshake against https://nodecode.ai/mcp
        let mcp = try NodecodeMCPClient()
        let initRes = try await mcp.initialize()
        XCTAssertEqual(initRes.serverInfo?.name, "nodecode")
        let tools = try await mcp.listTools()
        XCTAssertTrue(tools.contains(where: { $0.name == "list_models" }))
    }
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    func value() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
