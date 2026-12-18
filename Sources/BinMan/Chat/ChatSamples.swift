import BinManCore
import Foundation

/// Made-up conversations for renders, the fake stream and checking layouts. Nothing here is
/// sent anywhere or touches the disk.
@MainActor
enum ChatSamples {
    typealias M = ChatStore.Message
    static var home: String { AppPaths.home.path }

    static func user(_ text: String, at minutesAgo: Double = 3) -> M {
        M(role: .user, blocks: [.text(.init(text: text))], date: Date().addingTimeInterval(-minutesAgo * 60))
    }

    static func answer(_ blocks: [ChatStore.Block], streaming: Bool = false, took: Double = 14, cost: Double = 0.031,
                       minutesAgo: Double = 3) -> M {
        let m = M(role: .binMan, blocks: blocks, date: Date().addingTimeInterval(-minutesAgo * 60), isStreaming: streaming)
        if !streaming {
            m.finishedAt = m.date.addingTimeInterval(took)
            m.usage = ChatUsage(costUSD: cost, durationMs: Int(took * 1000), turns: 3)
        }
        return m
    }

    static func text(_ s: String) -> ChatStore.Block { .text(.init(text: s)) }

    /// A question with `@` mentions in it, as it shows once sent.
    static var mentioned: [M] {
        [user("Is anything in @App caches or @Old downloads worth keeping?"),
         answer([text("Right, let's have a look in those two. Caches first: all of it rebuilds itself.")])]
    }

    static func tool(_ id: String, _ name: String, _ input: JSONValue, _ state: ChatStore.ToolBlock.State, summary: String? = nil,
                     result: JSONValue? = nil) -> ChatStore.Block {
        .tool(.init(id: id, name: name, input: input, state: state,
                    summary: summary ?? Voice.toolRunning(name, input: input),
                    detail: ChatStore.describeCall(name, input), result: result))
    }

    static let listResult: JSONValue = .object([
        "headline": .string("Had a look in ~/Developer · 412 items"), "path": .string("~/Developer"), "total": .int(412),
        "truncated": .bool(true),
        "items": .array([
            .object(["name": .string("old-shop-app"), "size": .string("3.4 GB"), "kind": .string("folder"), "modified": .string("2024-03-02")]),
            .object(["name": .string("crab-game"), "size": .string("1.1 GB"), "kind": .string("folder"), "modified": .string("2025-08-19")]),
            .object(["name": .string("dotfiles"), "size": .string("2 MB"), "kind": .string("folder"), "modified": .string("2026-11-01")]),
        ]),
    ])

    static var lookedAround: [ChatStore.Block] {
        [
            tool("t1", "disk_overview", .object([:]), .done, summary: "Checked the disk · 61 GB free of 494 GB"),
            tool("t2", "list_folder", .object(["path": .string("~/Developer"), "limit": .int(40)]), .done,
                 summary: "Had a look in ~/Developer · 412 items", result: listResult),
            tool("t3", "find_dev_leftovers", .object(["root": .string("~/Developer"), "stale_days": .int(90)]), .done,
                 summary: "Went looking for builder's rubble in ~/Developer · 6 piles, 7.9 GB"),
            tool("t4", "measure", .object(["path": .string("~/Library/Developer/Xcode/DerivedData")]), .done,
                 summary: "Measured ~/Library/Developer/Xcode/DerivedData · 12.4 GB"),
        ]
    }

    static var proposal: Proposal {
        Proposal(id: "p1", title: "Old project rubble", summary: "Build folders and downloaded packages from three projects you haven't touched since spring. They all rebuild themselves if you open the project again.",
                 confidence: .high, items: [
                     .init(path: home + "/Developer/old-shop-app/node_modules", reason: "npm packages. `npm install` fetches them again.", bytes: 2_310_000_000, status: .accepted),
                     .init(path: home + "/Library/Developer/Xcode/DerivedData/CrabGame-fhqzwx", reason: "Xcode's builder's rubble for a project last built in August.", bytes: 4_120_000_000, status: .accepted),
                     .init(path: home + "/Developer/crab-game/.build", reason: "Swift build output. Rebuilt on the next `swift build`.", bytes: 1_480_000_000, status: .accepted),
                     .init(path: home + "/Developer/old-shop-app/dist", reason: "A production build from March.", bytes: 86_000_000, status: .accepted),
                     .init(path: home + "/.ssh", reason: "Looked unused.", bytes: nil, status: .rejected("That's SSH keys. Bin Man keeps out.")),
                     .init(path: home + "/Developer/dotfiles/.git", reason: "Big history.", bytes: nil, status: .rejected("A git repository's history isn't rubbish.")),
                 ])
    }

