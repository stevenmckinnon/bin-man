import Foundation

/// Turns the CLI's `--output-format stream-json --include-partial-messages` output into
/// `ChatEvent`s. Pure and incremental: feed it lines as they arrive, then `finish` with how the
/// process ended. Unknown event types and fields are ignored, so a newer CLI that adds events
/// doesn't break anything.
///
/// The NDJSON shapes relied on (Claude Code 2.1.332; see the fixtures in Tests/…/Fixtures):
/// ```
/// {"type":"system","subtype":"init","session_id":"…","model":"…","tools":[…],"mcp_servers":[{"name":"binman","status":"connected"}]}
/// {"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}},"parent_tool_use_id":null}
/// {"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Right"}}}
/// {"type":"stream_event","event":{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_…","name":"mcp__binman__list_folder","input":{}}}}
/// {"type":"stream_event","event":{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"path\": \"~/Dow"}}}
/// {"type":"stream_event","event":{"type":"content_block_stop","index":2}}
/// {"type":"assistant","message":{"id":"msg_…","content":[{"type":"tool_use","id":"toolu_…","name":"…","input":{…}}]}}   // whole blocks, after their deltas
/// {"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_…","content":[{"type":"text","text":"{…}"}],"is_error":false}]}}
/// {"type":"result","subtype":"success","is_error":false,"result":"…","session_id":"…","total_cost_usd":0.01,"num_turns":2,"duration_ms":…,"usage":{…}}
/// ```
/// Failures: a signed-out CLI sends a synthetic assistant message with `"error":"authentication_failed"`
/// and text "Not logged in · Please run /login", then a result with `"is_error":true`. Rate limits show
/// up as an assistant `error` of `rate_limit`, a `rate_limit_event` with status `rejected`, or a result
/// with `api_error_status` 429. Guards end with result subtypes `error_max_turns` / `error_max_budget_usd`.
/// Events with a non-null `parent_tool_use_id` belong to sub-agents; we have none, and skip them.
public struct ClaudeStreamParser: Sendable {
    public enum Output: Sendable, Equatable {
        case event(ChatEvent)
        case failure(ChatFailure)
    }

    private struct Block {
        var isTool: Bool
        var toolID: String = ""
        var toolName: String = ""
        var partialJSON: String = ""
    }

    public private(set) var sessionID: String?
    /// The conversation exists on disk and can be resumed (the CLI got as far as the model).
    public private(set) var sawConversation = false
    /// A `result` arrived: the turn ended one way or another.
    public private(set) var sawResult = false
    public private(set) var finishedCleanly = false

    private var blocks: [Int: Block] = [:]
    private var startedTools: Set<String> = []
    private var finishedTools: Set<String> = []
    private var toolNames: [String: String] = [:]
    private var streamedMessages: Set<String> = []
    private var currentMessageID: String?
    private var apiError: String?
    private var rateLimitResetsAt: Date?
    private var rateLimitRejected = false
    private var lineBuffer = LineBuffer()

    public init() {}

    /// Feeds raw bytes as they come off the pipe; lines may be split anywhere.
    public mutating func consume(_ chunk: Data) -> [Output] {
        lineBuffer.append(chunk).flatMap { consume(line: $0) }
    }

    /// Whatever is left in the buffer when the pipe closes.
    public mutating func flush() -> [Output] {
        lineBuffer.flush().map { consume(line: $0) } ?? []
    }

    /// One complete NDJSON line. Lines that aren't JSON objects are ignored.
    public mutating func consume(line: Data) -> [Output] {
        guard let first = line.first(where: { $0 != 0x20 && $0 != 0x09 }), first == UInt8(ascii: "{"),
              let event = try? JSONValue.parse(line) else { return [] }
        if let parent = event["parent_tool_use_id"], !parent.isNull { return [] }
        switch event["type"]?.string {
        case "system": return system(event)
        case "stream_event": return streamEvent(event["event"] ?? .null)
        case "assistant": return assistant(event)
        case "user": return user(event)
        case "result": return result(event)
        case "rate_limit_event":
            let info = event["rate_limit_info"]
            if info?["status"]?.string == "rejected" {
                rateLimitRejected = true
                rateLimitResetsAt = info?["resetsAt"]?.double.map { Date(timeIntervalSince1970: $0) }
            }
            return []
        default:
            return []
        }
    }

