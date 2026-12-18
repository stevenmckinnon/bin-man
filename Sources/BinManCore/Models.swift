import Foundation

/// How confident the Bin Man is that something can go in the bin.
public enum Safety: String, Sendable, CaseIterable, Codable {
    case safe      // Rebuilt automatically, binning it costs nothing
    case review    // Probably fine, but it's your stuff, so take a look first
    case caution   // Only if you really know what it is

    public var label: String {
        switch self {
        case .safe: "Safe to bin"
        case .review: "Have a look first"
        case .caution: "Careful"
        }
    }
}

/// One folder a bin draws from, and how to pick things out of it.
public struct CleanupSource: Identifiable, Sendable, Hashable {
    public enum Strategy: Sendable, Hashable {
        /// Every child of the root is an item, measured recursively.
        case children
        /// Children not modified (or added) for at least this many days.
        case childrenOlderThan(days: Int)
        /// Files anywhere under the root that are big and stale. Never descends into packages.
        case largeOldFiles(minBytes: Int64, olderThanDays: Int)
        /// The root folder itself is one item. For caches whose insides mean nothing to a person.
        case wholeFolder
        /// Never scanned. Things arrive by being dragged onto Bin Man; the root only says where
        /// they're allowed to come from.
        case handPicked
        /// Build and dependency folders that can be made again, inside projects under the root
        /// that nobody has worked on for this long (`ProjectFinder`).
        case oldProjects(olderThanDays: Int)
        /// What removed apps left in one place in ~/Library (`MovedOutFinder`).
        case movedOut(AppLeftovers.Place)
        /// Downloaded AI models at least this big, each whole (`ModelCaches`).
        case models(ModelCaches.Kind, minBytes: Int64)
        /// What AI coding tools would fetch or make again: old builds, editors' caches (`AITools`).
        case aiTools(AITools.Kind)
    }

    public let id: String
    public let name: String
    public let root: URL
    public let strategy: Strategy
    /// Skip children whose name starts with any of these.
    public let excludedPrefixes: [String]

    public init(id: String, name: String, root: URL, strategy: Strategy = .children, excludedPrefixes: [String] = []) {
        self.id = id
        self.name = name
        self.root = root.standardizedFileURL
        self.strategy = strategy
        self.excludedPrefixes = excludedPrefixes
    }
}

/// A bin on the street: a group of places that hold the same sort of rubbish.
public struct CleanupCategory: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    /// Fits under a bin on the street.
    public let shortName: String
    public let detail: String
    /// The Bin Man's own take on this bin.
    public let quip: String
    public let symbol: String
    public let safety: Safety
    public let sources: [CleanupSource]
    /// Items here are already in the Trash, so "binning" them deletes them for good.
    public let isTrash: Bool

    public init(id: String, name: String, shortName: String, detail: String, quip: String, symbol: String,
                safety: Safety, sources: [CleanupSource], isTrash: Bool = false) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.detail = detail
        self.quip = quip
        self.symbol = symbol
        self.safety = safety
        self.sources = sources
        self.isTrash = isTrash
    }

    public func source(id: String) -> CleanupSource? { sources.first { $0.id == id } }

    /// The bin for things dragged onto Bin Man, which no scan looks for.
    public var isHandPicked: Bool { sources.allSatisfy { $0.strategy == .handPicked } && !sources.isEmpty }
}

public struct ScanItem: Identifiable, Sendable, Hashable {
    /// For things found inside a project (the "Old projects" bin): which project, when it was
    /// last worked on, and why this folder can go.
    public struct ProjectDetail: Sendable, Hashable, Codable {
        public let project: String
        public let lastWorked: Date
        /// Below the project folder: `packages/web/node_modules`.
        public let relative: String
        /// "npm packages. `npm install` brings them back."
        public let reason: String

        public init(project: String, lastWorked: Date, relative: String, reason: String) {
            self.project = project
            self.lastWorked = lastWorked
            self.relative = relative
            self.reason = reason
        }

        public var projectName: String { (project as NSString).lastPathComponent }
    }

    /// For what a removed app left (the "Moved out" bin): whose it was and what it is.
    public struct LeftoverDetail: Sendable, Hashable, Codable {
        /// The app's id: items are grouped by it.
        public let app: String
        public let appName: String
        public let kind: LeftoverKind
        /// The app would make it again. Everything else is "its data", ticked one at a time.
        public let rebuildable: Bool

        public init(app: String, appName: String, kind: LeftoverKind, rebuildable: Bool) {
            self.app = app
            self.appName = appName
            self.kind = kind
            self.rebuildable = rebuildable
        }
    }

    public var id: URL { url }
    public let url: URL
    /// `url.path`, worked out once: the kerb goes by path, and asking a URL 50,000 times is slow.
    public let path: String
    public let bytes: Int64
    public let modified: Date?
    /// Which of the bin's sources this came from.
    public let sourceID: String
    public let project: ProjectDetail?
    public let leftover: LeftoverDetail?
    /// A better name than its folder's: "meta-llama/Llama-3" for a downloaded model.
    public var modelName: String? { ModelCaches.name(forPath: url.path) }
    /// Found, but this user can't move it (scans keep these out of `items`, in `held`).
    public let hold: HoldReason?

    public var name: String { modelName ?? AITools.name(forPath: path) ?? url.lastPathComponent }

    public init(url: URL, bytes: Int64, modified: Date?, sourceID: String, project: ProjectDetail? = nil,
                leftover: LeftoverDetail? = nil, hold: HoldReason? = nil) {
        self.url = url
        path = url.path
        self.bytes = bytes
        self.modified = modified
        self.sourceID = sourceID
        self.project = project
        self.leftover = leftover
        self.hold = hold
    }
}