    static func proposalBlock(_ status: ChatStore.ProposalBlock.Status) -> ChatStore.Block {
        let p = proposal
        var block = ChatStore.ProposalBlock(proposal: p, ticked: Set(p.accepted.map(\.path)))
        block.ticked.remove(p.accepted[3].path)
        block.status = status
        if case .onTheKerb = status {
            block.wentOut = Array(p.accepted.prefix(3).map(\.path))
            block.wentOutAt = putOut
        }
        return .proposal(block)
    }

    /// When the sample cards' things went out.
    private static let putOut = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// A card whose things have since been collected.
    static var collectedBlock: ChatStore.Block {
        var block = ChatStore.ProposalBlock(proposal: proposal, ticked: [])
        block.status = .onTheKerb(added: 1)
        block.wentOut = proposal.accepted.suffix(1).map(\.path)
        block.wentOutAt = putOut
        return .proposal(block)
    }

    /// The kerb and hauls the sample cards describe (in memory only).
    static func setUpKerb(_ kerb: KerbModel) {
        func item(_ i: Proposal.Item) -> KerbItem {
            KerbItem(path: i.path, bytes: i.bytes ?? 0, binID: CleanupCategory.droppedID, sourceID: CleanupCategory.droppedSourceID,
                     added: putOut, origin: .proposal(title: proposal.title))
        }
        let gone = proposal.accepted.suffix(1).map {
            Haul.Item(originalPath: $0.path, bytes: $0.bytes ?? 0, trashPath: nil, binID: CleanupCategory.droppedID)
        }
        kerb.loadSample(kerb: KerbStore(items: proposal.accepted.prefix(3).map(item)),
                        hauls: [Haul(date: putOut.addingTimeInterval(60), trigger: .manual, items: gone)], restorable: [])
    }

    // MARK: Markdown

    static let fullMarkdown = """
    Right then, here's the lie of the land. You've got **61 GB free** of 494 GB, which is fine, but there's a fair bit of *proper rubbish* about.

    ## The big three

    1. **Builder's rubble** (Xcode's DerivedData) in `~/Library/Developer/Xcode/DerivedData`: 12.4 GB. Safe as houses; Xcode makes a fresh pile next build.
    2. **Old project leftovers**: `node_modules` and `.build` folders in projects you haven't opened since spring.
       - `old-shop-app` is the worst: 2.3 GB of packages.
       - `crab-game` has 1.5 GB of build output.
    3. **The porch pile** (Downloads): 3 installers you've already used.

    > Heads up: anything in `~/Library/Mobile Documents` is iCloud Drive. I'd leave that alone.

    If you'd rather check one yourself first, this shows the biggest folders:

    ```sh
    du -sh ~/Library/Developer/Xcode/DerivedData/* | sort -h | tail -5
    ```

    | Pile | Size | Verdict |
    |:-----|-----:|:--------|
    | DerivedData | 12.4 GB | Bin |
    | node_modules | 2.3 GB | Bin |
    | Downloads | 1.9 GB | Check |

    ---

    More on what's safe in [Apple's guide](https://support.apple.com/guide/mac-help/free-up-storage-space-sysp4ee93ca4/mac). I've put the sure ones in a card below. Untick what you'd rather keep.
    """

    static let midStreamMarkdown = """
    Right then. Two big piles, and both are **safe as houses**:

    - **Builder's rubble** (Xcode's DerivedData) in `~/Library/Developer/Xcode/DerivedData`: 12.4 GB
    - Old `node_modules` in **old-shop-a
    """

    // MARK: Scenes

    static var working: [M] {
        [user("What's eating my disk?", at: 0.1), answer([], streaming: true, minutesAgo: 0.05)]
    }

