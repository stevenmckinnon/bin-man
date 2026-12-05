import Foundation

// Small pieces of the chat that are pure logic, kept here so they can be tested.

/// Whether the transcript follows new text down, like a terminal.
///
/// It starts pinned. Scrolling up by more than `threshold` unpins it (and the "Jump to latest" pill
/// shows); coming back to the bottom, sending a message or pressing the pill pins it again. Only
/// the user's own scrolling counts: the view must not report scrolls it made itself.
public struct ScrollPin: Equatable, Sendable {
    public private(set) var isPinned = true
    /// How far from the bottom the user is, as last reported.
    public private(set) var distanceFromBottom: Double = 0
    /// Content arrived while unpinned (the pill says so).
    public private(set) var hasUnseen = false
    public var threshold: Double

    public init(threshold: Double = 40) {
        self.threshold = threshold
    }

    public var showsJumpButton: Bool { !isPinned }

    /// The user scrolled; `distance` is how far the bottom of the content is below the viewport.
    public mutating func userScrolled(distanceFromBottom distance: Double) {
        distanceFromBottom = max(0, distance)
        if distanceFromBottom <= threshold {
            isPinned = true
            hasUnseen = false
        } else {
            isPinned = false
        }
    }

    /// The content changed size. Returns true when the view should scroll to the bottom.
    public mutating func contentChanged() -> Bool {
        if isPinned { return true }
        hasUnseen = true
        return false
    }

    /// The pill, or a message sent: back to the bottom and stay there.
    public mutating func pin() {
        isPinned = true
        hasUnseen = false
        distanceFromBottom = 0
    }
}

/// Gathers streamed text so the transcript updates at most about 30 times a second however fast
/// the deltas come. Times are seconds on any monotonic clock.
public struct DeltaCoalescer: Sendable {
    public let interval: Double
    public private(set) var pending = ""
    private var lastFlush: Double?

    public init(interval: Double = 1.0 / 30) {
        self.interval = interval
    }

    /// Adds a delta. Returns text to show now when the interval has passed since the last flush
    /// (or this is the first text), else nil and the caller flushes later (`due`).
    public mutating func add(_ delta: String, now: Double) -> String? {
        pending += delta
        if let last = lastFlush, now - last < interval { return nil }
        return take(now: now)
    }

    /// When the pending text should be shown, if there is any.
    public func due() -> Double? {
        guard !pending.isEmpty else { return nil }
        return (lastFlush ?? 0) + interval
    }

    /// Everything pending, now (before a tool row or the end of the turn, so order is kept).
    public mutating func take(now: Double) -> String? {
        guard !pending.isEmpty else { return nil }
        let out = pending
        pending = ""
        lastFlush = now
        return out
    }
}

/// The one set of answer buttons (`offer_choices`) the chat may be showing, and under which message.
///
/// One at a time: a newer offer replaces an older one. They go, unanswered, when the user sends
/// anything (typed, a suggestion, or a click), starts a new chat or retries; the store calls `clear`.
/// A pick is honoured only while no turn is running and only for a label actually on offer, and what
/// it gives back is the label to send as the user's message, nothing else.
public struct ChoiceSlot: Equatable, Sendable {
    public private(set) var offer: ChoiceOffer?
    /// Whose message they hang under (any stable id; the store uses the message's).
    public private(set) var owner: String?

    public init() {}

    public mutating func show(_ offer: ChoiceOffer, under owner: String) {
        self.offer = offer
        self.owner = owner
    }

    public mutating func clear() {
        offer = nil
        owner = nil
    }

    /// The offer to draw under this message, if it's the one showing.
    public func showing(under owner: String) -> ChoiceOffer? {
        self.owner == owner ? offer : nil
    }

    /// Buttons can be pressed: something's on offer and head office isn't mid-turn.
    public func isEnabled(running: Bool) -> Bool { offer != nil && !running }

    /// A click on `label`. Returns the text to send (the label exactly as offered) and clears the
    /// buttons; nil, changing nothing, while a turn runs or for a label that isn't on offer.
    public mutating func pick(_ label: String, running: Bool) -> String? {
        guard isEnabled(running: running), let chosen = offer?.choices.first(where: { $0 == label }) else { return nil }
        clear()
        return chosen
    }
}

/// A suggested first question for an empty conversation.
public struct ChatSuggestion: Equatable, Sendable, Identifiable {
    public var id: String
    /// What the chip and the transcript show.
    public var title: String
    /// What's sent to head office.
    public var prompt: String

    public init(id: String, title: String, prompt: String) {
        self.id = id
        self.title = title
        self.prompt = prompt
    }
}

public enum ChatSuggestions {
    public struct Bin: Equatable, Sendable {
        public var id: String
        public var name: String
        public var bytes: Int64
        public init(id: String, name: String, bytes: Int64) {
            self.id = id
            self.name = name
            self.bytes = bytes
        }
    }

    public static let reviewPrompt = "Look over what my last scan found and tell me what you'd bin, what I should check, and what to keep. Propose anything you're sure about."

