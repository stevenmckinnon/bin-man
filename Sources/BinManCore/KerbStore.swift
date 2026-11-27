import Foundation

/// One thing put out on the kerb. Nothing about it has changed on disk: this is a note of intent.
public struct KerbItem: Codable, Sendable, Hashable, Identifiable {
    /// How it got onto the kerb.
    public enum Origin: Sendable, Hashable {
        case scan
        /// Ticked on one of head office's proposals.
        case proposal(title: String)
        /// Dragged onto Bin Man from Finder.
        case dropped
    }

    public var id: String { path }
    public let path: String
    /// Size when it was put out.
    public let bytes: Int64
    public let binID: String
    public let sourceID: String
    public let added: Date
    public let origin: Origin

    public init(path: String, bytes: Int64, binID: String, sourceID: String, added: Date, origin: Origin) {
        self.path = path
        self.bytes = bytes
        self.binID = binID
        self.sourceID = sourceID
        self.added = added
        self.origin = origin
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { url.lastPathComponent }
}

extension KerbItem.Origin: Codable {
    private enum Keys: String, CodingKey { case kind, title }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "proposal": self = .proposal(title: try c.decode(String.self, forKey: .title))
        case "dropped": self = .dropped
        default: self = .scan
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .scan:
            try c.encode("scan", forKey: .kind)
        case .proposal(let title):
            try c.encode("proposal", forKey: .kind)
            try c.encode(title, forKey: .title)
        case .dropped:
            try c.encode("dropped", forKey: .kind)
        }
    }
}

/// Something that came off the kerb during validation, and why.
public struct KerbDrop: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// It isn't there any more (binned elsewhere, moved, renamed).
        case gone
        /// It's on the keep list now.
        case kept
        /// Its bin no longer exists, or it's in the Trash bin.
        case noBin
        /// `PathPolicy` won't allow it any more.
        case refused(String)

        public var explanation: String {
            switch self {
            case .gone: "It isn't there any more."
            case .kept: "You asked Bin Man to keep it."
            case .noBin: "It doesn't belong to any bin now."
            case .refused(let why): why
            }
        }
    }

    public let item: KerbItem
    public let reason: Reason
}

public enum KerbAddOutcome: Sendable, Equatable {
    case added
    case alreadyOut
    case refused(String)

    public var added: Bool { self == .added }
}

/// The staging area. Ticking an item puts it here; collection takes everything here to the Trash.
///
/// Persisted at `~/Library/Application Support/BinMan/kerb.json`, written atomically.
///
/// Schema version 1:
/// ```
/// { "schemaVersion": 1, "savedAt": "2026-11-27T13:00:00Z",
///   "items": [{ "path": "/Users/me/Library/Caches/foo", "bytes": 1234,
///               "binID": "caches", "sourceID": "caches.library",
///               "added": "2026-11-27T12:00:00Z",
///               "origin": { "kind": "scan" } }] }     // or { "kind": "proposal", "title": "…" }
///                                                     // or { "kind": "dropped" } (binID "dropped" unless a bin looks there)
/// ```
public struct KerbStore: Sendable {
    public static let fileName = "kerb.json"
    static let version = 1

    private struct File: Codable {
        let schemaVersion: Int
        let savedAt: Date
        let items: [KerbItem]
    }

    /// Nil keeps it in memory only.
    public let fileURL: URL?
    /// In the order they were put out.
    public private(set) var items: [KerbItem] = []
    private var paths: Set<String> = []
    /// How many items sit under each folder, so "is its folder out?" and "is anything inside it
    /// out?" are lookups, not a walk of the whole kerb (put-all-out on 50,000 rows was minutes).
    private var below: [String: Int] = [:]
    /// Set when the file on disk couldn't be read and was moved aside.
    public private(set) var loadProblem: String?

    /// Loads what was on the kerb last time. Call `validate` afterwards. `readOnly` never moves an
    /// unreadable file aside: for the `--mcp` process, which only looks.
    public init(directory: URL? = SupportFiles.defaultDirectory, readOnly: Bool = false) {
        fileURL = directory?.appendingPathComponent(Self.fileName)
        guard let fileURL else { return }
        switch VersionedJSON.read(File.self, from: fileURL, version: Self.version, setAside: !readOnly) {
        case .missing: break
        case .loaded(let file): file.items.forEach { insert($0) }
        case .setAside(let problem): loadProblem = problem
        }
    }