public struct ScanResult: Identifiable, Sendable {
    /// The items from one source, for a section in the detail list.
    public struct Section: Identifiable, Sendable {
        public var id: String { source.id }
        public let source: CleanupSource
        public let items: [ScanItem]
        public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }

    public var id: String { category.id }
    public let category: CleanupCategory
    /// Biggest first.
    public var items: [ScanItem]
    /// Shown when there's nothing to list: why the bin is empty.
    public var note: String?
    /// Sources that exist but couldn't be read (usually missing Full Disk Access).
    public var unreadableSourceIDs: [String]
    public var scannedAt: Date
    /// Found but not offered: this user can't move them (root-owned, locked, or guarded by macOS).
    /// Shown as one quiet line, never ticked, never on the kerb.
    public var held: [ScanItem]

    public init(category: CleanupCategory, items: [ScanItem], note: String? = nil,
                unreadableSourceIDs: [String] = [], scannedAt: Date = Date(), held: [ScanItem] = []) {
        self.category = category
        self.items = items
        self.note = note
        self.unreadableSourceIDs = unreadableSourceIDs
        self.scannedAt = scannedAt
        self.held = held
    }

    public var heldBytes: Int64 { held.reduce(0) { $0 + $1.bytes } }

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    /// Non-empty sources in the bin's own order, each with its items biggest first.
    public var sections: [Section] {
        category.sources.compactMap { source in
            let mine = items.filter { $0.sourceID == source.id }
            return mine.isEmpty ? nil : Section(source: source, items: mine)
        }
    }

    /// For the "Moved out" bin: one group per app, biggest first, the things it would make again
    /// apart from its data and from what macOS guards.
    public struct LeftoverGroup: Identifiable, Sendable {
        public var id: String { app }
        /// The app's bundle id.
        public let app: String
        public let name: String
        public let rebuildable: [ScanItem]
        public let data: [ScanItem]
        /// Shown, never offered.
        public let held: [ScanItem]
        public var items: [ScanItem] { rebuildable + data }
        public var all: [ScanItem] { items + held }
        public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
        public var lastChanged: Date? { all.compactMap(\.modified).max() }
    }

    public var leftoverGroups: [LeftoverGroup] {
        var order: [String] = []
        var byApp: [String: [ScanItem]] = [:]
        for item in items + held {
            guard let app = item.leftover?.app else { continue }
            if byApp[app] == nil { order.append(app) }
            byApp[app, default: []].append(item)
        }
        return order.compactMap { app -> LeftoverGroup? in
            guard let mine = byApp[app], let name = mine.first?.leftover?.appName else { return nil }
            let sorted = mine.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.url.path < $1.url.path }
            let free = sorted.filter { $0.hold == nil }
            return LeftoverGroup(app: app, name: name, rebuildable: free.filter { $0.leftover?.rebuildable == true },
                                 data: free.filter { $0.leftover?.rebuildable != true }, held: sorted.filter { $0.hold != nil })
        }.sorted { $0.totalBytes != $1.totalBytes ? $0.totalBytes > $1.totalBytes : $0.app < $1.app }
    }

    /// What the bin's own checkbox covers: everything ("Select all"), except in "Moved out"
    /// ("Select all crumbs"), where the apps' data is only ever ticked one thing at a time.
    public var putAllItems: [ScanItem] {
        category.id == CleanupCategory.movedOutID ? items.filter { $0.leftover?.rebuildable == true } : items
    }

    /// For the "Old projects" bin: one group per project, biggest first, each with its folders
    /// biggest first.
    public struct ProjectGroup: Identifiable, Sendable {
        public var id: String { path }
        public let path: String
        public let lastWorked: Date
        public let items: [ScanItem]
        public var name: String { (path as NSString).lastPathComponent }
        public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }

    public var projectGroups: [ProjectGroup] {
        var order: [String] = []
        var byProject: [String: [ScanItem]] = [:]
        for item in items {
            guard let project = item.project?.project else { continue }
            if byProject[project] == nil { order.append(project) }
            byProject[project, default: []].append(item)
        }
        return order.compactMap { path -> ProjectGroup? in
            guard let mine = byProject[path], let first = mine.first?.project else { return nil }
            return ProjectGroup(path: path, lastWorked: first.lastWorked, items: mine.sorted { $0.bytes > $1.bytes })
        }.sorted { $0.totalBytes != $1.totalBytes ? $0.totalBytes > $1.totalBytes : $0.path < $1.path }
    }
}

public struct DiskStats: Sendable {
    public let total: Int64
    public let available: Int64
    public var used: Int64 { total - available }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public init(total: Int64, available: Int64) {
        self.total = total
        self.available = available
    }

    public static func current() -> DiskStats? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return DiskStats(total: Int64(total), available: available)
    }
}

extension Int64 {
    public var bytesString: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }

    /// For a size shown on its own as a label: "Empty" rather than the formatter's "Zero KB".
    public var sizeLabel: String { self == 0 ? "Empty" : bytesString }
}

extension CleanupSource {
    /// What this source may bin: `PathPolicy.mayBin`, except for "Moved out", which is stricter about
    /// what counts and has one exception of its own (`MovedOutRules`).
    func mayBin(_ url: URL, policy: PathPolicy) -> PathPolicy.Verdict {
        if case .movedOut = strategy { return MovedOutRules.mayBin(url, policy: policy) }
        return policy.mayBin(url)
    }
}
