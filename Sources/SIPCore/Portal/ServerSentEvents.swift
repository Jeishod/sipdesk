import Foundation

/// One dispatched server-sent event: its `event:` name (default `message`) and its `data:` lines joined with `\n`.
public struct ServerSentEvent: Equatable, Sendable {
    public var name: String
    public var data: String

    public init(name: String, data: String) {
        self.name = name
        self.data = data
    }
}

/// Incremental `text/event-stream` parser (WHATWG HTML, "Parsing an event stream").
///
/// It is fed raw bytes because `URLSession.AsyncBytes.lines` drops the empty lines that dispatch an event.
/// Lines end with LF, CR or CRLF; `:` lines are comments (keep-alives); `id:` and `retry:` are ignored because the
/// SIPCraft stream sends snapshots without resume. A line or an event larger than `maximumEventBytes` is a protocol
/// error, so a misbehaving server cannot make the app buffer without bound.
public struct ServerSentEventParser: Sendable {
    public struct TooLarge: Error, Equatable {}

    public let maximumEventBytes: Int
    private var line: [UInt8] = []
    private var lastWasCR = false
    private var eventName = ""
    private var dataLines: [String] = []
    private var dataBytes = 0
    private var started = false

    public init(maximumEventBytes: Int = 1 << 20) {
        self.maximumEventBytes = maximumEventBytes
    }

    /// Feeds bytes and returns the events they complete, in order.
    public mutating func feed<Bytes: Sequence>(_ bytes: Bytes) throws -> [ServerSentEvent] where Bytes.Element == UInt8 {
        var events: [ServerSentEvent] = []
        for byte in bytes {
            if let event = try feed(byte) { events.append(event) }
        }
        return events
    }

    /// Feeds one byte; returns an event when this byte ended the blank line that dispatches it.
    public mutating func feed(_ byte: UInt8) throws -> ServerSentEvent? {
        switch byte {
        case 0x0A where lastWasCR:
            lastWasCR = false
            return nil
        case 0x0A, 0x0D:
            lastWasCR = byte == 0x0D
            return try endLine()
        default:
            lastWasCR = false
            line.append(byte)
            if line.count > maximumEventBytes { throw TooLarge() }
            return nil
        }
    }

    private mutating func endLine() throws -> ServerSentEvent? {
        defer { line.removeAll(keepingCapacity: true) }
        var bytes = line[...]
        if !started {
            started = true
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        }
        if bytes.isEmpty { return dispatch() }
        if bytes.first == UInt8(ascii: ":") { return nil }
        let text = String(decoding: bytes, as: UTF8.self)
        let field: Substring
        var value: Substring
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            value = text[text.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = text[...]
            value = ""
        }
        switch field {
        case "event":
            eventName = String(value)
        case "data":
            dataBytes += value.utf8.count + 1
            if dataBytes > maximumEventBytes { throw TooLarge() }
            dataLines.append(String(value))
        default:
            break
        }
        return nil
    }

    private mutating func dispatch() -> ServerSentEvent? {
        defer {
            eventName = ""
            dataLines.removeAll()
            dataBytes = 0
        }
        guard !dataLines.isEmpty else { return nil }
        return ServerSentEvent(name: eventName.isEmpty ? "message" : eventName, data: dataLines.joined(separator: "\n"))
    }
}