    /// An in-memory kerb with these items, unchecked. For previews and rendering.
    public init(items: [KerbItem]) {
        fileURL = nil
        items.forEach { insert($0) }
    }

    public func save(now: Date = Date()) throws {
        guard let fileURL else { return }
        try VersionedJSON.write(File(schemaVersion: Self.version, savedAt: now, items: items), to: fileURL)
    }

    // MARK: Questions

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    public func contains(_ url: URL) -> Bool { paths.contains(url.path) }
    public func contains(path: String) -> Bool { paths.contains(path) }

    public func items(inBin binID: String) -> [KerbItem] { items.filter { $0.binID == binID } }

    public var bytesByBin: [String: Int64] {
        items.reduce(into: [:]) { $0[$1.binID, default: 0] += $1.bytes }
    }

    public var countByBin: [String: Int] {
        items.reduce(into: [:]) { $0[$1.binID, default: 0] += 1 }
    }

    // MARK: Changes

    /// Puts a scanned item out. Refuses things in the Trash bin (emptying the skip is separate),
    /// things on the keep list, and anything `PathPolicy` won't let be binned.
    /// If its folder is already out, it's covered; if things inside it are out, it replaces them.
    @discardableResult
    public mutating func add(_ item: ScanItem, bin: CleanupCategory, origin: KerbItem.Origin = .scan,
                             policy: PathPolicy, now: Date = Date()) -> KerbAddOutcome {
        let path = item.url.path
        if paths.contains(path) { return .alreadyOut }
        if bin.isTrash { return .refused("It's already in the Trash. Empty the Trash to get rid of it.") }
        guard bin.source(id: item.sourceID) != nil else { return .refused("It doesn't belong to that bin.") }
        if case .denied(let why) = policy.mayBin(item.url) { return .refused(why) }
        if Self.ancestors(of: path).contains(where: paths.contains) {
            return .refused("Its folder is already on the kerb.")
        }
        if (below[path] ?? 0) > 0 {
            remove(paths: items.filter { $0.path.hasPrefix(path + "/") }.map(\.path))
        }
        insert(KerbItem(path: path, bytes: item.bytes, binID: bin.id, sourceID: item.sourceID, added: now, origin: origin))
        return .added
    }

