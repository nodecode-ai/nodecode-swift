import Foundation

// MARK: - Models Catalog

public struct LongContextPricing: Codable, Sendable, Equatable {
    public let overTokens: Int
    public let cachedInputTimes: Double

    enum CodingKeys: String, CodingKey {
        case overTokens = "over_tokens"
        case cachedInputTimes = "cached_input_times"
    }
}

public struct ModelPricing: Codable, Sendable, Equatable {
    public let inputPerMillion: Double?
    public let cachedInputPerMillion: Double?
    public let outputPerMillion: Double?
    public let perImage: Double?
    public let currency: String?
    public let longContext: LongContextPricing?

    enum CodingKeys: String, CodingKey {
        case inputPerMillion = "input_per_million"
        case cachedInputPerMillion = "cached_input_per_million"
        case outputPerMillion = "output_per_million"
        case perImage = "per_image"
        case currency
        case longContext = "long_context"
    }
}

public struct NodecodeModel: Codable, Sendable, Equatable {
    public let id: String
    public let object: String?
    public let created: Int?
    public let ownedBy: String?
    public let name: String?
    public let kind: String?
    public let contextLength: Int?
    public let maxOutputTokens: Int?
    public let pricing: ModelPricing?

    enum CodingKeys: String, CodingKey {
        case id, object, created, name, kind, pricing
        case ownedBy = "owned_by"
        case contextLength = "context_length"
        case maxOutputTokens = "max_output_tokens"
    }
}

public struct OnboardingEndpoints: Codable, Sendable, Equatable {
    public let coinsURL: String?
    public let challengeURL: String?
    public let ordersURL: String?
    public let openAPIURL: String?
    public let skillURL: String?
    public let x402KeyURL: String?

    enum CodingKeys: String, CodingKey {
        case coinsURL = "coins_url"
        case challengeURL = "challenge_url"
        case ordersURL = "orders_url"
        case openAPIURL = "openapi_url"
        case skillURL = "skill_url"
        case x402KeyURL = "x402_key_url"
    }
}

public struct ModelListResponse: Codable, Sendable, Equatable {
    public let object: String?
    public let data: [NodecodeModel]
    public let onboarding: OnboardingEndpoints?
}

// MARK: - OpenAI-Compatible Chat Completions

public enum ChatRole: String, Codable, Sendable, Equatable {
    case system
    case developer
    case user
    case assistant
    case tool
}

public struct FunctionCall: Codable, Sendable, Equatable {
    public let name: String
    public let arguments: String

    public init(name: String, arguments: String) {
        self.name = name
        self.arguments = arguments
    }
}

public struct ToolCall: Codable, Sendable, Equatable {
    public let id: String
    public let type: String
    public let function: FunctionCall

    public init(id: String, type: String = "function", function: FunctionCall) {
        self.id = id
        self.type = type
        self.function = function
    }
}

public struct ChatMessage: Codable, Sendable, Equatable {
    public var role: ChatRole
    public var content: String?
    public var name: String?
    public var toolCallId: String?
    public var toolCalls: [ToolCall]?

    enum CodingKeys: String, CodingKey {
        case role, content, name
        case toolCallId = "tool_call_id"
        case toolCalls = "tool_calls"
    }

    public init(
        role: ChatRole,
        content: String? = nil,
        name: String? = nil,
        toolCallId: String? = nil,
        toolCalls: [ToolCall]? = nil
    ) {
        self.role = role
        self.content = content
        self.name = name
        self.toolCallId = toolCallId
        self.toolCalls = toolCalls
    }

    public static func system(_ content: String) -> ChatMessage {
        ChatMessage(role: .system, content: content)
    }

    public static func user(_ content: String) -> ChatMessage {
        ChatMessage(role: .user, content: content)
    }

    public static func assistant(_ content: String) -> ChatMessage {
        ChatMessage(role: .assistant, content: content)
    }

    public static func tool(callId: String, content: String) -> ChatMessage {
        ChatMessage(role: .tool, content: content, toolCallId: callId)
    }
}

public struct FunctionDefinition: Codable, Sendable, Equatable {
    public let name: String
    public let description: String?
    public let parameters: JSONValue?

