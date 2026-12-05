import Foundation

/// What the user has turned down of head office's suggestions, remembered for a while, so he
/// doesn't propose the same folder again after "New chat". A soft memory beside the keep list's
/// hard rule: nothing here is policy. `PathPolicy`, the kerb, the collector and the scanner never
/// look at it, so a turned-down path can still be listed, put out by hand, and proposed if the
/// user asks. It can only make head office quieter, never make anything likelier to be binned.
///
/// Written only by the app, from what the user did (a row left unticked, "Not now", "Take them back
/// in", a put-back, "Ask me again later"). An entry holds a path, a kind and dates, and nothing
/// else: never a proposal's title, summary or reason, which are the model's words, so nothing
/// head office writes can plant a note here.
///
/// Paths are compared as `KeepList` compares them: resolved, and case-insensitively.
public struct Decisions: Sendable, Equatable {
    public enum What: String, Codable, Sendable, CaseIterable {
        /// Left unticked when the rest of a card was put on the kerb.
        case unticked
        /// The card's "Not now".
        case dismissed
        /// Taken back in from the kerb, from a card.
        case takenIn
        /// Put back from a haul, having gone out from a card.
        case putBack
        /// "Not now, ask me again later" on a row.
        case later

        /// For Settings: what happened, in plain words.
        public var plainWords: String {
            switch self {
            case .unticked: "Left unticked on a suggestion"
            case .dismissed: "Set aside with Not now"
            case .takenIn: "Taken back in from the kerb"
            case .putBack: "Put back from a haul"
            case .later: "Ask again later"
            }
        }
    }

    public struct Entry: Codable, Sendable, Hashable, Identifiable {
        public var id: String { path }
        public let path: String
        public let what: What
        public let at: Date
        /// Only for `later`: when he may ask again.
        public let until: Date?

        public init(path: String, what: What, at: Date, until: Date? = nil) {
            self.path = path
            self.what = what
            self.at = at
            self.until = until
        }

        /// When it stops counting. A no isn't for ever (that's what the keep list is for).
        public var lapses: Date { until ?? at.addingTimeInterval(Double(Decisions.rememberedDays) * 86_400) }
        public func isLive(at now: Date) -> Bool { now < lapses }

        public var url: URL { URL(fileURLWithPath: path) }
        public var name: String { url.lastPathComponent }
    }

    /// How long a no is remembered.
    public static let rememberedDays = 180
    /// How long "ask me again later" lasts.
    public static let laterDays = 90
    /// Entries kept at most; the oldest go first.
    public static let limit = 500

    /// Oldest first.
    public private(set) var entries: [Entry] = []
    /// By lowercased path, for the lookups every tool row makes.
    private var byKey: [String: Entry] = [:]

    /// Duplicates collapse to the newest; lapsed entries and any over the limit are dropped.
    public init(entries: [Entry] = [], now: Date = Date()) {
        for entry in entries {
            let key = entry.path.lowercased()
            if let had = byKey[key], had.at > entry.at { continue }
            byKey[key] = entry
        }
        self.entries = byKey.values.sorted(by: Self.order)
        prune(now: now)
    }

    private static func order(_ a: Entry, _ b: Entry) -> Bool { a.at != b.at ? a.at < b.at : a.path < b.path }

    public var isEmpty: Bool { entries.isEmpty }

    /// The entries that still count.
    public func live(now: Date) -> [Entry] { entries.filter { $0.isLive(at: now) } }

    // MARK: Changing

    /// Records a decision about an already-resolved path, replacing any entry for that path.
    @discardableResult
    public mutating func record(_ what: What, resolvedPath raw: String, now: Date) -> Entry {
        var path = raw
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let until = what == .later ? now.addingTimeInterval(Double(Self.laterDays) * 86_400) : nil
        let entry = Entry(path: path, what: what, at: now, until: until)
        forget(path: path)
        byKey[path.lowercased()] = entry
        entries.append(entry)
        entries.sort(by: Self.order)
        prune(now: now)
        return entry
    }

    /// Resolves the path first, the way the keep list does.
    @discardableResult
    public mutating func record(_ what: What, _ url: URL, now: Date) -> Entry {
        record(what, resolvedPath: KeepList.normalize(url), now: now)
    }

    /// Forgets the entry for exactly this path. Returns whether there was one.
    @discardableResult
    public mutating func forget(path: String) -> Bool {
        let key = path.lowercased()
        guard byKey.removeValue(forKey: key) != nil else { return false }
        entries.removeAll { $0.path.lowercased() == key }
        return true
    }

    /// Forgets this path and everything inside it: for something just kept, which covers all of that.
    @discardableResult
    public mutating func forget(coveredBy path: String) -> Bool {
        let folder = path.lowercased()
        let gone = entries.filter { let p = $0.path.lowercased(); return p == folder || PathText.isInside(p, folder) }
        gone.forEach { forget(path: $0.path) }
        return !gone.isEmpty
    }

    public mutating func forgetAll() {
        entries = []
        byKey = [:]
    }

    /// Drops what has lapsed, then the oldest over the limit.
    public mutating func prune(now: Date) {
        let lapsed = entries.filter { !$0.isLive(at: now) }
        lapsed.forEach { byKey.removeValue(forKey: $0.path.lowercased()) }
        if !lapsed.isEmpty { entries.removeAll { !$0.isLive(at: now) } }
        while entries.count > Self.limit {
            byKey.removeValue(forKey: entries.removeFirst().path.lowercased())
        }
    }

    // MARK: Asking

    /// The live entry for exactly this path.
    public func exact(_ path: String, now: Date) -> Entry? {
        byKey[path.lowercased()].flatMap { $0.isLive(at: now) ? $0 : nil }
    }