    /// Puts out something dragged onto Bin Man. It joins the bin whose folder it's in (the most
    /// specific one, so Homebrew's cache goes to Packages, not Caches), or the dropped-on-me bin
    /// when no bin looks there. Everything `add` refuses is refused here too, plus anything in
    /// the Trash. `bins` must include `CleanupCategory.dropped` for things outside every bin.
    /// Returns the outcome and the bin it went in (nil when refused).
    @discardableResult
    /// Head office's proposals are filed the same way, with their own `origin`.
    public mutating func drop(_ url: URL, bytes: Int64, bins: [CleanupCategory], policy: PathPolicy,
                              origin: KerbItem.Origin = .dropped,
                              now: Date = Date()) -> (outcome: KerbAddOutcome, binID: String?) {
        guard let resolved = PathPolicy.realPath(url.path) else { return (.refused("It isn't there any more."), nil) }
        // A link dropped on him (or proposed) means the link, not what it points at; binning the
        // target would delete something nobody picked.
        if Self.isSymlink(url.path) {
            return (.refused("That's a link. Bin Man bins the real thing, never what a link points at."), nil)
        }
        // A proposal carries the path head office's tools checked, already resolved. If it now
        // resolves somewhere else, a folder on the way has been swapped since: refuse.
        if case .proposal = origin, !PathPolicy.samePath(resolved, url.standardizedFileURL.path) {
            return (.refused("It's changed since head office looked at it."), nil)
        }
        func inside(_ root: String) -> Bool {
            resolved == root || resolved.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
        let trashRoots = [policy.home.appendingPathComponent(".Trash").path]
            + bins.filter(\.isTrash).flatMap(\.sources).map { PathPolicy.realPath($0.root.path) ?? $0.root.path }
        if trashRoots.contains(where: inside) {
            return (.refused("It's already in the Trash. Empty the Trash to get rid of it."), nil)
        }

        // The most specific scanned folder it's inside. A folder's own root only counts for bins
        // that bin the whole folder.
        var best: (bin: CleanupCategory, source: CleanupSource, rootLength: Int)?
        for bin in bins where !bin.isTrash && !bin.isHandPicked {
            for source in bin.sources {
                // "Big old files" looks in whole folders (Desktop, Documents) for a narrow kind of
                // thing; a small new file dropped from the Desktop isn't one, so it isn't filed there.
                if case .largeOldFiles = source.strategy { continue }
                guard let root = PathPolicy.realPath(source.root.path) else { continue }
                let matches = resolved == root ? source.strategy == .wholeFolder : inside(root)
                if matches, root.count > (best?.rootLength ?? -1) { best = (bin, source, root.count) }
            }
        }
        let item: ScanItem
        let bin: CleanupCategory
        if let best {
            bin = best.bin
            item = ScanItem(url: URL(fileURLWithPath: resolved), bytes: bytes, modified: nil, sourceID: best.source.id)
        } else if let dropped = bins.first(where: \.isHandPicked), let source = dropped.sources.first {
            bin = dropped
            item = ScanItem(url: URL(fileURLWithPath: resolved), bytes: bytes, modified: nil, sourceID: source.id)
        } else {
            return (.refused("There's nowhere on the kerb for it."), nil)
        }
        let outcome = add(item, bin: bin, origin: origin, policy: policy, now: now)
        if case .refused = outcome { return (outcome, nil) }
        return (outcome, bin.id)
    }

    @discardableResult
    public mutating func remove(path: String) -> KerbItem? {
        guard paths.remove(path) != nil, let index = items.firstIndex(where: { $0.path == path }) else { return nil }
        uncount(path)
        return items.remove(at: index)
    }

    public mutating func remove<S: Sequence>(paths toRemove: S) where S.Element == String {
        let gone = Set(toRemove).intersection(paths)
        guard !gone.isEmpty else { return }
        paths.subtract(gone)
        for path in gone { uncount(path) }
        items.removeAll { gone.contains($0.path) }
    }

    public mutating func removeAll(inBin binID: String) {
        remove(paths: items(inBin: binID).map(\.path))
    }

    public mutating func clear() {
        items = []
        paths = []
        below = [:]
    }

    /// Takes off anything that no longer exists, whose bin is gone (or is the Trash), that's on
    /// the keep list, or that `PathPolicy` now refuses. Touches nothing on disk. Returns what came off.
    @discardableResult
    public mutating func validate(bins: [CleanupCategory], policy: PathPolicy) -> [KerbDrop] {
        var drops: [KerbDrop] = []
        for item in items {
            let reason: KerbDrop.Reason?
            if !somethingExists(atPath: item.path) {
                reason = .gone
            } else if let bin = bins.first(where: { $0.id == item.binID }), !bin.isTrash, bin.source(id: item.sourceID) != nil {
                if policy.keptEntry(for: item.url) != nil {
                    reason = .kept
                } else if case .denied(let why) = policy.mayBin(item.url) {
                    reason = .refused(why)
                } else {
                    reason = nil
                }
            } else {
                reason = .noBin
            }
            if let reason { drops.append(KerbDrop(item: item, reason: reason)) }
        }
        remove(paths: drops.map(\.item.path))
        return drops
    }

    /// "/a/b/c" → ["/a/b", "/a"].
    static func ancestors(of path: String) -> [String] {
        var out: [String] = []
        var current = Substring(path)
        while let slash = current.lastIndex(of: "/"), slash != current.startIndex {
            current = current[..<slash]
            out.append(String(current))
        }
        return out
    }

    private mutating func uncount(_ path: String) {
        for folder in Self.ancestors(of: path) {
            let n = (below[folder] ?? 0) - 1
            below[folder] = n > 0 ? n : nil
        }
    }

    static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    private mutating func insert(_ item: KerbItem) {
        guard paths.insert(item.path).inserted else { return }
        for folder in Self.ancestors(of: item.path) { below[folder, default: 0] += 1 }
        items.append(item)
    }
}