    // MARK: Event types

    private mutating func system(_ event: JSONValue) -> [Output] {
        guard event["subtype"]?.string == "init", let id = event["session_id"]?.string, sessionID == nil else { return [] }
        sessionID = id
        return [.event(.started(sessionID: id))]
    }

    private mutating func streamEvent(_ e: JSONValue) -> [Output] {
        switch e["type"]?.string {
        case "message_start":
            currentMessageID = e["message"]?["id"]?.string
            sawConversation = true
            blocks = [:]
            return []
        case "content_block_start":
            guard let index = e["index"]?.int.map(Int.init), let block = e["content_block"] else { return [] }
            if block["type"]?.string == "tool_use" {
                var b = Block(isTool: true)
                b.toolID = block["id"]?.string ?? ""
                b.toolName = block["name"]?.string ?? ""
                toolNames[b.toolID] = MCPTools.bareName(b.toolName)
                // Usually `{}` here with the real input in deltas; keep it in case there are none.
                if let input = block["input"], input.object?.isEmpty == false { b.partialJSON = input.compactString }
                blocks[index] = b
            } else {
                blocks[index] = Block(isTool: false)
                // Some versions put the first words in the start block itself.
                if block["type"]?.string == "text", let text = block["text"]?.string, !text.isEmpty {
                    markStreamed()
                    return [.event(.textDelta(text))]
                }
            }
            return []
        case "content_block_delta":
            guard let index = e["index"]?.int.map(Int.init), let delta = e["delta"] else { return [] }
            switch delta["type"]?.string {
            case "text_delta":
                guard let text = delta["text"]?.string, !text.isEmpty else { return [] }
                markStreamed()
                return [.event(.textDelta(text))]
            case "input_json_delta":
                if let partial = delta["partial_json"]?.string { blocks[index, default: Block(isTool: true)].partialJSON += partial }
                return []
            default:
                return [] // thinking, signatures, citations: not shown
            }
        case "content_block_stop":
            guard let index = e["index"]?.int.map(Int.init), let block = blocks[index], block.isTool, !block.toolID.isEmpty else { return [] }
            let text = block.partialJSON.trimmingCharacters(in: .whitespacesAndNewlines)
            let input = text.isEmpty ? JSONValue.object([:]) : ((try? JSONValue.parse(text)) ?? .object(["_unparsed": .string(text)]))
            return startTool(id: block.toolID, name: block.toolName, input: input)
        default:
            return []
        }
    }

    private mutating func markStreamed() {
        if let id = currentMessageID { streamedMessages.insert(id) }
        sawConversation = true
    }

    private mutating func startTool(id: String, name: String, input: JSONValue) -> [Output] {
        guard startedTools.insert(id).inserted else { return [] }
        toolNames[id] = MCPTools.bareName(name)
        return [.event(.toolStarted(id: id, name: MCPTools.bareName(name), input: input))]
    }

    /// Whole assistant messages. Normally everything in them already arrived as deltas; they're a
    /// fallback for tool calls and text that didn't (and the carrier of API errors).
    private mutating func assistant(_ event: JSONValue) -> [Output] {
        guard let message = event["message"] else { return [] }
        if let error = event["error"]?.string {
            apiError = error
            return []
        }
        sawConversation = true
        let messageID = message["id"]?.string
        var out: [Output] = []
        for block in message["content"]?.array ?? [] {
            switch block["type"]?.string {
            case "tool_use":
                if let id = block["id"]?.string {
                    out += startTool(id: id, name: block["name"]?.string ?? "", input: block["input"] ?? .object([:]))
                }
            case "text":
                if let id = messageID, !streamedMessages.contains(id), let text = block["text"]?.string, !text.isEmpty {
                    out.append(.event(.textDelta(text)))
                }
            default:
                break
            }
        }
        if let id = messageID, !out.isEmpty { streamedMessages.insert(id) }
        return out
    }

