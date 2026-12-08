# nodecode-swift

Zero-dependency Swift SDK for the [Nodecode](https://nodecode.ai/) inference API and Streamable HTTP MCP endpoint. Supports [Cyber v1](https://nodecode.ai/cyber) (`nodecode-cyber-v1`), Decide v1 (`nodecode-decide-v1`), and Image v1 (`nodecode-image-v1`).

Operated by Foresight Labs (based in the EU, Netherlands, GDPR) with memory-only [Zero Data Retention](https://nodecode.ai/zero-data-retention). Full API documentation lives at [nodecode.ai/docs/cyber](https://nodecode.ai/docs/cyber).

## Features

- **Zero external dependencies:** Built exclusively on `Foundation` (`FoundationNetworking` on Linux) for macOS 13+, iOS 16+, tvOS 16+, watchOS 9+, visionOS 1+, and Linux.
- **Swift 6 concurrency ready:** Strict `Sendable` models, `async/await` APIs, and `AsyncThrowingStream` streaming across Apple platforms and Linux.
- **Three inference wires:**
  - OpenAI Chat Completions (`/v1/chat/completions`), including first-class `reasoning` trace fields, tool calling, cached token accounting, and incremental UTF-8 SSE streaming.
  - Anthropic Messages (`/v1/messages`) with `x-api-key`, `anthropic-version: 2023-06-01`, and `thinking` + `text` content blocks.
  - OpenAI Responses (`/v1/responses`).
- **Models, routing, images, and billing:** `listModels()`, `getModel(id:)`, `decide(_:)`, `generateImage(_:)`, `usage()`, `agentBalance()`, and `listCryptoCoins()`.
- **Streamable HTTP MCP client:** Stateful `NodecodeMCPClient` actor for `https://nodecode.ai/mcp` with `Mcp-Session-Id` tracking and both `application/json` and `text/event-stream` response decoding.
- **Security defaults:** Refuses plain HTTP on non-loopback hosts, refuses HTTP `3xx` redirects to protect API keys, caps response sizes, redacts `sk-nc-...` / `Bearer` secrets in errors, and never logs prompts or keys.

## Installation

Add `nodecode-swift` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/nodecode-ai/nodecode-swift.git", from: "1.0.0")
]
```

Then add `Nodecode` to your target dependencies:

```swift
.target(
    name: "YourApp",
    dependencies: [
        .product(name: "Nodecode", package: "nodecode-swift")
    ]
)
```

## Quickstart

Create an API key (`sk-nc-...`) at [nodecode.ai/account/keys](https://nodecode.ai/account/keys) and see [pricing](https://nodecode.ai/docs/pricing) for current per-token rates.

### Chat completions (Cyber v1)

```swift
import Nodecode

let client = try NodecodeClient.fromEnvironment() // reads NODECODE_API_KEY
let response = try await client.chat(
    "22/tcp and 8080/tcp are open. What next, in order?",
    model: NodecodeModelID.cyberV1,
    maxTokens: 600
)

if let reasoning = response.firstReasoning {
    print("Reasoning:\n\(reasoning)")
}
print("Answer:\n\(response.firstContent ?? "")")
```

### Streaming SSE responses

```swift
import Nodecode

let client = try NodecodeClient(apiKey: ProcessInfo.processInfo.environment["NODECODE_API_KEY"])
let request = ChatCompletionRequest(
    model: NodecodeModelID.cyberV1,
    messages: [.user("List three hardening checks for an exposed SSH daemon.")],
    maxTokens: 600
)

for try await chunk in try await client.streamChatCompletions(request) {
    if let text = chunk.deltaContent {
        print(text, terminator: "")
    }
}
```

### Anthropic Messages wire

```swift
import Nodecode

let client = try NodecodeClient.fromEnvironment()
let reply = try await client.anthropicMessages(
    AnthropicMessageRequest(
        model: NodecodeModelID.cyberV1,
        messages: [AnthropicMessage(role: "user", text: "Summarize CVE triage order.")],
        maxTokens: 600
    )
)
print(reply.text)
```

### Streamable HTTP MCP client

```swift
import Nodecode

let mcp = try NodecodeMCPClient()
let info = try await mcp.initialize()
try await mcp.notifyInitialized()
let tools = try await mcp.listTools()
print(info.serverInfo?.name ?? "nodecode", tools.map(\.name))
```

## Testing

```bash
swift test
```

To include live read-only checks against `https://api.nodecode.ai/v1/models` and `https://nodecode.ai/mcp`:

```bash
NODECODE_RUN_LIVE_TESTS=1 swift test
```

## License

MIT License - see [LICENSE](LICENSE). Copyright (c) 2026 Foresight Labs.