    static var toolsRunning: [M] {
        [user("Find old project leftovers", at: 0.2),
         answer([
             tool("t1", "disk_overview", .object([:]), .done, summary: "Checked the disk · 61 GB free of 494 GB"),
             tool("t2", "list_folder", .object(["path": .string("~/Developer")]), .done, summary: "Had a look in ~/Developer · 412 items"),
             tool("t3", "find_dev_leftovers", .object(["root": .string("~/Developer"), "stale_days": .int(90)]), .running),
             tool("t4", "measure", .object(["path": .string("~/Library/Developer/Xcode/DerivedData")]), .running),
         ], streaming: true, minutesAgo: 0.1)]
    }

    static var midStream: [M] {
        [user("What's eating my disk?", at: 0.5),
         answer(Array(lookedAround.prefix(2)) + [text(midStreamMarkdown)], streaming: true, minutesAgo: 0.4)]
    }

    static var fullAnswer: [M] {
        [user("What's eating my disk?"), answer(lookedAround + [text(fullMarkdown), proposalBlock(.proposed)])]
    }

    /// Sizes and short names in code spans, placed so they land on line ends: each chip has to
    /// stay whole (`InlineCodeBreaks`), and the long path at the end still has to wrap.
    static var chips: [M] {
        [user("Where's the rest?"),
         answer([text("""
         **Bigger wins, but your call:**

         - **The porch pile:** `5.21 GB`, nearly all in `~/Downloads/Creative`.
         - **Marquee's test folders:** `marketing` (`657 MB`), `jellyfin-test` (`594 MB`) and `silo-test` (`245 MB`). They're in `build`.

         **Not worth much fuss:** old project rubble in `cleanyourtv` is only `41 MB`. I also found possible leftovers from removed apps, such as Blackmagic Design (`625 MB`) and TabNine (`253 MB`). The longest one is `~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Templates`.
         """)])]
    }

    static var activity: [M] {
        [user("Find old project leftovers"),
         answer(lookedAround + [text("Six piles of builder's rubble, 7.9 GB all told. The card below has the ones I'm sure about.")])]
    }

    static var cards: [M] {
        [user("Bin the old project rubble?", at: 9),
         answer([text("Here's what I'd put out."), proposalBlock(.proposed)], minutesAgo: 9),
         user("And the second lot?", at: 6),
         answer([proposalBlock(.onTheKerb(added: 3)), text("Lovely. Three items out on the kerb. Nothing moves till bin day.")], minutesAgo: 6),
         user("And the odds and ends?", at: 4),
         answer([collectedBlock], minutesAgo: 4),
         user("What about these?", at: 3),
         answer([proposalBlock(.dismissed), text("Fair enough, I'll leave that lot.")], minutesAgo: 3)]
    }

    static var errors: [M] {
        [user("What's in my caches?", at: 4),
         answer([tool("t1", "list_folder", .object(["path": .string("~/Library/Caches")]), .failed, summary: "Stopped"),
                 .error(.init(failure: .cancelled, friendly: "Right, I'll stop there.", raw: "Stopped."))], minutesAgo: 4),
         user("Try again?", at: 1),
         answer([.error(.init(failure: .cliError("API Error: 529 Overloaded"), friendly: "Lost the signal to head office. Try again in a bit?",
                              raw: "API Error: 529 {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}"))],
                minutesAgo: 1)]
    }

    // MARK: Choices

    nonisolated static let question = "Is ~/Archive/2019 yours, or a backup of something you've got elsewhere?"
    nonisolated static let choices = ["Mine, keep it", "It's a backup", "Not sure"]

    /// A question with buttons, built through the same checks the tool and the parser use, so a
    /// sample that wouldn't pass them shows nothing (nil) rather than something the app never would.
    static func offer(id: String = "c1", question: String = question, choices: [String] = choices) -> ChoiceOffer? {
        try? ChoiceOffer.checked(id: id, question: question, choices: choices.map { .string($0) }).get()
    }

    /// The longest labels allowed, so the row has to stack.
    static var longOffer: ChoiceOffer? {
        offer(id: "c2", question: "Those three folders in ~/Archive haven't been opened since 2019. Do you still need any of them, or were they copied somewhere?",
              choices: ["Keep them, they're my only copies", "Copies, the originals are on a disk", "Let me check and come back to you"])
    }

    static var askedResult: JSONValue {
        .object(["question": .string(question), "choices": .array(choices.map { .string($0) }), "showing": true, "answered": false,
                 "headline": "Put a question to you · 3 answers to pick from"])
    }

