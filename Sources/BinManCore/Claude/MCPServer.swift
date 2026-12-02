import Foundation
import os

/// A minimal Model Context Protocol server over stdio, serving `MCPTools`. The Claude CLI starts it
/// as `BinMan --mcp` and talks newline-delimited JSON-RPC 2.0 to it. The same handling also answers
/// a connection to `MCPEndpoint`, with limits (`converse(reader:output:limits:)`).
///
/// Handles `initialize`, `notifications/initialized`, `ping`, `tools/list` and `tools/call`;
/// everything else gets "method not found" (requests) or is ignored (notifications). Nothing but
/// protocol messages ever goes to stdout: `serveStandardIO` moves the real stdout to a private
/// descriptor and points fd 1 at stderr, so a stray `print` anywhere can't corrupt the stream.
/// Logging goes to stderr and the unified log.
public final class MCPServer: Sendable {
    public static let protocolVersion = "2025-06-18"
    /// Versions we're happy to speak; the client's choice wins when it's one of these.
    static let supportedVersions: Set<String> = ["2024-11-05", "2025-03-26", "2025-06-18"]

    enum ErrorCode {
        static let parse: Int64 = -32700
        static let invalidRequest: Int64 = -32600
        static let methodNotFound: Int64 = -32601
        static let invalidParams: Int64 = -32602
        static let internalError: Int64 = -32603
        /// One of a connection's limits was reached (JSON-RPC leaves -32000 to -32099 to servers).
        static let limitReached: Int64 = -32000
    }

