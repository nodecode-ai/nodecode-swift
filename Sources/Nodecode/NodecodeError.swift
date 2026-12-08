import Foundation

/// Utility that redacts Nodecode API keys and auth headers from diagnostic strings.
public enum NodecodeRedactor {
    /// Replaces API keys (`sk-nc-...`, `sk-ant-...`, `Bearer ...`) with `[REDACTED]`.
    public static func redact(_ input: String) -> String {
        var result = input
        let patterns = [
            "sk-nc-[A-Za-z0-9_\\-\\.]{6,}",
            "sk-ant-[A-Za-z0-9_\\-\\.]{6,}",
            "(?i)(Bearer\\s+)[A-Za-z0-9_\\-\\.=:+/]{6,}",
            "(?i)(x-api-key\\s*[:=]\\s*)[A-Za-z0-9_\\-\\.=:+/]{6,}"
        ]
        for (idx, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
                continue
            }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            let template = idx < 2 ? "[REDACTED]" : "$1[REDACTED]"
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: template)
        }
        return result
    }
}

/// Optional refill details returned alongside HTTP `402 Payment Required` errors.
public struct RefillInfo: Sendable, Equatable {
    public let refillURL: URL?
    public let stripeTopupURL: URL?
    public let x402TopupURL: URL?
    public let raw: JSONValue?

    public init(
        refillURL: URL? = nil,
        stripeTopupURL: URL? = nil,
        x402TopupURL: URL? = nil,
        raw: JSONValue? = nil
    ) {
        self.refillURL = refillURL
        self.stripeTopupURL = stripeTopupURL
        self.x402TopupURL = x402TopupURL
        self.raw = raw
    }
}

/// Errors thrown by ``NodecodeClient`` and ``NodecodeMCPClient``.
public enum NodecodeError: Error, LocalizedError, Sendable, Equatable {
    case invalidConfiguration(String)
    case insecureURL(String)
    case missingAPIKey
    case redirectRefused(statusCode: Int, location: String?)
    case responseTooLarge(limit: Int)
    case unauthorized(message: String, code: String?)
    case paymentRequired(message: String, refill: RefillInfo?)
    case rateLimited(retryAfter: TimeInterval?, message: String)
    case httpError(statusCode: Int, message: String, type: String?, code: String?)
    case decodingError(String)
    case mcpError(code: Int, message: String)
    case transportError(String)

    public var errorDescription: String? {
        let raw: String
        switch self {
        case .invalidConfiguration(let reason):
            raw = "Invalid Nodecode configuration: \(reason)"
        case .insecureURL(let url):
            raw = "Refused insecure plain HTTP URL for non-loopback host: \(url)"
        case .missingAPIKey:
            raw = "A Nodecode API key is required for this endpoint. Set apiKey or NODECODE_API_KEY."
        case .redirectRefused(let statusCode, let location):
            if let location {
                raw = "Refused HTTP \(statusCode) redirect to \(location) to protect credentials."
            } else {
                raw = "Refused HTTP \(statusCode) redirect to protect credentials."
            }
        case .responseTooLarge(let limit):
            raw = "Response exceeded maximum allowed size of \(limit) bytes."
        case .unauthorized(let message, let code):
            if let code {
                raw = "Authentication failed (\(code)): \(message)"
            } else {
                raw = "Authentication failed: \(message)"
            }
        case .paymentRequired(let message, let refill):
            if let url = refill?.refillURL {
                raw = "Insufficient balance: \(message) Top up at \(url.absoluteString)"
            } else {
                raw = "Insufficient balance: \(message)"
            }
        case .rateLimited(let retryAfter, let message):
            if let retryAfter {
                raw = "Rate limited (retry after \(Int(ceil(retryAfter)))s): \(message)"
            } else {
                raw = "Rate limited: \(message)"
            }
        case .httpError(let statusCode, let message, _, let code):
            if let code {
                raw = "Nodecode API error HTTP \(statusCode) (\(code)): \(message)"
            } else {
                raw = "Nodecode API error HTTP \(statusCode): \(message)"
            }
        case .decodingError(let reason):
            raw = "Failed to decode Nodecode response: \(reason)"
        case .mcpError(let code, let message):
            raw = "MCP JSON-RPC error \(code): \(message)"
        case .transportError(let reason):
            raw = "Network transport error: \(reason)"
        }
        return NodecodeRedactor.redact(raw)
    }
}
