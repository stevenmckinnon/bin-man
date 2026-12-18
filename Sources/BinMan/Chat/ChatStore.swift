import AppKit
import BinManCore
import Foundation
import Observation
import os

/// The conversation with head office, ready for the chat UI to render as it is.
///
/// Owns one head-office transport (a `ClaudeSession`, or a scripted fake for development). A
/// transcript is a list of messages; the Bin Man's messages are made of ordered blocks (text, tool
/// activity, proposal cards, errors) that grow while a turn streams. Views read `messages` and call
/// the methods; they never talk to the session.
///
/// Each message is its own observable object, so while a turn streams only that message's view
/// updates: `messages` itself changes only when a message is added or removed. Streamed text is
/// gathered and applied about 30 times a second (`DeltaCoalescer`), however fast it arrives.
@MainActor
@Observable
final class ChatStore {
    // MARK: Transcript model

    @MainActor
    @Observable
    final class Message: Identifiable {
        enum Role: Equatable { case user, binMan }
        let id = UUID()
        let role: Role
        var blocks: [Block]
        let date: Date
        /// True while this message is still arriving.
        var isStreaming = false
        /// When the answer finished, for "took 12s".
        var finishedAt: Date?
        /// What the turn cost, when it finished cleanly.
        var usage: ChatUsage?

        init(role: Role, blocks: [Block], date: Date = Date(), isStreaming: Bool = false) {
            self.role = role
            self.blocks = blocks
            self.date = date
            self.isStreaming = isStreaming
        }

        /// Everything said in text, for copy and accessibility.
        var plainText: String {
            blocks.compactMap { if case .text(let t) = $0 { t.text } else { nil } }.joined(separator: "\n\n")
        }

        var hasError: Bool { blocks.contains { if case .error = $0 { true } else { false } } }
        var duration: TimeInterval? { finishedAt.map { $0.timeIntervalSince(date) } }
    }

    enum Block: Identifiable, Equatable {
        case text(TextBlock)
        case tool(ToolBlock)
        case proposal(ProposalBlock)
        case error(ErrorBlock)

        var id: String {
            switch self {
            case .text(let b): b.id.uuidString
            case .tool(let b): b.id
            case .proposal(let b): "proposal-" + b.id
            case .error(let b): b.id.uuidString
            }
        }
    }

    struct TextBlock: Equatable {
        var id = UUID()
        /// Markdown, possibly half-finished while streaming.
        var text: String
    }

    struct ToolBlock: Equatable {
        enum State: Equatable { case running, done, failed }
        /// The CLI's tool-use id.
        let id: String
        /// Bare tool name (`list_folder`).
        let name: String
        let input: JSONValue
        var state: State
        /// One line in his voice: "Having a look in ~/Downloads…" while running, then the tool's own
        /// "Had a look in ~/Downloads · 42 items".
        var summary: String
        /// For the expanded row: the call as made.
        var detail: String
        /// What the tool returned, for the tidy key/value view (and "Show raw").
        var result: JSONValue?
    }

    struct ProposalBlock: Equatable {
        enum Status: Equatable {
            case proposed
            /// Put out; `added` of them went onto the kerb (the rest were already out or refused).
            case onTheKerb(added: Int)
            case dismissed
        }

        /// Same as the tool-use id it came from.
        var id: String { proposal.id }
        let proposal: Proposal
        /// Paths of accepted items the user has ticked. All accepted items start ticked.
        var ticked: Set<String>
        var status: Status = .proposed
        /// Per item, after "Put on the kerb" or "Keep": why it didn't go out, or that it's kept.
        var notes: [String: String] = [:]
        /// Items the user chose to keep from this card.
        var kept: Set<String> = []
        /// Items put off with "Not now, ask me again later".
        var later: Set<String> = []
        /// What actually went onto the kerb from this card, for "Take them back in".
        var wentOut: [String] = []
        /// When: the kerb items' own `added`.
        var wentOutAt = Date.distantPast

