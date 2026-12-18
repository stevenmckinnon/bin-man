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
        /// Part of uninstalling an app: the app itself or one of its leftovers, put out as one
        /// named group ("Uninstall Figma").
        case uninstall(UninstallTag)
    }

    public var id: String { path }
    public let path: String
    /// Size when it was put out.
    public let bytes: Int64
    public let binID: String
    public let sourceID: String
    public let added: Date
    public let origin: Origin
    /// Why the last collection left it here (0.13). Cleared when it goes or is taken in.
    public var lastProblem: CollectProblem?

    public init(path: String, bytes: Int64, binID: String, sourceID: String, added: Date, origin: Origin) {
        self.path = path
        self.bytes = bytes
        self.binID = binID
        self.sourceID = sourceID
        self.added = added
        self.origin = origin
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { ModelCaches.name(forPath: path) ?? AITools.name(forPath: path) ?? url.lastPathComponent }

    public var uninstall: UninstallTag? {
        if case .uninstall(let tag) = origin { tag } else { nil }
    }

    /// Ticked on one of head office's cards.
    public var isFromProposal: Bool {
        if case .proposal = origin { true } else { false }
    }
}

/// What makes a kerb item part of an uninstall, and what collection checks it against again.
public struct UninstallTag: Codable, Sendable, Hashable {
    public enum Role: String, Codable, Sendable {
        case app
        case leftover
    }

    /// The group: one per uninstall (a UUID string).
    public let group: String
    /// The app's name, for "Uninstall Figma".
    public let app: String
    public let bundleID: String
    public let role: Role
    /// The app as approved: collection refuses it if any of it has changed. On a leftover, the app
    /// it goes with (absent from those put out before this was recorded), so its containers are
    /// only ever matched against that same app, wherever it is by then.
    public let approved: ApprovedApp?
    /// The ids and group names whose containers belong to the app (see `LeftoverPolicy`).
    public let owners: [String]
    public let kind: LeftoverKind?
    /// A leftovers-only tidy: the app stays installed (Bin Man couldn't move it). Never called an
    /// uninstall. Absent (false) for an uninstall.
    public let leftoversOnly: Bool?
    /// Where the app is (for its leftovers), so they aren't collected while it's running, or, for an
    /// uninstall, while it's still there. Absent from an uninstall put out before 0.14.4.
    public let appPath: String?
    /// The app's data the user left unticked (role `app` only): said after collection and in Hauls.
    public let leftBehind: [String]?
    public let leftBehindBytes: Int64?

    public init(group: String, app: String, bundleID: String, role: Role, approved: ApprovedApp? = nil,
                owners: [String] = [], kind: LeftoverKind? = nil, leftoversOnly: Bool? = nil, appPath: String? = nil,
                leftBehind: [String]? = nil, leftBehindBytes: Int64? = nil) {
        self.group = group
        self.app = app
        self.bundleID = bundleID
        self.role = role
        self.approved = approved
        self.owners = owners
        self.kind = kind
        self.leftoversOnly = leftoversOnly
        self.appPath = appPath
        self.leftBehind = leftBehind
        self.leftBehindBytes = leftBehindBytes
    }

    public var isLeftoversOnly: Bool { leftoversOnly == true }
    public var title: String { Self.title(app: app, leftoversOnly: isLeftoversOnly) }
    public static func title(app: String, leftoversOnly: Bool) -> String { leftoversOnly ? "Leftovers of \(app)" : "Uninstall \(app)" }
}

/// An uninstall on the kerb: the app and what goes with it.
public struct UninstallGroup: Sendable, Identifiable, Equatable {
    public var id: String { groupID }
    public let groupID: String
    public let app: String
    public let items: [KerbItem]
    public var isLeftoversOnly: Bool { items.first?.uninstall?.isLeftoversOnly == true }
    public var title: String { UninstallTag.title(app: app, leftoversOnly: isLeftoversOnly) }
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var appItem: KerbItem? { items.first { $0.uninstall?.role == .app } }
}