    let tools: MCPTools
    let version: String
    private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "mcp")

    public init(tools: MCPTools, version: String = "0.1.0") {
        self.tools = tools
        self.version = version
    }

    // MARK: Messages

    /// Handles one line of input. Returns the line to send back, or nil when there's nothing to say
    /// (a notification, a blank line).
    public func handle(line: Data) -> Data? {
        handle(line: line, screen: nil)
    }

    /// The same, with `screen` asked about each message first: when it has an answer (a limit was
    /// reached), that's sent instead of the real one.
    func handle(line: Data, screen: ((JSONValue) -> JSONValue?)?) -> Data? {
        let trimmed = line.drop { $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }
        guard !trimmed.isEmpty else { return nil }
        let message: JSONValue
        do {
            message = try JSONValue.parse(Data(trimmed))
        } catch {
            return Self.error(id: .null, code: ErrorCode.parse, message: "Parse error").encoded()
        }
        func answer(_ message: JSONValue) -> JSONValue? {
            if let screen, let instead = screen(message) { return instead }
            return respond(to: message)
        }
        if case .array(let batch) = message {
            // Batches were dropped from MCP in 2025-06-18 but older clients may send them.
            guard !batch.isEmpty else { return Self.error(id: .null, code: ErrorCode.invalidRequest, message: "Empty batch").encoded() }
            let replies = batch.compactMap(answer)
            return replies.isEmpty ? nil : JSONValue.array(replies).encoded()
        }
        return answer(message)?.encoded()
    }

    /// The response to one message, or nil for notifications and stray responses.
    func respond(to message: JSONValue) -> JSONValue? {
        guard case .object(let fields) = message else {
            return Self.error(id: .null, code: ErrorCode.invalidRequest, message: "Invalid Request")
        }
        let id = fields["id"]
        guard fields["jsonrpc"]?.string == "2.0", let method = fields["method"]?.string else {
            // A response to something we never sent (we send no requests): ignore it.
            if fields["result"] != nil || fields["error"] != nil { return nil }
            return Self.error(id: id ?? .null, code: ErrorCode.invalidRequest, message: "Invalid Request")
        }
        // Request ids must be strings or numbers.
        if let id {
            switch id {
            case .string, .int, .double: break
            default: return Self.error(id: .null, code: ErrorCode.invalidRequest, message: "Invalid Request: bad id")
            }
        }
        let params = fields["params"] ?? .object([:])
        guard let id else {
            // Notifications never get a reply, even when we don't know them.
            log.debug("Notification \(method, privacy: .public)")
            return nil
        }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? Self.protocolVersion
            return Self.result(id: id, [
                "protocolVersion": .string(Self.supportedVersions.contains(asked) ? asked : Self.protocolVersion),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": .string(MCPTools.serverName), "title": "Bin Man", "version": .string(version)],
                "instructions": "Read-only tools for looking around this Mac's home folder (names, sizes, dates and kinds only) and for proposing a cleanup the user approves. Nothing here deletes or changes anything.",
            ])
        case "ping":
            return Self.result(id: id, [:])
        case "tools/list":
            return Self.result(id: id, ["tools": .array(MCPTools.definitions.map { d in
                ["name": .string(d.name), "description": .string(d.description), "inputSchema": d.inputSchema]
            })])
        case "tools/call":
            guard let name = params["name"]?.string else {
                return Self.error(id: id, code: ErrorCode.invalidParams, message: "Missing tool name")
            }
            let arguments = params["arguments"] ?? .object([:])
            guard arguments.object != nil else {
                return Self.error(id: id, code: ErrorCode.invalidParams, message: "Arguments must be an object")
            }
            let started = Date()
            guard let outcome = tools.call(name, arguments: arguments) else {
                return Self.error(id: id, code: ErrorCode.invalidParams, message: "Unknown tool: \(name)")
            }
            log.info("tools/call \(name, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s error=\(outcome.isError)")
            return Self.result(id: id, [
                "content": [["type": "text", "text": .string(outcome.result.compactString)]],
                "isError": .bool(outcome.isError),
            ])
        default:
            return Self.error(id: id, code: ErrorCode.methodNotFound, message: "Method not found: \(method)")
        }
    }

    static func result(id: JSONValue, _ result: [String: JSONValue]) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "result": .object(result)]
    }

    static func error(id: JSONValue, code: Int64, message: String) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .int(code), "message": .string(message)]]
    }

    // MARK: Serving

    /// Reads newline-delimited messages from `input` until it closes, answering each on `output`.
    /// Requests are handled one at a time, in order. No limits: this is the stdio server, whose
    /// only client is the CLI that started it.
    public func serve(input: Int32, output: Int32) {
        var reader = LineReader(fd: input)
        converse(reader: &reader, output: output, limits: nil)
    }

    /// Why a conversation stopped.
    public enum Ending: Sendable, Equatable {
        /// The other side closed (or the app closed it from this side).
        case inputClosed
        /// A line longer than the limit; nothing of it was handled.
        case lineTooLong
        /// Nothing arrived for the idle timeout.
        case idle
        case readFailed
        /// A reply couldn't be written (only ends a conversation that has limits).
        case writeFailed
        /// The connection's byte allowance ran out; the request that went over got an error.
        case byteLimit
    }

    /// The one loop behind both ways of serving: lines from `reader`, replies to `output`. With
    /// `limits` (an `MCPEndpoint` connection) the line cap, call cap and byte cap apply, and a reply
    /// that can't be written ends it. The idle timeout is the socket's own (`SO_RCVTIMEO`), set by
    /// whoever owns it, and shows here as a read that timed out.
    @discardableResult
    func converse(reader: inout LineReader, output: Int32, limits: MCPEndpoint.Limits?) -> Ending {
        if let limits { reader.maxLineLength = limits.maxLineBytes }
        var calls = 0
        var bytes = 0
        // Over the call cap, a tools/call is answered with an error the model can pass on, and
        // everything else carries on as normal.
        let screen: ((JSONValue) -> JSONValue?)? = limits.map { limits in
            { message in
                guard message["method"]?.string == "tools/call", let id = message["id"], !id.isNull else { return nil }
                calls += 1
                guard calls > limits.maxCalls else { return nil }
                return Self.error(id: id, code: ErrorCode.limitReached, message: Self.callLimitMessage)
            }
        }
        while let line = reader.next() {
            if let limits {
                bytes += line.count + 1
                if bytes > limits.maxBytes {
                    send(Self.byteLimitReply(to: line), to: output)
                    log.notice("MCP connection over its byte limit (\(bytes) bytes in and out)")
                    return .byteLimit
                }
            }
            guard let reply = handle(line: line, screen: screen) else { continue }
            if let limits {
                bytes += reply.count + 1
                if bytes > limits.maxBytes {
                    send(Self.byteLimitReply(to: line), to: output)
                    log.notice("MCP connection over its byte limit (\(bytes) bytes in and out)")
                    return .byteLimit
                }
            }
            if !send(reply, to: output), limits != nil { return .writeFailed }
        }
        switch reader.stop {
        case .tooLong: return .lineTooLong
        case .timedOut: return .idle
        case .failed: return .readFailed
        case .endOfInput, nil: return .inputClosed
        }
    }

    @discardableResult
    private func send(_ reply: Data, to output: Int32) -> Bool {
        var line = reply
        line.append(0x0A)
        return Self.write(line, to: output)
    }

    static let callLimitMessage = "Bin Man won't answer any more tool calls for this message. Tell the user what you found so far; they can ask again in a new message."
    static let byteLimitMessage = "That's as much as Bin Man will send for one message. Tell the user what you found so far; they can ask again in a new message."

    /// The error that replaces a reply over the byte limit: the request's own id when it has one.
    static func byteLimitReply(to line: Data) -> Data {
        let id = (try? JSONValue.parse(line))?["id"] ?? .null
        return error(id: id, code: ErrorCode.limitReached, message: byteLimitMessage).encoded()
    }

    /// Serves on the process's stdin and stdout, for `BinMan --mcp`. Returns when stdin closes or
    /// the parent goes away.
    public func serveStandardIO() {
        // Protocol output gets its own descriptor; fd 1 becomes stderr so nothing else can reach stdout.
        let protocolOut = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        signal(SIGPIPE, SIG_IGN)
        // If the CLI dies without closing our stdin (SIGKILL of the whole tree misses nobody, but a
        // crash might), notice we've been orphaned and leave rather than linger.
        let parent = getppid()
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 2)
                if getppid() != parent { exit(0) }
            }
        }
        FileHandle.standardError.write(Data("binman mcp: serving \(MCPTools.definitions.count) tools\n".utf8))
        serve(input: STDIN_FILENO, output: protocolOut >= 0 ? protocolOut : STDOUT_FILENO)
    }

    static func writeAll(_ data: Data, to fd: Int32) {
        write(data, to: fd)
    }

    /// Writes everything; false if the descriptor refused (closed, or a send timeout).
    @discardableResult
    static func write(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            guard var base = raw.baseAddress else { return true }
            var left = raw.count
            while left > 0 {
                let n = Darwin.write(fd, base, left)
                if n < 0 { if errno == EINTR { continue }; return false }
                left -= n
                base += n
            }
            return true
        }
    }
}