    /// Tool results come back to the model as a user message.
    private mutating func user(_ event: JSONValue) -> [Output] {
        var out: [Output] = []
        for block in event["message"]?["content"]?.array ?? [] where block["type"]?.string == "tool_result" {
            guard let id = block["tool_use_id"]?.string, finishedTools.insert(id).inserted else { continue }
            let isError = block["is_error"]?.bool ?? false
            let text = Self.text(of: block["content"])
            let name = toolNames[id] ?? "tool"
            let json = try? JSONValue.parse(text)
            out.append(.event(.toolFinished(id: id, summary: Self.summary(tool: name, result: json, text: text, isError: isError),
                                            isError: isError, result: json ?? (text.isEmpty ? nil : .string(text)))))
            if name == "propose_cleanup", !isError, let json, let proposal = Self.proposal(id: id, result: json) {
                out.append(.event(.proposal(proposal)))
            }
            if name == "offer_choices", !isError, let json, let offer = Self.choices(id: id, result: json) {
                out.append(.event(.choices(offer)))
            }
        }
        return out
    }

    private mutating func result(_ event: JSONValue) -> [Output] {
        sawResult = true
        if let id = event["session_id"]?.string, sessionID == nil { sessionID = id }
        let isError = event["is_error"]?.bool ?? false
        let subtype = event["subtype"]?.string ?? ""
        if !isError, subtype == "success" {
            finishedCleanly = true
            let usage = event["usage"]
            func n(_ key: String) -> Int { Int(usage?[key]?.int ?? 0) }
            return [.event(.finished(ChatUsage(
                sessionID: event["session_id"]?.string ?? sessionID ?? "",
                inputTokens: n("input_tokens"), outputTokens: n("output_tokens"),
                cacheReadTokens: n("cache_read_input_tokens"), cacheWriteTokens: n("cache_creation_input_tokens"),
                costUSD: event["total_cost_usd"]?.double ?? 0,
                durationMs: Int(event["duration_ms"]?.int ?? 0), turns: Int(event["num_turns"]?.int ?? 0))))]
        }
        let message = event["result"]?.string
            ?? event["errors"]?.array?.compactMap(\.string).joined(separator: "; ")
            ?? subtype
        return [.failure(classify(message: message, subtype: subtype, status: event["api_error_status"]?.int))]
    }

    // MARK: Failures

    private func classify(message: String, subtype: String, status: Int64?) -> ChatFailure {
        let lower = message.lowercased()
        if apiError == "authentication_failed" || apiError == "oauth_org_not_allowed"
            || lower.contains("not logged in") || lower.contains("/login") || lower.contains("invalid api key")
            || lower.contains("oauth token") || status == 401 {
            return .notSignedIn
        }
        if apiError == "rate_limit" || rateLimitRejected || status == 429
            || lower.contains("rate limit") || lower.contains("usage limit") || lower.contains("limit reached") {
            return .rateLimited(resetsAt: rateLimitResetsAt)
        }
        switch subtype {
        case "error_max_turns":
            return .capped("Head office went round in circles and hit the turn limit. Try a narrower question.")
        case "error_max_budget_usd":
            return .capped("That turn hit the spending guard. Try a narrower question.")
        default:
            return .cliError(message.isEmpty ? "Head office stopped without saying why." : message)
        }
    }

    /// How the turn ended, once the process has exited. Nil when it ended well (or a failure was
    /// already reported from the stream).
    public func finish(exitStatus: Int32, stderr: String, cancelled: Bool) -> ChatFailure? {
        if cancelled { return .cancelled }
        if sawResult { return nil }
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = err.lowercased()
        if lower.contains("unknown option") || lower.contains("unknown argument") {
            return .cliTooOld(err.split(separator: "\n").first.map(String.init) ?? err)
        }
        if lower.contains("not logged in") || lower.contains("/login") { return .notSignedIn }
        if lower.contains("rate limit") || lower.contains("usage limit") { return .rateLimited(resetsAt: rateLimitResetsAt) }
        if let apiError { return .cliError("Head office said: \(apiError)") }
        if Self.isNotPermitted(err) { return .cliError(Self.notPermitted(err)) }
        let tail = err.split(separator: "\n").suffix(3).joined(separator: "\n")
        return .cliError(tail.isEmpty ? "The claude command stopped unexpectedly (exit \(exitStatus))." : tail)
    }