        var tickedBytes: Int64 {
            proposal.accepted.filter { ticked.contains($0.path) }.reduce(0) { $0 + ($1.bytes ?? 0) }
        }
        var tickedCount: Int { proposal.accepted.filter { ticked.contains($0.path) }.count }
    }

    struct ErrorBlock: Equatable {
        var id = UUID()
        let failure: ChatFailure
        /// In his voice, for the row.
        let friendly: String
        /// The real reason, for "details".
        let raw: String
        var isCancellation: Bool { failure == .cancelled }
    }

    // MARK: State

    private(set) var messages: [Message] = []
    /// A turn is streaming. The crab is `.thinking` on the street meanwhile.
    private(set) var isRunning = false
    /// Whether a `claude` command was found (checked at launch, on every send and on "Check again").
    private(set) var isAvailable: Bool
    /// A `claude` that's there but isn't Anthropic's, when that's all there is.
    private(set) var turnedDownCLI: String?
    /// The last finished turn's usage, for a quiet footer or a debug line.
    private(set) var lastUsage: ChatUsage?
    /// Whether the last `claude` head office started holds any of Bin Man's access (Settings says
    /// so). Nil until one has been started since the app opened.
    private(set) var isolation: HeadOfficeIsolation?
    /// The chat pane is showing. Remembered between launches.
    var paneOpen: Bool {
        didSet { if persist, paneOpen != oldValue { AppPaths.defaults.set(paneOpen, forKey: Self.paneKey) } }
    }
    /// The buttons head office offered (`offer_choices`), if any are showing, and under which message.
    private(set) var choices = ChoiceSlot()
    /// Bumped when something outside the pane starts a question ("Ask the Bin Man about this"), so
    /// the transcript scrolls to it and the composer takes focus.
    private(set) var revealCount = 0

    /// Developer counter: how many times streamed text was applied to the transcript.
    @ObservationIgnored private(set) var textApplications = 0
    @ObservationIgnored private(set) var deltasReceived = 0