    static var askingBlocks: [ChatStore.Block] {
        [
            tool("q1", "list_folder", .object(["path": .string("~/Archive")]), .done, summary: "Had a look in ~/Archive · 3 items"),
            tool("q2", "measure", .object(["path": .string("~/Archive/2019")]), .done, summary: "Measured ~/Archive/2019 · 14.2 GB"),
            text("There's 14.2 GB in `~/Archive/2019`, untouched since that year. From here I can't tell whether it's yours or a copy of something kept elsewhere, so I'd rather ask than guess."),
            tool("c1", "offer_choices", .object(["question": .string(question)]), .done,
                 summary: "Put a question to you · 3 answers to pick from", result: askedResult),
        ]
    }

    /// He's asked; the buttons hang under his message.
    static var asking: [M] {
        [user("Can anything in my Archive folder go?", at: 2), answer(askingBlocks, minutesAgo: 2)]
    }

    /// Still answering: the buttons show but wait for him to finish.
    static var askingStillGoing: [M] {
        [user("Can anything in my Archive folder go?", at: 0.3), answer(askingBlocks, streaming: true, minutesAgo: 0.2)]
    }

    /// The longest labels at once.
    static var askingLong: [M] {
        [user("What about the rest of the Archive?", at: 1),
         answer([text("Three more folders in there, all from 2019."),
                 tool("c2", "offer_choices", .object([:]), .done, summary: "Put a question to you · 3 answers to pick from")], minutesAgo: 1)]
    }

    /// Answered with a click: the buttons have gone, the question's row is back as the record, and the
    /// label is an ordinary message from the user.
    static var answered: [M] {
        [user("Can anything in my Archive folder go?", at: 3), answer(askingBlocks, minutesAgo: 3),
         user("It's a backup", at: 1),
         answer([text("Right then. If the originals are safe elsewhere, the copy's just taking up room. I'll put it on a card for you to decide.")], minutesAgo: 1)]
    }

    static var long: [M] {
        var out: [M] = []
        let qa: [(String, String)] = [
            ("Is my Downloads folder worth a look?", "The porch pile's got **1.9 GB** in it. Mostly installers you've already run: `Xcode_26.dmg`, two Zoom installers and a Figma one. Safe to bin."),
            ("What about the Spotify cache?", "Crumbs (app caches), 2.4 GB of 'em in `~/Library/Caches/com.spotify.client`. Spotify fetches what it needs again. The only cost is it re-downloads songs you've saved for offline."),
            ("And logs?", "Old diaries (logs): 300 MB. Nobody reads 'em unless something's gone wrong. Bin away."),
            ("Anything I shouldn't touch?", "Leave these alone:\n\n- `~/Library/Mobile Documents` (that's iCloud Drive)\n- `~/Library/Containers` for apps you still use\n- Anything in `~/Pictures`. I don't do photos."),
            ("Thanks!", "Lovely. Give us a shout on bin day."),
        ]
        for (i, pair) in qa.enumerated() {
            let ago = Double(30 - i * 5)
            out.append(user(pair.0, at: ago))
            out.append(answer([text(pair.1)], took: Double(6 + i * 2), minutesAgo: ago - 0.2))
        }
        return out
    }

    // MARK: Fake stream

