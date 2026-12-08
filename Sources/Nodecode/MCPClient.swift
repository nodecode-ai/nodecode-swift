import Foundation

/// Server identity returned by MCP `initialize`.
public struct MCPServerInfo: Codable, Sendable, Equatable {
    public let name: String
    public let version: String?
}

/// Result of an MCP `initialize` handshake.
public struct MCPInitializeResult: Codable, Sendable, Equatable {
    public let protocolVersion: String?
    public let capabilities: JSONValue?
    public let serverInfo: MCPServerInfo?
    public let instructions: String?
}

/// Tool descriptor returned by MCP `tools/list`.
public struct MCPTool: Codable, Sendable, Equatable {
    public let name: String
    public let description: String?
    public let inputSchema: JSONValue?
}

/// Resource descriptor returned by MCP `resources/list`.
public struct MCPResource: Codable, Sendable, Equatable {
    public let uri: String
    public let name: String?
    public let description: String?
    public let mimeType: String?
}

/// Content item returned by MCP `tools/call`.
public struct MCPContentItem: Codable, Sendable, Equatable {
    public let type: String
    public let text: String?
    public let mimeType: String?
    public let data: String?
}

/// Result of MCP `tools/call`.
public struct MCPCallToolResult: Codable, Sendable, Equatable {
    public let content: [MCPContentItem]?
    public let isError: Bool?
    public let structuredContent: JSONValue?
}

/// Result item from MCP `resources/read`.
public struct MCPResourceContent: Codable, Sendable, Equatable {
    public let uri: String?
    public let mimeType: String?
    public let text: String?
    public let blob: String?
}

public struct MCPReadResourceResult: Codable, Sendable, Equatable {
    public let contents: [MCPResourceContent]
}

private struct MCPToolListResult: Codable {
    let tools: [MCPTool]
}

private struct MCPResourceListResult: Codable {
    let resources: [MCPResource]
}

private struct JSONRPCErrorObject: Codable {
    let code: Int
    let message: String
}

private struct JSONRPCEnvelope: Codable {
    let jsonrpc: String?
    let id: JSONValue?
    let result: JSONValue?
    let error: JSONRPCErrorObject?
}