    @ObservationIgnored private let transport: HeadOfficeTransport?
    @ObservationIgnored private let model: BinManModel
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// What the last user message was, for `retry`.
    @ObservationIgnored private var lastPrompt: (text: String, display: String)?
    @ObservationIgnored private var coalescer = DeltaCoalescer()
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "chat")

    static let paneKey = "chat.paneOpen"

    /// `live: false` is for renders and the probe's in-memory model: nothing is remembered.
    /// `transport` replaces head office (the scripted fake); by default it's the real CLI.
    init(model: BinManModel, settings: AppSettings, live: Bool = true, transport: HeadOfficeTransport? = nil) {
        self.model = model
        self.settings = settings
        persist = live && transport == nil
        paneOpen = (live ? AppPaths.defaults.object(forKey: Self.paneKey) as? Bool : nil) ?? true
        if let transport {
            self.transport = transport
            isAvailable = true
        } else {
            let look = live ? ClaudeCLI.look() : (found: nil, turnedDown: nil)
            isAvailable = look.found != nil
            turnedDownCLI = look.turnedDown
            self.transport = live ? HeadOfficeLauncher.relayExecutable().map { HeadOfficeTransport.live(relayCommand: $0) } : nil
        }
    }

    // MARK: Talking

    /// Sends a message. `display` is what the transcript shows when it differs from what's sent
    /// (a canned question with the details spelled out for Claude).
    func send(_ text: String, display: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        let shown = display ?? trimmed
        // Anything the user says answers or overrides the question, so its buttons go.
        choices.clear()
        lastPrompt = (trimmed, shown)
        messages.append(Message(role: .user, blocks: [.text(TextBlock(text: shown))]))
        run(trimmed)
    }

    /// The last thing the user said, for Up-arrow in an empty composer.
    var lastUserText: String? {
        messages.last(where: { $0.role == .user })?.plainText
    }

    /// Stops the turn that's running. What arrived so far stays; an error row says it was stopped.
    func stop() {
        transport?.cancel()
    }

    /// Asks the last question again. A failed, stopped or untouched answer to it is replaced; one
    /// whose proposal was acted on stays, and the new answer follows it.
    func retry() {
        guard !isRunning, let last = lastPrompt else { return }
        choices.clear()
        if let message = messages.last, message.role == .binMan {
            let actedOn = message.blocks.contains {
                if case .proposal(let p) = $0 { p.status != .proposed } else { false }
            }
            if !actedOn { messages.removeLast() }
        }
        run(last.text)
    }

    /// A proposal card is waiting for an answer (the street holds its replies meanwhile).
    var hasOpenProposal: Bool {
        paneOpen && messages.contains { m in m.blocks.contains { if case .proposal(let p) = $0 { p.status == .proposed } else { false } } }
    }

    /// Whether `retry` has something to ask again.
    var canRetry: Bool { !isRunning && lastPrompt != nil && isAvailable }

    /// A fresh conversation: transcript cleared, head office forgets.
    func newChat() {
        transport?.reset()
        runTask?.cancel()
        flushTask?.cancel()
        flushTask = nil
        coalescer = DeltaCoalescer()
        messages = []
        choices.clear()
        lastPrompt = nil
        lastUsage = nil
        if isRunning { endRun() }
        checkAvailability()
    }

    /// "Check again" on the not-set-up panel, and before every run.
    func checkAvailability() {
        guard persist else { return }
        let look = ClaudeCLI.look()
        isAvailable = look.found != nil
        turnedDownCLI = look.turnedDown
    }

    /// For app quit: nothing of ours outlives the app, and head office's socket and its folder are
    /// removed. Only when the app is really going (`applicationWillTerminate`, the smoke run's
    /// end): after this no turn can get its tools.
    func shutdown() {
        transport?.shutdown()
    }

    /// For an update that's about to be installed: the turn that's running is stopped, with its
    /// CLI and relay, and waited for. The endpoint stays, so if the install is held back or fails
    /// head office still works; it goes when the app actually quits (`shutdown`).
    func stopForUpdate() {
        guard let transport else { return }
        if let stopAndWait = transport.stopAndWait { stopAndWait() } else { transport.cancel() }
    }

    /// Where head office's socket is, once a turn has made it (for the UI smoke run).
    var endpointFolder: String? { transport?.endpointFolder() }

    /// "Ask the Bin Man about this" on a file row: opens the pane and asks.
    func askAbout(_ item: ScanItem, in category: CleanupCategory) {
        let age = item.modified.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: .now) } ?? "unknown"
        let path = (item.url.path as NSString).abbreviatingWithTildeInPath
        reveal()
        send("What is this, and is it safe to bin? \(path) (\(item.bytes.bytesString), last modified \(age), found in my \"\(category.name)\" bin). Have a look if you need to.",
             display: "What's \(item.name)? Can I bin it?")
    }

    /// "Review my scan".
    func reviewScan() {
        reveal()
        send(ChatSuggestions.reviewPrompt, display: "Can you look over the scan and tell me what's safe to bin?")
    }

    func ask(_ suggestion: ChatSuggestion) {
        send(suggestion.prompt, display: suggestion.title)
    }

    /// Opens the pane and asks the transcript to scroll to the newest message.
    func reveal() {
        paneOpen = true
        revealCount += 1
    }

    /// Questions for an empty conversation, from the last scan.
    var suggestions: [ChatSuggestion] {
        ChatSuggestions.make(bins: model.results.map { .init(id: $0.category.id, name: $0.category.name, bytes: $0.totalBytes) })
    }

    /// What `@` can point at: the kerb, then every bin from the last scan (the list leaves out
    /// empty ones). Only names, sizes and dates, as everywhere else in the chat.
    var mentionCandidates: [ChatMention] {
        let kerb = model.kerb.kerb
        let kerbThings = kerb.items.sorted { $0.bytes > $1.bytes }
            .map { ChatMention.Thing(path: $0.path, bytes: $0.bytes, modified: nil) }
        let bins = model.results.map { result in
            ChatMention(kind: .bin(id: result.category.id), name: result.category.name, bytes: result.totalBytes,
                        count: result.items.count,
                        biggest: result.items.prefix(ChatMentions.thingsSent)
                            .map { ChatMention.Thing(path: $0.url.path, bytes: $0.bytes, modified: $0.modified) })
        }
        return [ChatMention(kind: .kerb, name: ChatMention.kerbName, bytes: kerb.totalBytes, count: kerb.items.count,
                            biggest: kerbThings)] + bins
    }

    /// Sends what was typed: shown as typed, `@` mentions and all; sent with the mentions spelled out.
    func sendTyped(_ text: String) {
        let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        send(ChatMentions.expand(shown, candidates: mentionCandidates), display: shown)
    }

    /// The whole conversation as plain text, for "Copy conversation".
    var transcriptText: String {
        messages.map { m in
            let who = m.role == .user ? "You" : "Bin Man"
            var parts: [String] = []
            for block in m.blocks {
                switch block {
                case .text(let t): parts.append(t.text)
                case .tool(let t): parts.append("· " + t.summary)
                case .proposal(let p):
                    let items = p.proposal.accepted.map { "  - \(($0.path as NSString).abbreviatingWithTildeInPath) (\($0.bytes?.bytesString ?? "?")): \($0.reason)" }
                    parts.append("[Proposal] \(p.proposal.title): \(p.proposal.summary)\n" + items.joined(separator: "\n"))
                case .error(let e): parts.append("(\(e.friendly))")
                }
            }
            return "\(who):\n" + parts.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    var headOfficeModel: HeadOfficeModel {
        get { settings.chat.model }
        set { settings.chat.model = newValue }
    }

    // MARK: Choices

    /// A click on one of head office's answer buttons: exactly what typing the label and pressing
    /// Return would do (`send`), nothing more. The label is his words sent back as the user's, so it
    /// has no more authority than that: it goes to no record, setting, keep list or street reply.
    /// Ignored while a turn runs or for a label that isn't on offer.
    func choose(_ label: String) {
        guard let text = choices.pick(label, running: isRunning) else { return }
        send(text)
    }

    // MARK: Proposals

    func toggle(_ item: Proposal.Item, in proposalID: String) {
        updateProposal(proposalID) { block in
            guard block.status == .proposed, item.isAccepted, !block.kept.contains(item.path) else { return }
            if block.ticked.contains(item.path) {
                block.ticked.remove(item.path)
            } else {
                block.ticked.insert(item.path)
                // Ticked again after "ask me later": the row's note no longer fits. What's remembered
                // goes only if it actually goes out.
                if block.later.remove(item.path) != nil { block.notes[item.path] = nil }
            }
        }
    }

    /// The card's "Select all" / "Deselect all". Never what's kept, collected or out already.
    func setAll(_ on: Bool, in proposalID: String) {
        guard let block = proposalBlock(proposalID), block.status == .proposed, !model.game.isUp else { return }
        let paths = selectable(block).map(\.path)
        updateProposal(proposalID) {
            if on { $0.ticked.formUnion(paths) } else { $0.ticked.subtract(paths) }
        }
    }

    /// For showing only; head office is never told.
    func appName(ofPath path: String) -> AppName? { model.names.name(ofPath: path) }

    /// What a card's "Select all" covers.
    func selectable(_ block: ProposalBlock) -> [Proposal.Item] {
        let kerb = model.kerb.kerb
        return block.proposal.accepted.filter {
            !block.kept.contains($0.path) && !kerb.contains(path: $0.path) && !kerb.covers(path: $0.path)
                && block.notes[$0.path] != Voice.proposalItemCollected
        }
    }

    /// "Not now": the card folds away, and can be brought back. What was on it is remembered as
    /// turned down, so head office doesn't suggest it again after a new chat.
    func dismiss(_ proposalID: String) {
        guard let block = proposalBlock(proposalID), block.status == .proposed else { return }
        let card = cardPaths(block)
        updateProposal(proposalID) { $0.status = .dismissed }
        model.kerb.decide { $0.cardSetAside(card, now: Date()) }
    }

    func restore(_ proposalID: String) {
        guard let block = proposalBlock(proposalID), block.status == .dismissed else { return }
        let card = cardPaths(block)
        updateProposal(proposalID) { $0.status = .proposed }
        model.kerb.decide { $0.cardShownAgain(card) }
    }

    /// A card's paths as the user leaves them, for `Decisions`. Only paths: none of head office's words.
    private func cardPaths(_ block: ProposalBlock) -> CardPaths {
        let kerb = model.kerb.kerb
        let accepted = block.proposal.accepted.map(\.path)
        let settled = accepted.filter {
            kerb.contains(path: $0) || kerb.covers(path: $0) || block.notes[$0] == Voice.proposalItemCollected
        }
        return CardPaths(accepted: accepted, ticked: block.ticked, kept: block.kept, settled: Set(settled))
    }

    /// Puts the ticked items on the kerb, filed like dropped items (the most specific bin that
    /// looks there, else the extras), with this proposal as their origin. Every item is
    /// checked again by `KerbStore` (policy, keep list, Trash). Uses the sizes the tool measured.
    func putOnKerb(_ proposalID: String, ticked: Set<String>? = nil) {
        guard let block = proposalBlock(proposalID), block.status == .proposed, !model.game.isUp else { return }
        let chosen = ticked ?? block.ticked
        var card = cardPaths(block)
        card.ticked = chosen
        var added: [String] = [], addedBytes: Int64 = 0
        let now = Date()
        var notes = block.notes
        for item in block.proposal.accepted where chosen.contains(item.path) && !block.kept.contains(item.path) {
            // Sizes come from the tool; one it ran out of time on counts as 0 rather than block the UI measuring.
            let outcome = model.kerb.drop(item.url, bytes: item.bytes ?? 0,
                                          origin: .proposal(title: block.proposal.title), now: now)
            switch outcome {
            case .added:
                added.append(item.path); addedBytes += item.bytes ?? 0
                notes[item.path] = nil
            case .alreadyOut: notes[item.path] = "Already on the kerb."
            case .refused(let why): notes[item.path] = why
            }
        }
        updateProposal(proposalID) {
            $0.status = .onTheKerb(added: added.count)
            $0.notes = notes
            $0.wentOut = added
            $0.wentOutAt = now
        }
        model.kerb.decide { $0.cardPutOut(card, wentOut: added, now: now) }
        model.touch()
        model.speech = Voice.proposalOnKerb(count: added.count, bytes: addedBytes)
    }

    /// Where what this card put out has got to: still out, collected, or off the kerb again.
    func standing(_ block: ProposalBlock) -> ProposalStanding {
        ProposalStanding(paths: block.wentOut, putOut: block.wentOutAt, kerb: model.kerb.kerb, history: model.kerb.history)
    }

    var isCollecting: Bool { model.kerb.isCollecting }

    /// "Take them back in": what this card put out and is still out comes off the kerb, and the card
    /// is live again. Also "Show again", once none of it is out. Anything collected since stays
    /// collected (Hauls puts that back), and stays unticked.
    func takeBackIn(_ proposalID: String) {
        guard let block = proposalBlock(proposalID), case .onTheKerb = block.status, !model.kerb.isCollecting else { return }
        let standing = standing(block)
        guard !standing.out.isEmpty || !standing.off.isEmpty else { return }
        model.kerb.takeIn(standing.out)
        if !standing.out.isEmpty { model.kerb.decide { $0.tookIn(standing.out, now: Date()) } }
        updateProposal(proposalID) {
            $0.status = .proposed
            $0.ticked = Set(standing.out + standing.off).subtracting($0.kept)
            for path in standing.collected { $0.notes[path] = Voice.proposalItemCollected }
            for path in standing.covered { $0.notes[path] = "Its folder is already on the kerb." }
            $0.wentOut = []
        }
        model.touch()
        if !standing.out.isEmpty { model.speech = Voice.takenBackIn }
    }

    /// "Keep this, stop suggesting it" on a proposal row: onto the keep list, off the card.
    func keep(_ item: Proposal.Item, in proposalID: String) {
        model.keep(url: item.url)
        updateProposal(proposalID) {
            $0.kept.insert(item.path)
            $0.ticked.remove(item.path)
            $0.notes[item.path] = "Kept. Bin Man won't suggest it again."
        }
    }

    /// "Not now, ask me again later" on a proposal row: unticked, remembered for a few months, and
    /// noted on the card. Not the keep list: he'll ask again after that.
    func askLater(_ item: Proposal.Item, in proposalID: String) {
        guard let block = proposalBlock(proposalID), block.status == .proposed, item.isAccepted,
              !block.kept.contains(item.path), !block.later.contains(item.path) else { return }
        let now = Date()
        let entry = model.kerb.decide { $0.askLater(item.path, now: now) }
        updateProposal(proposalID) {
            $0.later.insert(item.path)
            $0.ticked.remove(item.path)
            $0.notes[item.path] = Voice.askAgainLater(until: entry.until ?? entry.lapses)
        }
        model.touch()
    }

    /// "Review" on a settled card: the kerb review in the bottom bar.
    func reviewKerb() {
        model.route = .kerb
    }

    /// "Hauls" on a collected card.
    func showHauls() {
        model.route = .hauls
    }

    private func proposalBlock(_ id: String) -> ProposalBlock? {
        for message in messages.reversed() {
            for block in message.blocks { if case .proposal(let p) = block, p.id == id { return p } }
        }
        return nil
    }

    private func updateProposal(_ id: String, _ change: (inout ProposalBlock) -> Void) {
        for message in messages.reversed() {
            for b in message.blocks.indices {
                guard case .proposal(var p) = message.blocks[b], p.id == id else { continue }
                change(&p)
                message.blocks[b] = .proposal(p)
                return
            }
        }
    }

    // MARK: Running a turn

    private func run(_ text: String) {
        guard let transport else {
            appendFailure(.notInstalled)
            return
        }
        checkAvailability()
        transport.setModel(settings.chat.model.cliAlias)
        // The first message of a conversation carries the lie of the land.
        let prompt = transport.isContinuing() ? text : briefing() + text
        let message = Message(role: .binMan, blocks: [], isStreaming: true)
        messages.append(message)
        isRunning = true
        coalescer = DeltaCoalescer()
        model.touch()
        model.isThinking = true
        model.worried = false
        model.speech = Voice.thinking

        let stream = transport.send(prompt)
        runTask = Task { [weak self] in
            var failure: ChatFailure?
            do {
                for try await event in stream {
                    self?.apply(event, to: message)
                }
            } catch {
                failure = error as? ChatFailure ?? .cliError(error.localizedDescription)
            }
            self?.finish(message, failure: failure)
        }
    }

    private func briefing() -> String {
        HeadOffice.briefing(disk: model.disk, results: model.results, kerb: model.kerb.kerb,
                            binDay: settings.nextCollectionWords().map { words in
                                words + (settings.binDay.collectAutomatically ? " (collects automatically)" : " (asks first)")
                            },
                            keepCount: model.kerb.keep.entries.count, changes: model.scanChanges,
                            turnedDown: model.kerb.decisions.live(now: Date()).count)
    }

    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    private func apply(_ event: ChatEvent, to message: Message) {
        if case .textDelta(let delta) = event {
            deltasReceived += 1
            if let text = coalescer.add(delta, now: Self.now()) {
                appendText(text, to: message)
            } else {
                scheduleFlush(message)
            }
            return
        }
        // Anything else lands after the text before it.
        flushText(message)
        switch event {
        case .started:
            isolation = transport?.isolation() ?? isolation
        case .textDelta:
            break
        case .toolStarted(let id, let name, let input):
            message.blocks.append(.tool(ToolBlock(id: id, name: name, input: input, state: .running,
                                                  summary: Voice.toolRunning(name, input: input),
                                                  detail: Self.describeCall(name, input))))
        case .toolFinished(let id, let summary, let isError, let result):
            for b in message.blocks.indices {
                guard case .tool(var tool) = message.blocks[b], tool.id == id else { continue }
                tool.state = isError ? .failed : .done
                tool.summary = summary
                tool.result = result
                message.blocks[b] = .tool(tool)
            }
        case .proposal(let proposal):
            let out = model.kerb.kerb
            let ticked = Set(proposal.accepted.map(\.path).filter { !out.contains(path: $0) })
            var block = ProposalBlock(proposal: proposal, ticked: ticked)
            for item in proposal.accepted where out.contains(path: item.path) { block.notes[item.path] = "Already on the kerb." }
            message.blocks.append(.proposal(block))
            model.proposalArrived(count: proposal.accepted.count)
        case .choices(let offer):
            // One at a time: a second offer in the turn takes the first one's place.
            choices.show(offer, under: message.id.uuidString)
        case .finished(let usage):
            lastUsage = usage
            message.usage = usage
            log.notice("Turn finished: \(usage.turns) turns, tokens: \(usage.inputTokens) in, \(usage.cacheReadTokens) cache read, \(usage.cacheWriteTokens) cache write, \(usage.outputTokens) out, $\(usage.costUSD, format: .fixed(precision: 4)), \(usage.durationMs) ms")
        }
    }

    private func appendText(_ text: String, to message: Message) {
        textApplications += 1
        if case .text(var block) = message.blocks.last {
            block.text += text
            message.blocks[message.blocks.count - 1] = .text(block)
        } else {
            message.blocks.append(.text(TextBlock(text: text)))
        }
    }

    private func scheduleFlush(_ message: Message) {
        guard flushTask == nil, let due = coalescer.due() else { return }
        let wait = max(0, due - Self.now())
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.flushTask = nil
            self.flushText(message)
        }
    }

    private func flushText(_ message: Message) {
        flushTask?.cancel()
        flushTask = nil
        if let text = coalescer.take(now: Self.now()) { appendText(text, to: message) }
    }

    private func finish(_ message: Message, failure: ChatFailure?) {
        isolation = transport?.isolation() ?? isolation
        flushText(message)
        message.isStreaming = false
        message.finishedAt = Date()
        for b in message.blocks.indices {
            guard case .tool(var tool) = message.blocks[b], tool.state == .running else { continue }
            tool.state = .failed
            tool.summary = failure == .cancelled ? "Stopped" : "Didn't finish"
            message.blocks[b] = .tool(tool)
        }
        if let failure {
            message.blocks.append(.error(ErrorBlock(failure: failure, friendly: Voice.headOfficeFailure(failure),
                                                    raw: failure.detail)))
        }
        endRun()
        if let failure, failure != .cancelled {
            model.speech = Voice.noSignal
            model.worried = true
            log.error("Head office failed: \(failure.detail, privacy: .private)")
        } else if failure == nil {
            // A clipboard still up from a proposal says more than "head office has spoken".
            if model.acting != .clipboard { model.speech = Voice.answered }
            model.sounds.play(.radio)
        }
        model.touch()
        announce(failure == nil ? "Bin Man answered." : failure == .cancelled ? "Stopped." : "Bin Man couldn't reach head office.")
    }

    private func endRun() {
        isRunning = false
        model.isThinking = false
        runTask = nil
    }

    private func appendFailure(_ failure: ChatFailure) {
        let message = Message(role: .binMan, blocks: [.error(ErrorBlock(failure: failure, friendly: Voice.headOfficeFailure(failure),
                                                                      raw: failure.detail))])
        message.finishedAt = message.date
        messages.append(message)
    }

    /// VoiceOver hears when an answer lands, wherever focus is.
    private func announce(_ text: String) {
        guard persist || transport != nil, let window = NSApp?.mainWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// `list_folder(path: "~/Downloads", limit: 40)`
    static func describeCall(_ name: String, _ input: JSONValue) -> String {
        let args = (input.object ?? [:]).sorted { $0.key < $1.key }.map { key, value in
            let shown = value.compactString
            return "\(key): \(shown.count > 200 ? String(shown.prefix(200)) + "…" : shown)"
        }
        return "\(name)(\(args.joined(separator: ", ")))"
    }

    // MARK: Samples

    /// Renders and the fake stream: a ready-made transcript, nothing sent anywhere.
    /// `choices` hang under the last of his messages.
    func loadSample(_ messages: [Message], running: Bool = false, available: Bool = true, choices offer: ChoiceOffer? = nil) {
        self.messages = messages
        choices.clear()
        if let offer, let last = messages.last(where: { $0.role == .binMan }) { choices.show(offer, under: last.id.uuidString) }
        isRunning = running
        isAvailable = available
        if let last = messages.last(where: { $0.role == .user }) { lastPrompt = (last.plainText, last.plainText) }
    }
}

/// Where a turn's events come from: the real CLI, or a scripted fake.
struct HeadOfficeTransport {
    var isContinuing: () -> Bool
    var send: (String) -> AsyncThrowingStream<ChatEvent, Error>
    var cancel: () -> Void
    var reset: () -> Void
    var setModel: (String?) -> Void
    /// The app is quitting: stop everything, the endpoint included.
    var shutdown: () -> Void
    /// Stops the running turn and waits for it, leaving the transport usable (before an update is
    /// installed). Nil: `cancel` does.
    var stopAndWait: (() -> Void)? = nil
    /// The head-office endpoint's socket folder, once it has one (the UI smoke run checks it's
    /// gone after quitting).
    var endpointFolder: () -> String? = { nil }
    /// How the last `claude` was started (`ClaudeSession.isolation`). Nil for the scripted fake.
    var isolation: () -> HeadOfficeIsolation? = { nil }

    /// The real CLI, with the app answering its tools itself. The endpoint is this transport's,
    /// for the app's whole life: made on the first turn (`HeadOfficeEndpoint`), stopped on quit.
    /// The tools run in this process, so an isolated (`--data-dir`) app's head office sees its
    /// own records and stand-in home and never the real ones.
    static func live(relayCommand: String) -> HeadOfficeTransport {
        // Which build this is, read now, while it's the copy that was launched (see `AppVersion`).
        let version = AppVersion.current
        let endpoint = HeadOfficeEndpoint.live(version: version)
        // Socket folders a crashed copy left in the temporary folder; never one of a copy still running.
        DispatchQueue.global(qos: .utility).async { MCPEndpoint.sweepLeftovers() }
        let session = ClaudeSession(configuration: .init(relayCommand: relayCommand, tools: endpoint))
        return HeadOfficeTransport(isContinuing: { session.isContinuing }, send: { session.send($0) },
                                   cancel: { session.cancel() }, reset: { session.reset() },
                                   setModel: { session.configuration.model = $0 },
                                   shutdown: {
                                       session.cancelAndWait(timeout: 2)
                                       endpoint.stop()
                                   },
                                   stopAndWait: { session.cancelAndWait(timeout: 2) },
                                   endpointFolder: { endpoint.folder },
                                   isolation: { session.isolation })
    }
}