    /// A whole turn with realistic timing: two tools, then a long answer arriving in small,
    /// fast pieces (faster than the CLI ever sends them), a proposal, and the end.
    static func script(fast: Bool = false) -> [(delay: Double, event: ChatEvent)] {
        let k = fast ? 0.2 : 1.0
        var out: [(Double, ChatEvent)] = [
            (0.25 * k, .started(sessionID: "fake")),
            (0.6 * k, .toolStarted(id: "f1", name: "disk_overview", input: .object([:]))),
            (0.5 * k, .toolFinished(id: "f1", summary: "Checked the disk · 61 GB free of 494 GB", isError: false,
                                    result: .object(["size": .string("494 GB"), "free": .string("61 GB")]))),
            (0.3 * k, .toolStarted(id: "f2", name: "list_folder", input: .object(["path": .string("~/Developer")]))),
            (0.9 * k, .toolFinished(id: "f2", summary: "Had a look in ~/Developer · 412 items", isError: false, result: listResult)),
            (0.4 * k, .toolStarted(id: "f3", name: "find_dev_leftovers", input: .object(["root": .string("~/Developer")]))),
            (1.1 * k, .toolFinished(id: "f3", summary: "Went looking for builder's rubble in ~/Developer · 6 piles, 7.9 GB", isError: false, result: nil)),
            (0.7 * k, .textDelta("")),
        ]
        // ~4 ms apart, 1 to 6 characters each: about 250 deltas a second.
        var rng = SplitMix(seed: 7)
        var rest = Substring(fullMarkdown)
        while !rest.isEmpty {
            let n = min(rest.count, 1 + Int(rng.next() % 6))
            out.append((0.004 * k, .textDelta(String(rest.prefix(n)))))
            rest = rest.dropFirst(n)
        }
        out.append((0.3 * k, .toolStarted(id: "f4", name: "propose_cleanup", input: .object(["title": .string("Old project rubble")]))))
        out.append((0.6 * k, .toolFinished(id: "f4", summary: "Wrote up a proposal · 4 items, 8.0 GB", isError: false, result: nil)))
        out.append((0.0, .proposal(Proposal(id: "f4", title: proposal.title, summary: proposal.summary, confidence: .high, items: proposal.items))))
        out.append((0.2 * k, .textDelta("\n\nThat's the card. Tick what you agree with.")))
        out.append((0.2 * k, .finished(ChatUsage(sessionID: "fake", outputTokens: 640, costUSD: 0.0213, durationMs: 9_000, turns: 4))))
        return out
    }

    /// A follow-up turn that asks with buttons instead of guessing.
    static func choicesScript(fast: Bool = false) -> [(delay: Double, event: ChatEvent)] {
        let k = fast ? 0.2 : 1.0
        var out: [(Double, ChatEvent)] = [
            (0.25 * k, .started(sessionID: "fake")),
            (0.5 * k, .toolStarted(id: "fq1", name: "measure", input: .object(["path": .string("~/Archive/2019")]))),
            (0.7 * k, .toolFinished(id: "fq1", summary: "Measured ~/Archive/2019 · 14.2 GB", isError: false, result: nil)),
        ]
        for word in "There's 14.2 GB in `~/Archive/2019`. I can't tell from here whether it's yours or a copy, so I'll ask.".split(separator: " ") {
            out.append((0.03 * k, .textDelta(String(word) + " ")))
        }
        out.append((0.3 * k, .toolStarted(id: "fq2", name: "offer_choices", input: .object(["question": .string(question)]))))
        out.append((0.3 * k, .toolFinished(id: "fq2", summary: "Put a question to you · 3 answers to pick from", isError: false, result: askedResult)))
        if let o = offer(id: "fq2") { out.append((0.0, .choices(o))) }
        out.append((0.2 * k, .finished(ChatUsage(sessionID: "fake", outputTokens: 120, costUSD: 0.006, durationMs: 3_000, turns: 3))))
        return out
    }

    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

/// Head office played from a script: for developing the chat without spending anyone's allowance
/// (`--fake-chat`) and for `--stream-check`.
enum FakeHeadOffice {
    static func transport(fast: Bool = false) -> HeadOfficeTransport {
        let state = FakeState()
        return HeadOfficeTransport(
            isContinuing: { state.turns > 0 },
            send: { prompt in
                // "Ask me" in the message gets the turn that asks with buttons; a click (which sends
                // the label) then gets the full answer. Every other message gets the full answer, so
                // the smoke run's turns are the same whatever order they come in.
                let asks = prompt.range(of: "ask me", options: .caseInsensitive) != nil
                let script = MainActor.assumeIsolated { asks ? ChatSamples.choicesScript(fast: fast) : ChatSamples.script(fast: fast) }
                let (stream, continuation) = AsyncThrowingStream.makeStream(of: ChatEvent.self, throwing: Error.self)
                let task = Task.detached {
                    for (delay, event) in script {
                        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                        if Task.isCancelled { return }
                        if case .textDelta(let t) = event, t.isEmpty { continue }
                        continuation.yield(event)
                    }
                    continuation.finish()
                }
                state.cancel = {
                    task.cancel()
                    continuation.finish(throwing: ChatFailure.cancelled)
                }
                state.turns += 1
                return stream
            },
            cancel: { state.cancel?() },
            reset: { state.cancel?(); state.turns = 0 },
            setModel: { _ in },
            shutdown: { state.cancel?() })
    }

    private final class FakeState: @unchecked Sendable {
        var turns = 0
        var cancel: (() -> Void)?
    }
}