    /// Four to six questions, from the last scan where there is one. `bins` is the scan's bins
    /// (empty before the first scan).
    public static func make(bins: [Bin], limit: Int = 5) -> [ChatSuggestion] {
        let worth: Int64 = 50_000_000
        var out: [ChatSuggestion] = [
            ChatSuggestion(id: "disk", title: "What's eating my disk?",
                           prompt: "What's taking up the most space on my disk? Have a look and tell me what's worth binning."),
        ]
        let real = bins.filter { $0.id != "trash" && $0.id != "dropped" }
        let downloads = real.first { $0.id == "downloads" }
        if let biggest = real.max(by: { $0.bytes < $1.bytes }), biggest.bytes >= worth, biggest.id != "downloads" {
            out.append(ChatSuggestion(id: "bin-\(biggest.id)", title: "What's in my \(biggest.name) bin?",
                                      prompt: "My \"\(biggest.name)\" bin has \(biggest.bytes.bytesString) in it. What is it all, and what would you bin?"))
        }
        if downloads.map({ $0.bytes > 0 }) ?? true {
            out.append(ChatSuggestion(id: "downloads", title: "Is anything in Downloads worth keeping?",
                                      prompt: "Have a look in my Downloads. Is anything there worth keeping, and what can go?"))
        }
        out.append(ChatSuggestion(id: "dev", title: "Find old project leftovers",
                                  prompt: "Find build folders and dependencies left in old projects I haven't touched in a while."))
        out.append(ChatSuggestion(id: "apps", title: "Any apps I deleted that left stuff behind?",
                                  prompt: "Did any apps I've deleted leave things behind in my Library?"))
        if real.reduce(0, { $0 + $1.bytes }) >= worth {
            out.append(ChatSuggestion(id: "review", title: "Look over my scan", prompt: reviewPrompt))
        }
        // Projects first when the scan found builder's rubble.
        if let dev = out.firstIndex(where: { $0.id == "dev" }),
           real.contains(where: { ($0.id == "xcode" || $0.id == "packages") && $0.bytes >= worth }) {
            let item = out.remove(at: dev)
            out.insert(item, at: min(1, out.count))
        }
        return Array(out.prefix(max(4, min(limit, 6))))
    }
}

/// A tool's result made readable: plain facts as label/value pairs, lists as small tables.
/// Never a JSON dump; the raw text is offered separately.
public struct ToolResultSummary: Equatable, Sendable {
    public struct Table: Equatable, Sendable {
        public var title: String
        public var columns: [String]
        public var rows: [[String]]
        /// Rows not shown.
        public var more: Int
    }

    public var facts: [(label: String, value: String)]
    public var tables: [Table]

    public static func == (a: Self, b: Self) -> Bool {
        a.facts.map(\.label) == b.facts.map(\.label) && a.facts.map(\.value) == b.facts.map(\.value) && a.tables == b.tables
    }

    public var isEmpty: Bool { facts.isEmpty && tables.isEmpty }

    /// Keys a person doesn't need: the headline is already the row's title.
    static let hidden: Set<String> = ["headline", "resolved_path", "bytes", "status"]
    /// Columns worth showing, in this order, when a list has them.
    static let preferredColumns = ["name", "path", "size", "kind", "modified", "status", "reason", "why_rejected"]

    public init(_ result: JSONValue?, rowLimit: Int = 8) {
        facts = []
        tables = []
        guard let object = result?.object else {
            if let text = result?.string { facts = [("Result", text)] }
            return
        }
        for key in object.keys.sorted(by: Self.order) where !Self.hidden.contains(key) {
            guard let value = object[key] else { continue }
            switch value {
            case .array(let items) where items.contains(where: { $0.object != nil }):
                let objects = items.compactMap(\.object)
                let keys = Set(objects.flatMap(\.keys)).subtracting(Self.hidden)
                var columns = Self.preferredColumns.filter(keys.contains)
                if columns.isEmpty { columns = keys.sorted().prefix(3).map { $0 } }
                columns = Array(columns.prefix(3))
                let rows = objects.prefix(rowLimit).map { o in columns.map { o[$0].map(Self.text) ?? "" } }
                tables.append(Table(title: Self.label(key), columns: columns.map(Self.label), rows: rows,
                                    more: max(0, objects.count - rowLimit)))
            case .object(let inner):
                for (k, v) in inner.sorted(by: { Self.order($0.key, $1.key) }) where !Self.hidden.contains(k) {
                    facts.append(("\(Self.label(key)) · \(Self.label(k).lowercased())", Self.text(v)))
                }
            default:
                facts.append((Self.label(key), Self.text(value)))
            }
        }
    }

    static func order(_ a: String, _ b: String) -> Bool {
        let first = ["title", "path", "root", "size", "free", "items", "summary", "error"]
        let ia = first.firstIndex(of: a) ?? first.count, ib = first.firstIndex(of: b) ?? first.count
        return ia != ib ? ia < ib : a < b
    }

    /// `stale_days` → "Stale days".
    static func label(_ key: String) -> String {
        key.replacingOccurrences(of: "_", with: " ").capitalizedFirst
    }

    static func text(_ value: JSONValue) -> String {
        switch value {
        case .null: return "—"
        case .bool(let b): return b ? "Yes" : "No"
        case .int(let i): return i.formatted()
        case .double(let d): return d.formatted(.number.precision(.fractionLength(0...2)))
        case .string(let s): return s
        case .array(let a): return a.map(text).joined(separator: ", ")
        case .object: return value.compactString
        }
    }
}

/// Which model head office uses. Stored by its raw value.
public enum HeadOfficeModel: String, Codable, CaseIterable, Sendable {
    case sonnet
    case opus
    case cliDefault

    /// The `--model` alias (checked against Claude Code 2.1.332), or nil for the CLI's own choice.
    public var cliAlias: String? {
        switch self {
        case .sonnet: "sonnet"
        case .opus: "opus"
        case .cliDefault: nil
        }
    }

    public var label: String {
        switch self {
        case .sonnet: "Sonnet (quick)"
        case .opus: "Opus (thorough)"
        case .cliDefault: "Whatever the CLI uses"
        }
    }
}

extension Proposal.Confidence {
    /// Plain words for the card's chip.
    public var label: String {
        switch self {
        case .high: "Sure"
        case .medium: "Fairly sure"
        case .low: "Check first"
        }
    }
}