    public init(name: String, description: String? = nil, parameters: JSONValue? = nil) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

public struct ToolDefinition: Codable, Sendable, Equatable {
    public let type: String
    public let function: FunctionDefinition

    public init(type: String = "function", function: FunctionDefinition) {
        self.type = type
        self.function = function
    }
}

public struct ChatCompletionRequest: Codable, Sendable, Equatable {
    public var model: String
    public var messages: [ChatMessage]
    public var maxTokens: Int?
    public var temperature: Double?
    public var topP: Double?
    public var stop: [String]?
    public var stream: Bool?
    public var tools: [ToolDefinition]?
    public var toolChoice: JSONValue?
    public var user: String?

    enum CodingKeys: String, CodingKey {
        case model, messages, temperature, stop, stream, tools, user
        case maxTokens = "max_tokens"
        case topP = "top_p"
        case toolChoice = "tool_choice"
    }

    public init(
        model: String = NodecodeModelID.cyberV1,
        messages: [ChatMessage],
        maxTokens: Int? = nil,
        temperature: Double? = nil,
        topP: Double? = nil,
        stop: [String]? = nil,
        stream: Bool? = nil,
        tools: [ToolDefinition]? = nil,
        toolChoice: JSONValue? = nil,
        user: String? = nil
    ) {
        self.model = model
        self.messages = messages
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.topP = topP
        self.stop = stop
        self.stream = stream
        self.tools = tools
        self.toolChoice = toolChoice
        self.user = user
    }
}

public struct ChatResponseMessage: Codable, Sendable, Equatable {
    public let role: String?
    public let content: String?
    /// Reasoning trace emitted by Cyber v1 before the final answer.
    public let reasoning: String?
    public let reasoningContent: String?
    public let toolCalls: [ToolCall]?

    enum CodingKeys: String, CodingKey {
        case role, content, reasoning
        case reasoningContent = "reasoning_content"
        case toolCalls = "tool_calls"
    }

    /// Unified reasoning text across `reasoning` and `reasoning_content`.
    public var effectiveReasoning: String? {
        reasoning ?? reasoningContent
    }
}

public struct ChatChoice: Codable, Sendable, Equatable {
    public let index: Int
    public let message: ChatResponseMessage
    public let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case index, message
        case finishReason = "finish_reason"
    }
}

public struct PromptTokensDetails: Codable, Sendable, Equatable {
    public let cachedTokens: Int?

    enum CodingKeys: String, CodingKey {
        case cachedTokens = "cached_tokens"
    }
}

public struct TokenUsage: Codable, Sendable, Equatable {
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let totalTokens: Int?
    public let promptTokensDetails: PromptTokensDetails?

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case promptTokensDetails = "prompt_tokens_details"
    }
}

public struct ChatCompletionResponse: Codable, Sendable, Equatable {
    public let id: String?
    public let object: String?
    public let created: Int?
    public let model: String?
    public let choices: [ChatChoice]
    public let usage: TokenUsage?

    /// Convenience accessor for the first choice's assistant content.
    public var firstContent: String? {
        choices.first?.message.content
    }

    /// Convenience accessor for the first choice's reasoning trace.
    public var firstReasoning: String? {
        choices.first?.message.effectiveReasoning
    }
}

// MARK: - Streaming Chat Completion Chunks

public struct FunctionCallDelta: Codable, Sendable, Equatable {
    public let name: String?
    public let arguments: String?
}

public struct ToolCallDelta: Codable, Sendable, Equatable {
    public let index: Int?
    public let id: String?
    public let type: String?
    public let function: FunctionCallDelta?
}

public struct ChatDelta: Codable, Sendable, Equatable {
    public let role: String?
    public let content: String?
    public let reasoning: String?
    public let reasoningContent: String?
    public let toolCalls: [ToolCallDelta]?

    enum CodingKeys: String, CodingKey {
        case role, content, reasoning
        case reasoningContent = "reasoning_content"
        case toolCalls = "tool_calls"
    }

    public var effectiveReasoning: String? {
        reasoning ?? reasoningContent
    }
}

public struct ChatChunkChoice: Codable, Sendable, Equatable {
    public let index: Int
    public let delta: ChatDelta
    public let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case index, delta
        case finishReason = "finish_reason"
    }
}

