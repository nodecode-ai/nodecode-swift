import Foundation

/// Default endpoints and protocol constants for the Nodecode API.
public enum NodecodeDefaults {
    /// Default inference API base URL (`https://api.nodecode.ai/v1`).
    public static let apiBaseURL = URL(string: "https://api.nodecode.ai/v1")!
    /// Default Nodecode web/agent API base URL (`https://nodecode.ai`).
    public static let siteBaseURL = URL(string: "https://nodecode.ai")!
    /// Default Streamable HTTP MCP endpoint (`https://nodecode.ai/mcp`).
    public static let mcpURL = URL(string: "https://nodecode.ai/mcp")!
    /// Default Anthropic Messages API version header.
    public static let anthropicVersion = "2023-06-01"
    /// Default SDK version string.
    public static let sdkVersion = "1.0.0"
    /// Default `User-Agent` header sent on requests.
    public static let userAgent = "nodecode-swift/\(sdkVersion)"
    /// Default response body cap (8 MiB).
    public static let maxResponseBytes = 8 * 1024 * 1024
}

/// Canonical model identifiers served by the Nodecode API.
public enum NodecodeModelID {
    /// Cyber v1 (`nodecode-cyber-v1`): abliterated DeepSeek V4.1 Flash 1017 with 1M context.
    public static let cyberV1 = "nodecode-cyber-v1"
    /// Decide v1 (`nodecode-decide-v1`): fast classifier and decision model.
    public static let decideV1 = "nodecode-decide-v1"
    /// Image v1 (`nodecode-image-v1`): image generation model.
    public static let imageV1 = "nodecode-image-v1"
}

/// Configuration for ``NodecodeClient`` and ``NodecodeMCPClient``.
public struct NodecodeConfiguration: Sendable, Equatable {
    /// Nodecode API key (`sk-nc-...`). Optional for unauthenticated endpoints like `GET /v1/models`.
    public var apiKey: String?
    /// Base URL for `/v1/*` inference endpoints (default `https://api.nodecode.ai/v1`).
    public var baseURL: URL
    /// Base URL for `/api/v1/agent/*` endpoints (default `https://nodecode.ai`).
    public var siteBaseURL: URL
    /// URL for the Streamable HTTP MCP endpoint (default `https://nodecode.ai/mcp`).
    public var mcpURL: URL
    /// Per-request timeout in seconds.
    public var timeoutInterval: TimeInterval
    /// Maximum automatic retry attempts for transient `429` and `5xx` responses.
    public var maxRetries: Int
    /// Initial retry backoff delay in seconds.
    public var initialRetryDelay: TimeInterval
    /// Maximum response size in bytes accepted from the server.
    public var maxResponseBytes: Int
    /// Permit plain `http://` URLs on non-loopback hosts. Defaults to `false`.
    public var allowInsecureHTTP: Bool
    /// `User-Agent` header value sent on outbound requests.
    public var userAgent: String
    /// Additional HTTP headers attached to every request.
    public var extraHeaders: [String: String]

