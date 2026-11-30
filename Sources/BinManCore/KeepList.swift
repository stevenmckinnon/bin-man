import Foundation

/// Things the user never wants suggested: files or whole folders. A kept folder covers everything
/// inside it. Enforced through `PathPolicy`, so the scanner, the kerb, the collector and Claude's
/// tools all see the same answer.
///
/// Paths are stored resolved (symlinks and `..` gone) and compared case-insensitively, because
/// APFS usually is.
public struct KeepList: Sendable, Equatable {
    public struct Entry: Codable, Sendable, Hashable, Identifiable {
        public var id: String { path }
        public let path: String
        public let added: Date

        public init(path: String, added: Date) {
            self.path = path
            self.added = added
        }

        public var url: URL { URL(fileURLWithPath: path) }
        public var name: String { url.lastPathComponent }
    }

    /// In the order they were added.
    public private(set) var entries: [Entry]
    /// Lowercased paths, for quick lookups.
    private var keys: Set<String>
    /// Every folder above a kept thing, lowercased: "is anything kept in here?" is asked of every
    /// row on the kerb, so it has to be a lookup.
    private var above: Set<String> = []

    public init(entries: [Entry] = []) {
        self.entries = []
        self.keys = []
        for entry in entries where keys.insert(entry.path.lowercased()).inserted {
            self.entries.append(entry)
            noteAbove(entry.path)
        }
    }

    private mutating func noteAbove(_ path: String) {
        for folder in KerbStore.ancestors(of: path.lowercased()) { above.insert(folder) }
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// The canonical form a path is stored and compared in.
    public static func normalize(_ url: URL) -> String {
        var path = PathPolicy.realPath(url.path) ?? url.standardizedFileURL.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// Adds a path. Returns the new entry, or nil if that exact path was already kept.
    @discardableResult
    public mutating func add(_ url: URL, now: Date = Date()) -> Entry? {
        let path = Self.normalize(url)
        guard keys.insert(path.lowercased()).inserted else { return nil }
        let entry = Entry(path: path, added: now)
        entries.append(entry)
        noteAbove(path)
        return entry
    }

    /// Removes an exact entry (as listed in `entries`). Returns whether anything was removed.
    @discardableResult
    public mutating func remove(path: String) -> Bool {
        guard keys.remove(path.lowercased()) != nil else { return false }
        entries.removeAll { $0.path.lowercased() == path.lowercased() }
        above = []
        entries.forEach { noteAbove($0.path) }
        return true
    }

    /// Is this path, or a folder it's inside, on the list? Resolves the path first.
    public func covers(_ url: URL) -> Bool {
        guard !keys.isEmpty else { return false }
        return entry(coveringResolved: Self.normalize(url)) != nil
    }

    /// The entry that covers an already-resolved path, checking the path and each folder above it.
    public func entry(coveringResolved path: String) -> Entry? {
        guard !keys.isEmpty else { return nil }
        var candidate = Substring(path.lowercased())
        while !candidate.isEmpty {
            if keys.contains(String(candidate)) {
                return entries.first { $0.path.lowercased() == candidate }
            }
            guard let slash = candidate.lastIndex(of: "/"), slash != candidate.startIndex else { break }
            candidate = candidate[..<slash]
        }
        return nil
    }

    /// Something kept inside this already-resolved folder: taking the folder would take that too.
    public func entry(insideResolved path: String) -> Entry? {
        let lower = path.lowercased()
        guard above.contains(lower) else { return nil }
        return entries.first { $0.path.lowercased().hasPrefix(lower + "/") }
    }

    /// The entry that rules out taking this already-resolved path: it, a folder above it, or
    /// something inside it is kept.
    public func entry(touchingResolved path: String) -> Entry? {
        entry(coveringResolved: path) ?? entry(insideResolved: path)
    }

    /// Just this exact path, no parents. For walks that already checked the folders above.
    public func containsExactly(resolvedPath path: String) -> Bool {
        !keys.isEmpty && keys.contains(path.lowercased())
    }
}

extension KeepList.Entry {
    /// Is this path the entry or inside it? Compares as given: pass a resolved path (scan results are).
    public func covers(_ url: URL) -> Bool {
        let candidate = url.path.lowercased(), mine = path.lowercased()
        return candidate == mine || candidate.hasPrefix(mine.hasSuffix("/") ? mine : mine + "/")
    }

    /// Is this path the entry, inside it, or a folder holding it? Any of those can't go.
    public func touches(_ url: URL) -> Bool {
        covers(url) || path.lowercased().hasPrefix(url.path.lowercased() + "/")
    }
}

extension ScanResult {
    /// The same result without anything the keep list covers, or that holds something kept. For results saved before something
    /// was kept; a fresh scan already leaves kept things out. Paths are compared as saved (resolved).
    public func leavingOut(_ keep: KeepList) -> ScanResult {
        guard !keep.isEmpty else { return self }
        var copy = self
        copy.items = items.filter { keep.entry(touchingResolved: $0.url.path) == nil }
        return copy
    }
}

/// `keep.json`, next to the kerb.
///
/// Schema version 1:
/// ```
/// { "schemaVersion": 1, "savedAt": "2026-11-27T13:00:00Z",
///   "entries": [{ "path": "/Users/me/Downloads/Keep me", "added": "2026-11-27T12:00:00Z" }] }
/// ```
public struct KeepListStore: Sendable {
    public static let fileName = "keep.json"
    static let version = 1

    private struct File: Codable {
        let schemaVersion: Int
        let savedAt: Date
        let entries: [KeepList.Entry]
    }

    /// Nil keeps it in memory only.
    public let fileURL: URL?
    public var list: KeepList
    /// Set when the file on disk couldn't be read and was moved aside.
    public private(set) var loadProblem: String?

    /// `readOnly` never moves an unreadable file aside: for the `--mcp` process, which only looks.
    public init(directory: URL? = SupportFiles.defaultDirectory, readOnly: Bool = false) {
        fileURL = directory?.appendingPathComponent(Self.fileName)
        list = KeepList()
        guard let fileURL else { return }
        switch VersionedJSON.read(File.self, from: fileURL, version: Self.version, setAside: !readOnly) {
        case .missing: break
        case .loaded(let file): list = KeepList(entries: file.entries)
        case .setAside(let problem): loadProblem = problem
        }
    }

    public func save(now: Date = Date()) throws {
        guard let fileURL else { return }
        try VersionedJSON.write(File(schemaVersion: Self.version, savedAt: now, entries: list.entries), to: fileURL)
    }
}