extension KerbItem.Origin: Codable {
    private enum Keys: String, CodingKey { case kind, title, uninstall }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "proposal": self = .proposal(title: try c.decode(String.self, forKey: .title))
        case "dropped": self = .dropped
        case "uninstall": self = .uninstall(try c.decode(UninstallTag.self, forKey: .uninstall))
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
        case .uninstall(let tag):
            try c.encode("uninstall", forKey: .kind)
            try c.encode(tag, forKey: .uninstall)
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
///                                                     // or { "kind": "uninstall", "uninstall": { "group": "UUID",
///                                                     //      "app": "Figma", "bundleID": "com.figma.Desktop",
///                                                     //      "role": "app" | "leftover", "approved": {…}, "owners": […],
///                                                     //      "kind": "caches" } }  (binID "uninstall"; 0.13)
/// An older Bin Man reads an uninstall item as a scan item of a bin it doesn't have, and its
/// validation takes it off the kerb untouched.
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
    /// Every path that's out, and whose bin it's in.
    private var paths: [String: String] = [:]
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

    public func contains(_ url: URL) -> Bool { contains(path: url.path) }
    public func contains(path: String) -> Bool { paths[path] != nil }
    /// Whose it is, if it's out.
    public func binID(ofPath path: String) -> String? { paths[path] }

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
        let path = item.path
        if contains(path: path) { return .alreadyOut }
        if bin.isTrash { return .refused("It's already in the Trash. Empty the Trash to get rid of it.") }
        guard let source = bin.source(id: item.sourceID) else { return .refused("It doesn't belong to that bin.") }
        if case .denied(let why) = source.mayBin(item.url, policy: policy) { return .refused(why) }
        // Allowed isn't enough: it has to be something this user can actually move.
        if let hold = policy.hold(item.url) { return .refused(hold.explanation) }
        if Self.ancestors(of: path).contains(where: contains(path:)) {
            return .refused("Its folder is already on the kerb.")
        }
        if (below[path] ?? 0) > 0 {
            remove(paths: items.filter { PathText.isInside($0.path, path) }.map(\.path))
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
        // An app goes through uninstalling (its own card and checks), never as a file.
        if Self.isInsideApp(resolved) {
            return (.refused("That's an app. Drop it on Bin Man to uninstall it properly."), nil)
        }
        func inside(_ root: String) -> Bool {
            resolved == root || PathText.isInside(resolved, root)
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
                // Nor is "Old projects", which only takes rebuildable folders it found itself.
                if case .oldProjects = source.strategy { continue }
                // Nor "Moved out", whose things only count when he found them himself.
                if case .movedOut = source.strategy { continue }
                // Models are only ever whole ones.
                if case .models(let kind, _) = source.strategy {
                    if let root = PathPolicy.realPath(source.root.path), kind.isWhole(resolved, root: root), root.count > (best?.rootLength ?? -1) {
                        best = (bin, source, root.count)
                    }
                    continue
                }
                // An AI tool's things are only the ones it names: never its settings beside them.
                if case .aiTools(let kind) = source.strategy {
                    if let root = PathPolicy.realPath(source.root.path), kind.isOne(resolved, root: root), root.count > (best?.rootLength ?? -1) {
                        best = (bin, source, root.count)
                    }
                    continue
                }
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

    public mutating func setProblem(_ problem: CollectProblem?, path: String) {
        guard let i = items.firstIndex(where: { $0.path == path }) else { return }
        items[i].lastProblem = problem
    }

    /// Items the last collection couldn't move.
    public var stuck: [KerbItem] { items.filter { $0.lastProblem != nil } }

    @discardableResult
    public mutating func remove(path: String) -> KerbItem? {
        guard paths.removeValue(forKey: path) != nil, let index = items.firstIndex(where: { $0.path == path }) else { return nil }
        uncount(path)
        return items.remove(at: index)
    }

    public mutating func remove<S: Sequence>(paths toRemove: S) where S.Element == String {
        let gone = Set(toRemove).filter { paths[$0] != nil }
        guard !gone.isEmpty else { return }
        for path in gone {
            paths[path] = nil
            uncount(path)
        }
        items.removeAll { gone.contains($0.path) }
    }

    public mutating func removeAll(inBin binID: String) {
        remove(paths: items(inBin: binID).map(\.path))
    }

    public mutating func clear() {
        items = []
        paths = [:]
        below = [:]
    }

    /// Takes off anything that no longer exists, whose bin is gone (or is the Trash), that's on
    /// the keep list, or that `PathPolicy` now refuses. Touches nothing on disk. Returns what came off.
    /// Uninstall items are checked by their own rules: the app by `apps` (refused when nil), its
    /// leftovers by `LeftoverPolicy`.
    @discardableResult
    public mutating func validate(bins: [CleanupCategory], policy: PathPolicy, apps: AppBundlePolicy? = nil) -> [KerbDrop] {
        var drops: [KerbDrop] = []
        // Uninstalls whose app comes off for any reason but being gone: it's still installed, so what
        // goes with it doesn't go without it.
        var stillInstalled = Set<String>()
        for item in items.sorted(by: { ($0.uninstall?.role == .app) && ($1.uninstall?.role != .app) }) {
            let reason: KerbDrop.Reason?
            if !somethingExists(atPath: item.path) {
                reason = .gone
            } else if let hold = policy.hold(item.url) {
                // Put out before Bin Man knew better (0.10 to 0.12 offered root-owned folders).
                reason = .refused(hold.explanation)
            } else if let tag = item.uninstall {
                reason = Self.uninstallProblem(item, tag, policy: policy, apps: apps)
            } else if let bin = bins.first(where: { $0.id == item.binID }), !bin.isTrash, let source = bin.source(id: item.sourceID) {
                if policy.keptEntry(for: item.url) != nil {
                    reason = .kept
                } else if case .denied(let why) = source.mayBin(item.url, policy: policy) {
                    reason = .refused(why)
                } else {
                    reason = nil
                }
            } else {
                reason = .noBin
            }
            if let reason {
                drops.append(KerbDrop(item: item, reason: reason))
                if let tag = item.uninstall, tag.role == .app, reason != .gone { stillInstalled.insert(tag.group) }
            } else if let tag = item.uninstall, tag.role == .leftover, stillInstalled.contains(tag.group) {
                drops.append(KerbDrop(item: item, reason: .refused("\(tag.app) is staying, so its things stay too.")))
            }
        }
        remove(paths: drops.map(\.item.path))
        return drops
    }

    static func uninstallProblem(_ item: KerbItem, _ tag: UninstallTag, policy: PathPolicy,
                                 apps: AppBundlePolicy?) -> KerbDrop.Reason? {
        switch tag.role {
        case .app:
            guard let apps, let approved = tag.approved else { return .refused("Bin Man can't check that app just now.") }
            switch apps.revalidate(approved) {
            case .success: return nil
            case .failure(.gone): return .gone
            case .failure(.kept): return .kept
            case .failure(let refusal): return .refused(refusal.reason)
            }
        case .leftover:
            if policy.keptEntry(for: item.url) != nil { return .kept }
            if case .denied(let why) = LeftoverPolicy.mayBin(item.url, owners: tag.owners, policy: policy) { return .refused(why) }
            return nil
        }
    }

    // MARK: Uninstalling

    /// Uninstall groups on the kerb, in the order they went out.
    public var uninstallGroups: [UninstallGroup] {
        var order: [String] = []
        var byGroup: [String: [KerbItem]] = [:]
        for item in items {
            guard let tag = item.uninstall else { continue }
            if byGroup[tag.group] == nil { order.append(tag.group) }
            byGroup[tag.group, default: []].append(item)
        }
        return order.compactMap { id in
            guard let mine = byGroup[id], let app = mine.first?.uninstall?.app else { return nil }
            // The app first, then its leftovers biggest first.
            let sorted = mine.sorted { a, b in
                if (a.uninstall?.role == .app) != (b.uninstall?.role == .app) { return a.uninstall?.role == .app }
                return a.bytes > b.bytes
            }
            return UninstallGroup(groupID: id, app: app, items: sorted)
        }
    }

    public static let uninstallBinID = "uninstall"
    public static let uninstallAppSource = "uninstall.app"
    public static let uninstallLeftoverSource = "uninstall.leftovers"

    /// Puts an app and the leftovers the user ticked out as one group. The app is checked again
    /// (it must be the same app that was approved); each leftover must pass `LeftoverPolicy` for
    /// this app. Leftovers already on the kerb (or inside something that is) are left as they are.
    /// Returns the outcome and the group's id.
    @discardableResult
    public mutating func putOutUninstall(app approved: ApprovedApp, name: String, appBytes: Int64, leftovers: [Leftover],
                                         owners: [String], leftBehind: [Leftover] = [], apps: AppBundlePolicy, policy: PathPolicy,
                                         group: String = UUID().uuidString, now: Date = Date()) -> (outcome: KerbAddOutcome, group: String?) {
        if contains(path: approved.path) { return (.alreadyOut, nil) }
        switch apps.revalidate(approved) {
        case .failure(let refusal): return (.refused(refusal.reason), nil)
        case .success: break
        }
        insert(KerbItem(path: approved.path, bytes: appBytes, binID: Self.uninstallBinID, sourceID: Self.uninstallAppSource,
                        added: now, origin: .uninstall(UninstallTag(group: group, app: name, bundleID: approved.bundleID,
                                                                    role: .app, approved: approved, owners: owners,
                                                                    leftBehind: leftBehind.isEmpty ? nil : leftBehind.map(\.path),
                                                                    leftBehindBytes: leftBehind.isEmpty ? nil : leftBehind.reduce(0) { $0 + $1.bytes }))))
        insertLeftovers(leftovers, group: group, name: name, bundleID: approved.bundleID, owners: owners, policy: policy,
                        leftoversOnly: nil, appPath: approved.path, approved: approved, now: now)
        return (.added, group)
    }

    /// The leftovers-only tidy of an app Bin Man can't move (it needs an administrator): only the
    /// ticked leftovers, as a group named "Leftovers of …". The app itself never goes out. `app` is
    /// looked at again (`AppBundlePolicy.inspect`): still there, same bundle id, and it really is
    /// one Bin Man can't move (otherwise it should be uninstalled properly).
    @discardableResult
    public mutating func putOutLeftovers(app info: AppBundleInfo, leftovers: [Leftover], owners: [String],
                                         apps: AppBundlePolicy, policy: PathPolicy, group: String = UUID().uuidString,
                                         now: Date = Date()) -> (outcome: KerbAddOutcome, group: String?) {
        let approved: ApprovedApp
        switch apps.inspect(info.url) {
        case .failure(let refusal): return (.refused(refusal.reason), nil)
        case .success(let found):
            guard found.info.bundleID == info.bundleID else { return (.refused(UninstallRefusal.changed.reason), nil) }
            if found.movable { return (.refused("Bin Man can move this app now; uninstall it instead."), nil) }
            approved = ApprovedApp(found.info)
        }
        let before = items.count
        insertLeftovers(leftovers, group: group, name: info.name, bundleID: info.bundleID, owners: owners, policy: policy,
                        leftoversOnly: true, appPath: info.path, approved: approved, now: now)
        return items.count > before ? (.added, group) : (.alreadyOut, nil)
    }

    private mutating func insertLeftovers(_ leftovers: [Leftover], group: String, name: String, bundleID: String,
                                          owners: [String], policy: PathPolicy, leftoversOnly: Bool?, appPath: String?,
                                          approved: ApprovedApp?, now: Date) {
        for leftover in leftovers {
            let url = URL(fileURLWithPath: leftover.path)
            guard !contains(path: leftover.path), !Self.ancestors(of: leftover.path).contains(where: contains(path:)),
                  !KerbStore.isSymlink(leftover.path), leftover.hold == nil, policy.hold(url) == nil,
                  LeftoverPolicy.mayBin(url, owners: owners, policy: policy).isAllowed else { continue }
            if (below[leftover.path] ?? 0) > 0 {
                remove(paths: items.filter { PathText.isInside($0.path, leftover.path) }.map(\.path))
            }
            insert(KerbItem(path: leftover.path, bytes: leftover.bytes, binID: Self.uninstallBinID,
                            sourceID: Self.uninstallLeftoverSource, added: now,
                            origin: .uninstall(UninstallTag(group: group, app: name, bundleID: bundleID,
                                                            role: .leftover, approved: approved, owners: owners, kind: leftover.kind,
                                                            leftoversOnly: leftoversOnly, appPath: appPath))))
        }
    }

    public mutating func removeGroup(_ group: String) {
        remove(paths: items.filter { $0.uninstall?.group == group }.map(\.path))
    }

    static func ancestors(of path: String) -> [String] { PathText.ancestors(of: path) }

    private mutating func uncount(_ path: String) {
        for folder in Self.ancestors(of: path) {
            let n = (below[folder] ?? 0) - 1
            below[folder] = n > 0 ? n : nil
        }
    }

    /// An app bundle, or something inside one: by a path component ending in `.app`.
    public static func isInsideApp(_ path: String) -> Bool {
        PathText.parts(path).contains { $0.lowercased().hasSuffix(".app") }
    }

    static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    private mutating func insert(_ item: KerbItem) {
        guard paths[item.path] == nil else { return }
        paths[item.path] = item.binID
        for folder in Self.ancestors(of: item.path) { below[folder, default: 0] += 1 }
        items.append(item)
    }
}
