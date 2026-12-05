import Foundation
import Testing
@testable import BinManCore

/// The NDJSON parser, mostly against real streams captured from Claude Code 2.1.332.
@Suite struct ClaudeStreamTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "ndjson", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    /// Feeds the data in chunks of the given sizes (cycled), then flushes.
    static func parse(_ data: Data, chunks: [Int] = [Int.max]) -> (outputs: [ClaudeStreamParser.Output], parser: ClaudeStreamParser) {
        var parser = ClaudeStreamParser()
        var outputs: [ClaudeStreamParser.Output] = []
        var offset = 0, i = 0
        while offset < data.count {
            let size = min(chunks[i % chunks.count], data.count - offset)
            outputs += parser.consume(data.subdata(in: offset..<(offset + size)))
            offset += size
            i += 1
        }
        outputs += parser.flush()
        return (outputs, parser)
    }

    static func events(_ outputs: [ClaudeStreamParser.Output]) -> [ChatEvent] {
        outputs.compactMap { if case .event(let e) = $0 { e } else { nil } }
    }

    static func text(_ outputs: [ClaudeStreamParser.Output]) -> String {
        events(outputs).compactMap { if case .textDelta(let t) = $0 { t } else { nil } }.joined()
    }

    static func lines(_ objects: [JSONValue]) -> Data {
        Data(objects.map { $0.compactString + "\n" }.joined().utf8)
    }

    // MARK: Real streams

    @Test func aTurnWithToolsAndAProposal() throws {
        let (outputs, parser) = Self.parse(try Self.fixture("stream-tools-proposal"))
        let events = Self.events(outputs)
        #expect(!outputs.contains { if case .failure = $0 { true } else { false } })
        #expect(events.first == .started(sessionID: "0f0e06a5-ef61-42ff-b707-96e299c3acf7"))
        #expect(parser.sawConversation && parser.finishedCleanly)

        let started = events.compactMap { e -> (String, JSONValue)? in
            if case .toolStarted(_, let name, let input) = e { (name, input) } else { nil }
        }
        #expect(started.map(\.0) == ["list_folder", "find_dev_leftovers", "propose_cleanup"])
        // Assembled from input_json_delta fragments.
        #expect(started[0].1 == ["path": "~/binman-probe"])
        #expect(started[1].1["stale_days"] == .int(0))
        #expect(started[2].1["items"]?[0]?["path"] == "~/binman-probe/oldapp/node_modules")

        let finished = events.compactMap { e -> (String, Bool)? in
            if case .toolFinished(_, let summary, let isError, _) = e { (summary, isError) } else { nil }
        }
        #expect(finished.map(\.0) == ["Had a look in ~/binman-probe · 2 items",
                                      "Went looking for builder's rubble in ~/binman-probe · 1 pile, 6.3 MB",
                                      "Wrote up a proposal · 1 item, 6.3 MB"])
        #expect(finished.allSatisfy { !$0.1 })

        let proposal = try #require(events.compactMap { if case .proposal(let p) = $0 { p } else { nil } }.first)
        #expect(proposal.title == "Old node_modules in oldapp")
        #expect(proposal.confidence == .high)
        #expect(proposal.items.count == 1)
        #expect(proposal.items[0].path == "/Users/someone/binman-probe/oldapp/node_modules")
        #expect(proposal.items[0].bytes == 6_291_456)   // from the tool's result, not Claude's input
        #expect(proposal.items[0].isAccepted)

        // Order: each tool finishes before the next starts; the proposal follows its own tool row.
        let kinds = events.map { e -> String in
            switch e {
            case .started: "s"; case .textDelta: "t"; case .toolStarted: "(" ; case .toolFinished: ")"
            case .proposal: "p"; case .choices: "c"; case .finished: "f"
            }
        }.joined().replacingOccurrences(of: "t+", with: "t", options: .regularExpression)
        #expect(kinds == "s()()()ptf")

        let text = Self.text(outputs)
        #expect(text.hasPrefix("Right then."))
        #expect(text.contains("`oldapp/node_modules`"))

        guard case .finished(let usage) = try #require(events.last) else { Issue.record("no finish"); return }
        #expect(usage.turns == 4)
        #expect(usage.costUSD > 0)
        #expect(usage.sessionID == "0f0e06a5-ef61-42ff-b707-96e299c3acf7")
    }

    @Test func linesSplitAnywhereGiveTheSameEvents() throws {
        let data = try Self.fixture("stream-tools-proposal")
        let whole = Self.parse(data).outputs
        #expect(Self.parse(data, chunks: [1]).outputs == whole)          // byte by byte, mid-UTF-8 included
        #expect(Self.parse(data, chunks: [7, 1, 333, 2, 4096]).outputs == whole)
    }

    @Test func aFollowUpResumesTheSameSession() throws {
        let (outputs, _) = Self.parse(try Self.fixture("stream-followup"))
        let events = Self.events(outputs)
        #expect(events.first == .started(sessionID: "0f0e06a5-ef61-42ff-b707-96e299c3acf7"))
        #expect(Self.text(outputs) == "An old project's node_modules.")
        guard case .finished = events.last else { Issue.record("no finish"); return }
    }

    @Test func aCancelledRunHasNoResultAndEndsCancelled() throws {
        let (outputs, parser) = Self.parse(try Self.fixture("stream-cancelled"))
        let events = Self.events(outputs)
        #expect(events.contains { if case .toolStarted(_, "largest_items", _) = $0 { true } else { false } })
        #expect(!parser.sawResult)
        #expect(parser.finish(exitStatus: 143, stderr: "", cancelled: true) == .cancelled)
        // Killed without us asking: an error, not a quiet success.
        guard case .cliError = parser.finish(exitStatus: 143, stderr: "", cancelled: false) else {
            Issue.record("expected cliError"); return
        }
    }

    @Test func signedOutIsNotSignedInAndShowsNoText() throws {
        let (outputs, parser) = Self.parse(try Self.fixture("stream-not-signed-in"))
        #expect(outputs.contains(.failure(.notSignedIn)))
        #expect(Self.text(outputs).isEmpty)   // the synthetic "Not logged in" message isn't a reply
        #expect(!parser.sawConversation)      // nothing to resume
        #expect(parser.finish(exitStatus: 1, stderr: "", cancelled: false) == nil)
    }

    // MARK: Synthetic edge cases

    @Test func unknownEventsAndJunkAreIgnored() {
        let data = Data("""
        {"type":"brand_new_event","whatever":[1,2,3]}
        not json at all
        [1,2,3]

        {"type":"stream_event","event":{"type":"mystery_delta","index":0}}
        {"type":"system","subtype":"status","status":"requesting"}
        {"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hmm"}}}

        """.utf8)
        #expect(Self.parse(data).outputs.isEmpty)
    }

    @Test func partialToolInputIsAccumulatedAcrossDeltas() {
        let data = Self.lines([
            ["type": "stream_event", "event": ["type": "message_start", "message": ["id": "m1"]]],
            ["type": "stream_event", "event": ["type": "content_block_start", "index": 0,
                                               "content_block": ["type": "tool_use", "id": "t1", "name": "mcp__binman__measure", "input": [:]]]],
            ["type": "stream_event", "event": ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": "{\"pa"]]],
            ["type": "stream_event", "event": ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": "th\": \"~/Lib"]]],
            ["type": "stream_event", "event": ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": "rary\"}"]]],
            ["type": "stream_event", "event": ["type": "content_block_stop", "index": 0]],
            // The whole message repeats the call; it mustn't start a second row.
            ["type": "assistant", "message": ["id": "m1", "content": [["type": "tool_use", "id": "t1", "name": "mcp__binman__measure", "input": ["path": "~/Library"]]]]],
        ])
        let events = Self.events(Self.parse(data, chunks: [5]).outputs)
        #expect(events == [.toolStarted(id: "t1", name: "measure", input: ["path": "~/Library"])])
    }

    @Test func toolCallsWithoutDeltasStillShowUp() {
        let data = Self.lines([
            ["type": "assistant", "message": ["id": "m2", "content": [
                ["type": "text", "text": "Having a look."],
                ["type": "tool_use", "id": "t9", "name": "mcp__binman__disk_overview", "input": [:]],
            ]]],
        ])
        #expect(Self.events(Self.parse(data).outputs) == [.textDelta("Having a look."),
                                                          .toolStarted(id: "t9", name: "disk_overview", input: [:])])
    }

    @Test func aFailedToolGivesAnErrorRowAndNoProposal() {
        let data = Self.lines([
            ["type": "stream_event", "event": ["type": "content_block_start", "index": 0,
                                               "content_block": ["type": "tool_use", "id": "t2", "name": "mcp__binman__propose_cleanup", "input": [:]]]],
            ["type": "stream_event", "event": ["type": "content_block_stop", "index": 0]],
            ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t2", "is_error": true,
                                                      "content": "MCP error -32602: Unknown tool"]]]],
        ])
        let events = Self.events(Self.parse(data).outputs)
        #expect(events.last == .toolFinished(id: "t2", summary: "Tried propose cleanup: MCP error -32602: Unknown tool", isError: true,
                                             result: .string("MCP error -32602: Unknown tool")))
        #expect(!events.contains { if case .proposal = $0 { true } else { false } })
    }

    /// An offer_choices call and its result, as the CLI streams them.
    static func choicesTurn(input: JSONValue, result: JSONValue, isError: Bool = false) -> Data {
        lines([
            ["type": "assistant", "message": ["id": "m4", "content": [["type": "tool_use", "id": "t4", "name": "mcp__binman__offer_choices", "input": input]]]],
            ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t4", "is_error": .bool(isError),
                                                      "content": [["type": "text", "text": .string(result.compactString)]]]]]],
        ])
    }

    @Test func anOfferBecomesChoices() {
        let result: JSONValue = ["question": "Is ~/Archive/2019 yours?", "choices": ["Mine", "A backup", "Not sure"],
                                 "showing": true, "answered": false, "headline": "Put a question to you · 3 answers to pick from"]
        let events = Self.events(Self.parse(Self.choicesTurn(input: ["question": "Is ~/Archive/2019 yours?", "choices": ["Mine", "A backup", "Not sure"]],
                                                             result: result)).outputs)
        #expect(events.count == 3)
        guard case .toolFinished(_, let summary, false, _) = events[1] else { Issue.record("no finish"); return }
        #expect(summary == "Put a question to you · 3 answers to pick from")
        guard case .choices(let offer) = events[2] else { Issue.record("no choices"); return }
        #expect(offer.id == "t4")
        #expect(offer.question == "Is ~/Archive/2019 yours?")
        #expect(offer.choices == ["Mine", "A backup", "Not sure"])
    }

    @Test func choicesComeFromTheResultNotTheRequest() {
        // What Claude asked for and what the tool answered differ: the buttons are the tool's.
        let events = Self.events(Self.parse(Self.choicesTurn(
            input: ["question": "Shall I delete everything?", "choices": ["Yes", "Yes, all of it"]],
            result: ["question": "Is this yours?", "choices": ["Mine", "Not mine"], "showing": true])).outputs)
        let offers = events.compactMap { if case .choices(let o) = $0 { o } else { nil } }
        #expect(offers.map(\.question) == ["Is this yours?"])
        #expect(offers.first?.choices == ["Mine", "Not mine"])
    }

    @Test func anErrorOrABadResultGivesNoChoices() {
        let refused: JSONValue = ["error": "Offer 2 or 3 choices, not 1.", "headline": "Couldn't put that question"]
        let cases: [Data] = [
            Self.choicesTurn(input: ["question": "Which?", "choices": ["One"]], result: refused, isError: true),
            // An error result that happens to carry choices still isn't buttons.
            Self.choicesTurn(input: [:], result: ["question": "Which?", "choices": ["A", "B"], "showing": true], isError: true),
            // A result that wouldn't pass the tool's own checks isn't built into buttons either.
            Self.choicesTurn(input: [:], result: ["question": "Which?", "choices": ["A", "A"], "showing": true]),
            Self.choicesTurn(input: [:], result: ["question": "Which?", "choices": ["A", "B", "C", "D"], "showing": true]),
            Self.choicesTurn(input: [:], result: ["question": "Which?", "choices": ["A", "B"]]),
        ]
        for data in cases {
            let events = Self.events(Self.parse(data).outputs)
            #expect(events.contains { if case .toolFinished = $0 { true } else { false } })
            #expect(!events.contains { if case .choices = $0 { true } else { false } })
        }
    }

    @Test func ourRefusalsKeepTheirHeadline() {
        let data = Self.lines([
            ["type": "assistant", "message": ["id": "m3", "content": [["type": "tool_use", "id": "t3", "name": "mcp__binman__list_folder", "input": ["path": "~/.ssh"]]]]],
            ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t3", "is_error": true,
                                                      "content": [["type": "text", "text": "{\"error\":\"~/.ssh: That's SSH keys. Bin Man keeps out.\",\"headline\":\"Wasn't allowed in ~/.ssh\"}"]]]]]],
        ])
        // The parsed result travels with the event, for the expanded row.
        #expect(Self.events(Self.parse(data).outputs).last == .toolFinished(
            id: "t3", summary: "Wasn't allowed in ~/.ssh", isError: true,
            result: .object(["error": .string("~/.ssh: That's SSH keys. Bin Man keeps out."), "headline": .string("Wasn't allowed in ~/.ssh")])))
    }

    @Test func subAgentEventsAreSkipped() {
        let data = Self.lines([
            ["type": "stream_event", "parent_tool_use_id": "toolu_x",
             "event": ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "inner"]]],
        ])
        #expect(Self.parse(data).outputs.isEmpty)
    }

    @Test func rateLimitsAreRecognisedEveryWayTheyArrive() {
        let resets = 1_795_806_000.0
        let viaEvent = Self.lines([
            ["type": "rate_limit_event", "rate_limit_info": ["status": "rejected", "resetsAt": .double(resets)]],
            ["type": "result", "subtype": "success", "is_error": true, "result": "Something went wrong"],
        ])
        #expect(Self.parse(viaEvent).outputs.last == .failure(.rateLimited(resetsAt: Date(timeIntervalSince1970: resets))))

        let viaAssistant = Self.lines([
            ["type": "assistant", "error": "rate_limit", "message": ["id": "x", "model": "<synthetic>", "content": [["type": "text", "text": "Limit"]]]],
            ["type": "result", "subtype": "success", "is_error": true, "result": "Limit"],
        ])
        #expect(Self.parse(viaAssistant).outputs.last == .failure(.rateLimited(resetsAt: nil)))

        let viaStatus = Self.lines([["type": "result", "subtype": "error_during_execution", "is_error": true, "api_error_status": 429]])
        #expect(Self.parse(viaStatus).outputs.last == .failure(.rateLimited(resetsAt: nil)))
    }

    @Test func guardsAreCappedAndOtherErrorsAreCLIErrors() {
        let maxTurns = Self.lines([["type": "result", "subtype": "error_max_turns", "is_error": true]])
        guard case .failure(.capped(let message)) = Self.parse(maxTurns).outputs.last else { Issue.record("no failure"); return }
        #expect(message.contains("turn limit"))

        let budget = Self.lines([["type": "result", "subtype": "error_max_budget_usd", "is_error": true]])
        guard case .failure(.capped(let spent)) = Self.parse(budget).outputs.last else { Issue.record("no failure"); return }
        #expect(spent.contains("spending guard"))

        let network = Self.lines([["type": "result", "subtype": "error_during_execution", "is_error": true,
                                   "errors": ["Connection error."]]])
        #expect(Self.parse(network).outputs.last == .failure(.cliError("Connection error.")))
    }

    @Test func whatTheProcessLeavesBehindDecidesTheEnding() {
        let parser = ClaudeStreamParser()
        #expect(parser.finish(exitStatus: 1, stderr: "error: unknown option '--include-partial-messages'\n", cancelled: false)
                == .cliTooOld("error: unknown option '--include-partial-messages'"))
        #expect(parser.finish(exitStatus: 1, stderr: "Not logged in · Please run /login", cancelled: false) == .notSignedIn)
        #expect(parser.finish(exitStatus: 9, stderr: "", cancelled: false) == .cliError("The claude command stopped unexpectedly (exit 9)."))
    }
}