    /// The live entry that speaks for an already-resolved path: its own, or a folder's it's inside
    /// (a no to a folder covers what's in it). Never the other way round: a no to something inside a
    /// folder says nothing about the folder.
    public func standing(ofResolved path: String, now: Date) -> Entry? {
        guard !byKey.isEmpty else { return nil }
        var candidate = Substring(path.lowercased())
        while candidate.count > 1, candidate.hasSuffix("/") { candidate.removeLast() }
        while !candidate.isEmpty {
            if let entry = byKey[String(candidate)], entry.isLive(at: now) { return entry }
            guard let slash = candidate.utf8.lastIndex(of: UInt8(ascii: "/")), slash != candidate.startIndex else { break }
            candidate = candidate[..<slash]
        }
        return nil
    }
}

// MARK: - What a card's buttons mean

/// A proposal card's paths as they stand when the user acts on it. Only paths: the card's title,
/// summary and reasons are head office's words and are never given to `Decisions`.
public struct CardPaths: Sendable, Equatable {
    /// Every item that passed the checks, as the tool resolved it.
    public var accepted: [String]
    public var ticked: Set<String>
    /// Put on the keep list from the card.
    public var kept: Set<String>
    /// Not a verdict either way: already on the kerb (or under a folder that is), or collected.
    public var settled: Set<String>

    public init(accepted: [String], ticked: Set<String> = [], kept: Set<String> = [], settled: Set<String> = []) {
        self.accepted = accepted
        self.ticked = ticked
        self.kept = kept
        self.settled = settled
    }

    /// What the user could have said yes to and didn't decide otherwise.
    var open: [String] { accepted.filter { !kept.contains($0) && !settled.contains($0) } }
}

/// The app's calls, one per thing the user did: the logic that decides what's remembered lives
/// here, where it's tested, and the chat only calls it.
extension Decisions {
    /// "Put on the kerb". What went out is a yes, so anything remembered about it goes. Only when
    /// something did go out, what was left unticked is a no. A "later" already on a row stands: it
    /// says more than an untick does.
    public mutating func cardPutOut(_ card: CardPaths, wentOut: [String], now: Date) {
        guard !wentOut.isEmpty else { return }
        wentOut.forEach { forget(path: $0) }
        let out = Set(wentOut.map { $0.lowercased() })
        for path in card.open where !card.ticked.contains(path) && !out.contains(path.lowercased()) && !isLater(path, now: now) {
            record(.unticked, resolvedPath: path, now: now)
        }
    }

    /// The card's "Not now": everything on it that was still open.
    public mutating func cardSetAside(_ card: CardPaths, now: Date) {
        for path in card.open where !isLater(path, now: now) {
            record(.dismissed, resolvedPath: path, now: now)
        }
    }

    /// "Show again" on a set-aside card takes the "Not now" back, and only that.
    public mutating func cardShownAgain(_ card: CardPaths) {
        for path in card.accepted where byKey[path.lowercased()]?.what == .dismissed { forget(path: path) }
    }

    /// "Take them back in": what was out.
    public mutating func tookIn(_ paths: [String], now: Date) {
        paths.forEach { record(.takenIn, resolvedPath: $0, now: now) }
    }

    /// Put back from a haul. The caller passes only what went out from a card: putting back a bin's
    /// own things says nothing about head office's suggestions.
    public mutating func putBack(_ paths: [String], now: Date) {
        paths.forEach { record(.putBack, resolvedPath: $0, now: now) }
    }

    /// "Not now, ask me again later" on a row.
    @discardableResult
    public mutating func askLater(_ path: String, now: Date) -> Entry {
        record(.later, resolvedPath: path, now: now)
    }

    private func isLater(_ path: String, now: Date) -> Bool { exact(path, now: now)?.what == .later }
}

// MARK: - The file

/// `decisions.json`, next to the keep list.
///
/// Schema version 1:
/// ```
/// { "schemaVersion": 1,
///   "entries": [{ "path": "/Users/me/Archive/2019", "what": "unticked", "at": "2026-12-05T09:00:00Z",
///                 "until": "2027-03-05T09:00:00Z" }] }      // "until" only for "later"
/// ```
/// `what` is one of `unticked`, `dismissed`, `takenIn`, `putBack`, `later`.
public struct DecisionsStore: Sendable {
    public static let fileName = "decisions.json"
    static let version = 1

    struct File: Codable {
        let schemaVersion: Int
        let entries: [Decisions.Entry]
    }

    /// Nil keeps it in memory only.
    public let fileURL: URL?
    public var decisions: Decisions
    /// Set when the file on disk couldn't be read (and, unless read-only, was moved aside).
    public private(set) var loadProblem: String?

    /// `readOnly` never moves an unreadable file aside: for head office's tools, which only look.
    /// Lapsed entries are dropped as it loads.
    public init(directory: URL? = SupportFiles.defaultDirectory, readOnly: Bool = false, now: Date = Date()) {
        fileURL = directory?.appendingPathComponent(Self.fileName)
        decisions = Decisions(now: now)
        guard let fileURL else { return }
        switch VersionedJSON.read(File.self, from: fileURL, version: Self.version, setAside: !readOnly) {
        case .missing: break
        case .loaded(let file): decisions = Decisions(entries: file.entries, now: now)
        case .setAside(let problem): loadProblem = problem
        }
    }

    public func save() throws {
        guard let fileURL else { return }
        try VersionedJSON.write(File(schemaVersion: Self.version, entries: decisions.entries), to: fileURL)
    }
}