/// Stateful Streamable HTTP MCP (JSON-RPC 2.0) client targeting `https://nodecode.ai/mcp`.
/// Automatically tracks `Mcp-Session-Id` headers and decodes both `application/json` and `text/event-stream` replies.
public actor NodecodeMCPClient {
    public let configuration: NodecodeConfiguration
    private let transport: HTTPTransport
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var nextID: Int64 = 1
    private var sessionID: String?

    public init(
        configuration: NodecodeConfiguration,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.configuration = configuration
        self.transport = transport
    }

    public init(
        mcpURL: URL = NodecodeDefaults.mcpURL,
        apiKey: String? = nil,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) throws {
        let config = try NodecodeConfiguration(apiKey: apiKey, mcpURL: mcpURL)
        self.init(configuration: config, transport: transport)
    }

    /// Returns the active `Mcp-Session-Id`, if the server issued one.
    public func currentSessionID() -> String? {
        sessionID
    }

    /// Performs the MCP `initialize` handshake.
    public func initialize(
        clientName: String = "nodecode-swift",
        clientVersion: String = NodecodeDefaults.sdkVersion,
        protocolVersion: String = "2025-03-26"
    ) async throws -> MCPInitializeResult {
        let params: JSONValue = [
            "protocolVersion": .string(protocolVersion),
            "capabilities": [:],
            "clientInfo": [
                "name": .string(clientName),
                "version": .string(clientVersion)
            ]
        ]
        return try await rpcCall(method: "initialize", params: params)
    }

    /// Sends the `notifications/initialized` notification after ``initialize(clientName:clientVersion:protocolVersion:)``.
    public func notifyInitialized() async throws {
        let payload: JSONValue = [
            "jsonrpc": "2.0",
            "method": "notifications/initialized"
        ]
        _ = try await sendMCPPayload(payload)
    }

    /// Lists tools exposed by the MCP server (`tools/list`).
    public func listTools() async throws -> [MCPTool] {
        let result: MCPToolListResult = try await rpcCall(method: "tools/list", params: [:])
        return result.tools
    }

    /// Invokes a tool on the MCP server (`tools/call`).
    public func callTool(name: String, arguments: [String: JSONValue] = [:]) async throws -> MCPCallToolResult {
        let params: JSONValue = [
            "name": .string(name),
            "arguments": .object(arguments)
        ]
        return try await rpcCall(method: "tools/call", params: params)
    }

    /// Lists resources exposed by the MCP server (`resources/list`).
    public func listResources() async throws -> [MCPResource] {
        let result: MCPResourceListResult = try await rpcCall(method: "resources/list", params: [:])
        return result.resources
    }

    /// Reads a resource by URI (`resources/read`).
    public func readResource(uri: String) async throws -> MCPReadResourceResult {
        try await rpcCall(method: "resources/read", params: ["uri": .string(uri)])
    }

    /// Sends an MCP `ping` request.
    public func ping() async throws {
        let _: JSONValue = try await rpcCall(method: "ping", params: [:])
    }

    // MARK: - Internal JSON-RPC over Streamable HTTP

    private func rpcCall<T: Decodable>(method: String, params: JSONValue) async throws -> T {
        let requestID = nextID
        nextID += 1

        let payload: JSONValue = [
            "jsonrpc": "2.0",
            "id": .int(requestID),
            "method": .string(method),
            "params": params
        ]

        let response = try await sendMCPPayload(payload)
        let envelope = try decodeEnvelope(from: response, expectedID: requestID)

        if let rpcErr = envelope.error {
            throw NodecodeError.mcpError(code: rpcErr.code, message: NodecodeRedactor.redact(rpcErr.message))
        }
        guard let resultValue = envelope.result else {
            throw NodecodeError.decodingError("MCP response missing result field.")
        }

        do {
            let resultBytes = try encoder.encode(resultValue)
            return try decoder.decode(T.self, from: resultBytes)
        } catch {
            throw NodecodeError.decodingError("Failed to decode MCP result: \(error.localizedDescription)")
        }
    }

    private func sendMCPPayload(_ payload: JSONValue) async throws -> HTTPResponse {
        let bodyData = try encoder.encode(payload)
        var headers = configuration.extraHeaders
        headers["User-Agent"] = configuration.userAgent
        headers["Content-Type"] = "application/json"
        headers["Accept"] = "application/json, text/event-stream"
        if let key = configuration.apiKey {
            headers["Authorization"] = "Bearer \(key)"
        }
        if let sessionID {
            headers["Mcp-Session-Id"] = sessionID
        }

        let request = HTTPRequest(
            method: .post,
            url: configuration.mcpURL,
            headers: headers,
            body: bodyData,
            timeoutInterval: configuration.timeoutInterval
        )

        let response = try await transport.send(request, maxResponseBytes: configuration.maxResponseBytes)
        if let newSessionID = response.header("Mcp-Session-Id"), !newSessionID.isEmpty {
            self.sessionID = newSessionID
        }

        guard (200...299).contains(response.statusCode) else {
            let text = String(data: response.body, encoding: .utf8) ?? "HTTP \(response.statusCode)"
            throw NodecodeError.httpError(
                statusCode: response.statusCode,
                message: NodecodeRedactor.redact(String(text.prefix(400))),
                type: nil,
                code: nil
            )
        }

        return response
    }

    private func decodeEnvelope(from response: HTTPResponse, expectedID: Int64) throws -> JSONRPCEnvelope {
        let contentType = (response.header("Content-Type") ?? "").lowercased()

        if contentType.contains("text/event-stream") {
            var parser = SSEParser()
            var events = parser.feed(response.body)
            events.append(contentsOf: parser.finish())

            var lastEnvelope: JSONRPCEnvelope?
            for event in events {
                let raw = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty, let data = raw.data(using: .utf8) else { continue }
                if let env = try? decoder.decode(JSONRPCEnvelope.self, from: data) {
                    lastEnvelope = env
                    if env.id?.int64Value == expectedID {
                        return env
                    }
                }
            }
            if let lastEnvelope {
                return lastEnvelope
            }
            throw NodecodeError.decodingError("No JSON-RPC envelope found in MCP event stream.")
        }

        do {
            return try decoder.decode(JSONRPCEnvelope.self, from: response.body)
        } catch {
            throw NodecodeError.decodingError("Invalid MCP JSON-RPC payload: \(error.localizedDescription)")
        }
    }
}