public struct ChatCompletionChunk: Codable, Sendable, Equatable {
    public let id: String?
    public let object: String?
    public let created: Int?
    public let model: String?
    public let choices: [ChatChunkChoice]
    public let usage: TokenUsage?

    public var deltaContent: String? {
        choices.first?.delta.content
    }

    public var deltaReasoning: String? {
        choices.first?.delta.effectiveReasoning
    }
}

// MARK: - Anthropic Messages API Compatible Wire (/v1/messages)

public struct AnthropicMessage: Codable, Sendable, Equatable {
    public var role: String
    public var content: JSONValue

    public init(role: String, text: String) {
        self.role = role
        self.content = .string(text)
    }

    public init(role: String, content: JSONValue) {
        self.role = role
        self.content = content
    }
}

public struct AnthropicMessageRequest: Codable, Sendable, Equatable {
    public var model: String
    public var messages: [AnthropicMessage]
    public var maxTokens: Int
    public var system: String?
    public var temperature: Double?
    public var topP: Double?
    public var stopSequences: [String]?
    public var stream: Bool?

    enum CodingKeys: String, CodingKey {
        case model, messages, system, temperature, stream
        case maxTokens = "max_tokens"
        case topP = "top_p"
        case stopSequences = "stop_sequences"
    }

    public init(
        model: String = NodecodeModelID.cyberV1,
        messages: [AnthropicMessage],
        maxTokens: Int = 1024,
        system: String? = nil,
        temperature: Double? = nil,
        topP: Double? = nil,
        stopSequences: [String]? = nil,
        stream: Bool? = nil
    ) {
        self.model = model
        self.messages = messages
        self.maxTokens = maxTokens
        self.system = system
        self.temperature = temperature
        self.topP = topP
        self.stopSequences = stopSequences
        self.stream = stream
    }
}

public struct AnthropicContentBlock: Codable, Sendable, Equatable {
    public let type: String
    public let text: String?
    public let thinking: String?
    public let id: String?
    public let name: String?
    public let input: JSONValue?
}

public struct AnthropicUsage: Codable, Sendable, Equatable {
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let cacheReadInputTokens: Int?
    public let cacheCreationInputTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadInputTokens = "cache_read_input_tokens"
        case cacheCreationInputTokens = "cache_creation_input_tokens"
    }
}

public struct AnthropicMessageResponse: Codable, Sendable, Equatable {
    public let id: String?
    public let type: String?
    public let role: String?
    public let model: String?
    public let content: [AnthropicContentBlock]
    public let stopReason: String?
    public let usage: AnthropicUsage?

    enum CodingKeys: String, CodingKey {
        case id, type, role, model, content, usage
        case stopReason = "stop_reason"
    }

    /// Concatenated text from all `text` content blocks.
    public var text: String {
        content.compactMap { $0.type == "text" ? $0.text : nil }.joined()
    }

    /// Concatenated reasoning from all `thinking` content blocks.
    public var thinking: String {
        content.compactMap { $0.type == "thinking" ? $0.thinking : nil }.joined()
    }
}

// MARK: - OpenAI Responses API Compatible Wire (/v1/responses)

public struct ResponsesRequest: Codable, Sendable, Equatable {
    public var model: String
    public var input: JSONValue
    public var instructions: String?
    public var maxOutputTokens: Int?
    public var temperature: Double?
    public var stream: Bool?

    enum CodingKeys: String, CodingKey {
        case model, input, instructions, temperature, stream
        case maxOutputTokens = "max_output_tokens"
    }

    public init(
        model: String = NodecodeModelID.cyberV1,
        input: String,
        instructions: String? = nil,
        maxOutputTokens: Int? = nil,
        temperature: Double? = nil,
        stream: Bool? = nil
    ) {
        self.model = model
        self.input = .string(input)
        self.instructions = instructions
        self.maxOutputTokens = maxOutputTokens
        self.temperature = temperature
        self.stream = stream
    }

    public init(
        model: String = NodecodeModelID.cyberV1,
        input: JSONValue,
        instructions: String? = nil,
        maxOutputTokens: Int? = nil,
        temperature: Double? = nil,
        stream: Bool? = nil
    ) {
        self.model = model
        self.input = input
        self.instructions = instructions
        self.maxOutputTokens = maxOutputTokens
        self.temperature = temperature
        self.stream = stream
    }
}

