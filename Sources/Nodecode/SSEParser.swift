import Foundation

/// A single decoded Server-Sent Events frame.
public struct SSEEvent: Sendable, Equatable {
    public let event: String?
    public let data: String
    public let id: String?
    public let retry: Int?

    public init(event: String? = nil, data: String, id: String? = nil, retry: Int? = nil) {
        self.event = event
        self.data = data
        self.id = id
        self.retry = retry
    }
}

/// Incremental, byte-buffered Server-Sent Events parser safe across arbitrary UTF-8 chunk boundaries.
public struct SSEParser: Sendable {
    private var byteBuffer = Data()
    private var skipLeadingLF = false
    private var currentEvent: String?
    private var currentDataLines: [String] = []
    private var currentID: String?
    private var currentRetry: Int?

    public init() {}

    /// Feeds raw bytes from the network and returns any completed SSE events.
    public mutating func feed(_ chunk: Data) -> [SSEEvent] {
        guard !chunk.isEmpty else { return [] }
        var emitted: [SSEEvent] = []
        byteBuffer.append(chunk)

        var lineStart = byteBuffer.startIndex
        var cursor = lineStart

        while cursor < byteBuffer.endIndex {
            let byte = byteBuffer[cursor]
            if skipLeadingLF {
                skipLeadingLF = false
                if byte == 0x0A { // '\n' immediately after '\r'
                    cursor = byteBuffer.index(after: cursor)
                    lineStart = cursor
                    continue
                }
            }

            if byte == 0x0A || byte == 0x0D { // '\n' or '\r'
                let lineData = byteBuffer[lineStart..<cursor]
                let line = String(decoding: lineData, as: UTF8.self)
                if let event = processLine(line) {
                    emitted.append(event)
                }
                if byte == 0x0D {
                    let next = byteBuffer.index(after: cursor)
                    if next < byteBuffer.endIndex && byteBuffer[next] == 0x0A {
                        cursor = byteBuffer.index(after: next)
                    } else if next == byteBuffer.endIndex {
                        skipLeadingLF = true
                        cursor = next
                    } else {
                        cursor = next
                    }
                } else {
                    cursor = byteBuffer.index(after: cursor)
                }
                lineStart = cursor
            } else {
                cursor = byteBuffer.index(after: cursor)
            }
        }

        if lineStart > byteBuffer.startIndex {
            byteBuffer = Data(byteBuffer[lineStart...])
        }

        return emitted
    }

    /// Flushes any trailing buffered line or pending event at EOF.
    public mutating func finish() -> [SSEEvent] {
        var emitted: [SSEEvent] = []
        if !byteBuffer.isEmpty {
            let line = String(decoding: byteBuffer, as: UTF8.self)
            byteBuffer.removeAll(keepingCapacity: false)
            if let event = processLine(line) {
                emitted.append(event)
            }
        }
        if let trailing = flushCurrentEvent() {
            emitted.append(trailing)
        }
        return emitted
    }

    private mutating func processLine(_ line: String) -> SSEEvent? {
        if line.isEmpty {
            return flushCurrentEvent()
        }
        if line.hasPrefix(":") {
            return nil
        }

        let field: String
        var value: String
        if let colonIndex = line.firstIndex(of: ":") {
            field = String(line[..<colonIndex])
            let afterColon = line.index(after: colonIndex)
            value = String(line[afterColon...])
            if value.hasPrefix(" ") {
                value.removeFirst()
            }
        } else {
            field = line
            value = ""
        }

        switch field {
        case "data":
            currentDataLines.append(value)
        case "event":
            currentEvent = value
        case "id":
            if !value.contains("\0") {
                currentID = value
            }
        case "retry":
            if let ms = Int(value) {
                currentRetry = ms
            }
        default:
            break
        }
        return nil
    }

    private mutating func flushCurrentEvent() -> SSEEvent? {
        guard !currentDataLines.isEmpty else {
            currentEvent = nil
            currentRetry = nil
            return nil
        }
        let event = SSEEvent(
            event: currentEvent,
            data: currentDataLines.joined(separator: "\n"),
            id: currentID,
            retry: currentRetry
        )
        currentEvent = nil
        currentDataLines.removeAll(keepingCapacity: true)
        currentRetry = nil
        return event
    }
}