    /// macOS's own refusal, in the words the CLI (Node) prints it: "operation not permitted", or
    /// its code as "EPERM:". Not any line that happens to hold the letters.
    static func isNotPermitted(_ line: some StringProtocol) -> Bool {
        line.lowercased().contains("operation not permitted") || line.contains("EPERM:")
    }

    /// `claude` runs without the access the user has given Bin Man, so a Claude Code folder kept in
    /// a protected place (`~/.claude` linked into Documents or iCloud Drive, say) is now `claude`'s
    /// own business with macOS. Said plainly, with the CLI's own words after. It doesn't tell anyone
    /// to give `claude` access: that would be Claude Code's, for any program that starts it.
    static func notPermitted(_ stderr: String) -> String {
        let line = stderr.split(separator: "\n").first { isNotPermitted($0) }
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(300)) } ?? ""
        let plain = "macOS wouldn't let Claude Code into a folder it needs: it no longer borrows Bin Man's access. "
            + "If its folder (~/.claude, or wherever CLAUDE_CONFIG_DIR points) is in Documents, Desktop, Downloads "
            + "or iCloud Drive, keep it somewhere outside those instead."
        return line.isEmpty ? plain : plain + " It said: \(line)"
    }

    // MARK: Tool results

    /// A tool result's text: a plain string, or the text parts of a content array.
    static func text(of content: JSONValue?) -> String {
        switch content {
        case .string(let s): return s
        case .array(let parts): return parts.compactMap { $0["text"]?.string }.joined(separator: "\n")
        default: return ""
        }
    }

    /// The activity line: our tools say it themselves (`headline`); anything else gets a plain one.
    static func summary(tool: String, result: JSONValue?, text: String, isError: Bool) -> String {
        if let headline = result?["headline"]?.string, !headline.isEmpty { return headline }
        let words = tool.replacingOccurrences(of: "_", with: " ")
        if isError {
            let reason = text.split(separator: "\n").first.map { String($0.prefix(120)) } ?? ""
            return reason.isEmpty ? "Tried \(words); it didn't work" : "Tried \(words): \(reason)"
        }
        return "Used \(words)"
    }

    /// An `offer_choices` result as buttons. Read from the tool's result and checked again by the
    /// same rules the tool used, so nothing that wouldn't pass the tool can become a button.
    static func choices(id: String, result: JSONValue) -> ChoiceOffer? {
        guard result["showing"]?.bool == true else { return nil }
        return try? ChoiceOffer.checked(id: id, question: result["question"]?.string, choices: result["choices"]?.array).get()
    }

    /// A `propose_cleanup` result as a `Proposal`. Paths come from `resolved_path`, sizes from the
    /// tool's own measuring.
    static func proposal(id: String, result: JSONValue) -> Proposal? {
        guard let items = result["items"]?.array else { return nil }
        return Proposal(
            id: id,
            title: result["title"]?.string ?? "A tidy-up",
            summary: result["summary"]?.string ?? "",
            confidence: Proposal.Confidence(rawValue: result["confidence"]?.string ?? "") ?? .low,
            items: items.compactMap { item in
                guard let path = item["resolved_path"]?.string ?? item["path"]?.string else { return nil }
                let accepted = item["status"]?.string == "accepted"
                return Proposal.Item(path: path, reason: item["reason"]?.string ?? "",
                                     bytes: accepted ? item["bytes"]?.int : nil,
                                     status: accepted ? .accepted : .rejected(item["why_rejected"]?.string ?? "Turned down."))
            })
    }
}