/// Splits what arrives on a file descriptor into lines, however the reads happen to fall.
struct LineReader {
    let fd: Int32
    /// The longest line it will hand back, newline not counted; nil for no limit (stdio). A longer
    /// line stops the reader before any of it is handed back, whether or not its end has arrived.
    var maxLineLength: Int?
    /// Why `next()` returned nil, once it has.
    private(set) var stop: Stop?
    private var buffer = LineBuffer()
    private var pending: [Data] = []

    enum Stop: Equatable {
        case endOfInput
        case tooLong
        /// The descriptor's receive timeout passed with nothing to read.
        case timedOut
        case failed
    }

    init(fd: Int32, maxLineLength: Int? = nil) {
        self.fd = fd
        self.maxLineLength = maxLineLength
    }

    /// The next line without its newline, or nil at end of input. A last line without a newline
    /// still counts, unless reading stopped for a timeout or an over-long line.
    ///
    /// The cap is checked as each line is handed out and before each read, not as bytes arrive, so
    /// it holds even if it was changed after those bytes were read (the endpoint reads its hello
    /// under a different cap). What's held while waiting for a newline stays under the cap plus
    /// one read.
    mutating func next() -> Data? {
        while true {
            if !pending.isEmpty {
                let line = pending.removeFirst()
                if let max = maxLineLength, line.count > max {
                    pending.removeAll()
                    stop = .tooLong
                    return nil
                }
                return line
            }
            if stop != nil { return nil }
            if let max = maxLineLength, buffer.pendingCount > max {
                stop = .tooLong
                return nil
            }
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                stop = .timedOut
            } else if n <= 0 {
                stop = n == 0 ? .endOfInput : .failed
                if let rest = buffer.flush() { pending.append(rest) }
            } else {
                pending.append(contentsOf: buffer.append(Data(chunk[0..<n])))
            }
        }
    }
}

/// Accumulates bytes and hands back complete lines. Shared by the MCP server and the CLI stream
/// parser: a JSON line can be split across any number of reads, including mid-character.
public struct LineBuffer: Sendable {
    private var data = Data()
    public init() {}

    /// Adds bytes; returns every line now complete, without newlines (and without a trailing `\r`).
    public mutating func append(_ chunk: Data) -> [Data] {
        data.append(chunk)
        var lines: [Data] = []
        var start = data.startIndex
        while let newline = data[start...].firstIndex(of: 0x0A) {
            var line = data[start..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            lines.append(Data(line))
            start = data.index(after: newline)
        }
        if start != data.startIndex { data = Data(data[start...]) }
        return lines
    }

    /// Bytes held towards a line whose newline hasn't arrived yet.
    var pendingCount: Int { data.count }

    /// Whatever's left once input has ended, if anything.
    public mutating func flush() -> Data? {
        defer { data = Data() }
        return data.isEmpty ? nil : data
    }
}