public struct ResponsesOutputContent: Codable, Sendable, Equatable {
    public let type: String?
    public let text: String?
}

public struct ResponsesOutputItem: Codable, Sendable, Equatable {
    public let id: String?
    public let type: String?
    public let role: String?
    public let content: [ResponsesOutputContent]?
    public let summary: [ResponsesOutputContent]?
}

public struct ResponsesResponse: Codable, Sendable, Equatable {
    public let id: String?
    public let object: String?
    public let status: String?
    public let model: String?
    public let output: [ResponsesOutputItem]?
    public let outputTextField: String?

    enum CodingKeys: String, CodingKey {
        case id, object, status, model, output
        case outputTextField = "output_text"
    }

    /// Concatenated text from `output_text` or `message` output items.
    public var outputText: String {
        if let direct = outputTextField, !direct.isEmpty {
            return direct
        }
        let items = output ?? []
        return items
            .filter { $0.type == "message" }
            .flatMap { $0.content ?? [] }
            .compactMap(\.text)
            .joined()
    }
}

// MARK: - Image v1 (/v1/images/generations)

public struct ImageGenerationRequest: Codable, Sendable, Equatable {
    public var model: String
    public var prompt: String
    public var n: Int?
    public var size: String?
    public var responseFormat: String?

    enum CodingKeys: String, CodingKey {
        case model, prompt, n, size
        case responseFormat = "response_format"
    }

    public init(
        model: String = NodecodeModelID.imageV1,
        prompt: String,
        n: Int? = nil,
        size: String? = nil,
        responseFormat: String? = nil
    ) {
        self.model = model
        self.prompt = prompt
        self.n = n
        self.size = size
        self.responseFormat = responseFormat
    }
}

public struct GeneratedImage: Codable, Sendable, Equatable {
    public let url: String?
    public let b64JSON: String?
    public let revisedPrompt: String?

    enum CodingKeys: String, CodingKey {
        case url
        case b64JSON = "b64_json"
        case revisedPrompt = "revised_prompt"
    }

    /// Decodes `b64_json` payload into raw image bytes.
    public func decodedData() -> Data? {
        guard let b64JSON else { return nil }
        return Data(base64Encoded: b64JSON, options: .ignoreUnknownCharacters)
    }
}

public struct ImageGenerationResponse: Codable, Sendable, Equatable {
    public let created: Int?
    public let data: [GeneratedImage]
}

// MARK: - Usage, Agent Balance, and Crypto Coins

public struct CurrencyBalance: Codable, Sendable, Equatable {
    public let currency: String?
    public let micros: Int64?
    public let amount: String?
}

public struct AgentBalanceResponse: Codable, Sendable, Equatable {
    public let orgId: String?
    public let status: String?
    public let currency: String?
    public let balanceMicros: Int64?
    public let balance: String?
    public let balanceUSD: String?
    public let balanceEUR: String?
    public let balances: [CurrencyBalance]?
    public let activeKeys: Int?
    public let refillURL: String?
    public let stripeTopupURL: String?
    public let x402TopupURL: String?

    enum CodingKeys: String, CodingKey {
        case status, currency, balance, balances
        case orgId = "org_id"
        case balanceMicros = "balance_micros"
        case balanceUSD = "balance_usd"
        case balanceEUR = "balance_eur"
        case activeKeys = "active_keys"
        case refillURL = "refill_url"
        case stripeTopupURL = "stripe_topup_url"
        case x402TopupURL = "x402_topup_url"
    }
}

public struct AgentCoin: Codable, Sendable, Equatable {
    public let coin: String
    public let ticker: String
    public let label: String
    public let network: String
    public let standard: String?
    public let token: String?
    public let decimals: Int?
    public let confirmations: Int?
    public let description: String?
}

public struct AgentCoinsResponse: Codable, Sendable, Equatable {
    public let coins: [AgentCoin]
    public let minUSD: Double?
    public let maxOrderUSD: Double?
    public let currencies: [String]?
    public let quoteMinutes: Int?
    public let endpoints: [String: String]?

    enum CodingKeys: String, CodingKey {
        case coins, currencies, endpoints
        case minUSD = "min_usd"
        case maxOrderUSD = "max_order_usd"
        case quoteMinutes = "quote_minutes"
    }
}