    public init(
        apiKey: String? = nil,
        baseURL: URL = NodecodeDefaults.apiBaseURL,
        siteBaseURL: URL = NodecodeDefaults.siteBaseURL,
        mcpURL: URL = NodecodeDefaults.mcpURL,
        timeoutInterval: TimeInterval = 120,
        maxRetries: Int = 2,
        initialRetryDelay: TimeInterval = 0.5,
        maxResponseBytes: Int = NodecodeDefaults.maxResponseBytes,
        allowInsecureHTTP: Bool = false,
        userAgent: String = NodecodeDefaults.userAgent,
        extraHeaders: [String: String] = [:]
    ) throws {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedKey = (trimmedKey?.isEmpty == false) ? trimmedKey : nil

        try Self.validateURL(baseURL, allowInsecureHTTP: allowInsecureHTTP)
        try Self.validateURL(siteBaseURL, allowInsecureHTTP: allowInsecureHTTP)
        try Self.validateURL(mcpURL, allowInsecureHTTP: allowInsecureHTTP)

        guard timeoutInterval > 0 else {
            throw NodecodeError.invalidConfiguration("timeoutInterval must be greater than zero.")
        }
        guard maxRetries >= 0 else {
            throw NodecodeError.invalidConfiguration("maxRetries must be non-negative.")
        }
        guard maxResponseBytes > 0 else {
            throw NodecodeError.invalidConfiguration("maxResponseBytes must be greater than zero.")
        }

        self.apiKey = normalizedKey
        self.baseURL = Self.stripTrailingSlash(baseURL)
        self.siteBaseURL = Self.stripTrailingSlash(siteBaseURL)
        self.mcpURL = Self.stripTrailingSlash(mcpURL)
        self.timeoutInterval = timeoutInterval
        self.maxRetries = maxRetries
        self.initialRetryDelay = max(0.01, initialRetryDelay)
        self.maxResponseBytes = maxResponseBytes
        self.allowInsecureHTTP = allowInsecureHTTP
        self.userAgent = userAgent
        self.extraHeaders = extraHeaders
    }

    /// Loads configuration from process environment variables:
    /// `NODECODE_API_KEY`, `NODECODE_BASE_URL`, `NODECODE_SITE_URL`, and `NODECODE_MCP_URL`.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment,
        allowInsecureHTTP: Bool = false
    ) throws -> NodecodeConfiguration {
        let apiKey = environment["NODECODE_API_KEY"]
        let baseURL = try parseOptionalURL(environment["NODECODE_BASE_URL"], defaultURL: NodecodeDefaults.apiBaseURL, name: "NODECODE_BASE_URL")
        let siteBaseURL = try parseOptionalURL(environment["NODECODE_SITE_URL"], defaultURL: NodecodeDefaults.siteBaseURL, name: "NODECODE_SITE_URL")
        let mcpURL = try parseOptionalURL(environment["NODECODE_MCP_URL"], defaultURL: NodecodeDefaults.mcpURL, name: "NODECODE_MCP_URL")

        return try NodecodeConfiguration(
            apiKey: apiKey,
            baseURL: baseURL,
            siteBaseURL: siteBaseURL,
            mcpURL: mcpURL,
            allowInsecureHTTP: allowInsecureHTTP
        )
    }

    /// Validates that a URL uses HTTPS unless it targets loopback or `allowInsecureHTTP` is set.
    public static func validateURL(_ url: URL, allowInsecureHTTP: Bool) throws {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else {
            throw NodecodeError.invalidConfiguration("URL must include a scheme and host.")
        }
        if scheme == "https" {
            return
        }
        if scheme == "http" {
            if allowInsecureHTTP || isLoopbackHost(host) {
                return
            }
            throw NodecodeError.insecureURL(url.absoluteString)
        }
        throw NodecodeError.invalidConfiguration("Unsupported URL scheme: \(scheme).")
    }

    /// Returns `true` for local loopback hostnames (`localhost`, `127.0.0.1`, `::1`, `[::1]`).
    public static func isLoopbackHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "localhost"
            || lower == "127.0.0.1"
            || lower == "::1"
            || lower == "[::1]"
    }

    /// Returns a validated HTTPS URL for safe display/navigation, or `nil` if non-HTTPS.
    public static func sanitizeExternalHTTPSURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    private static func parseOptionalURL(_ raw: String?, defaultURL: URL, name: String) throws -> URL {
        guard let raw else { return defaultURL }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return defaultURL }
        guard let parsed = URL(string: trimmed) else {
            throw NodecodeError.invalidConfiguration("\(name) is not a valid URL.")
        }
        return parsed
    }

    private static func stripTrailingSlash(_ url: URL) -> URL {
        var text = url.absoluteString
        while text.count > 1 && text.hasSuffix("/") {
            text.removeLast()
        }
        return URL(string: text) ?? url
    }
}
