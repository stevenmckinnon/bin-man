import Foundation

/// One collection: what went, when, and where in the Trash each thing landed (for put-back).
public struct Haul: Codable, Sendable, Identifiable, Equatable {
    public enum Trigger: String, Codable, Sendable {
        case manual
        case binDay
    }

    /// Part of an uninstall (0.13): which one, and whether this is the app or a leftover.
    public struct Uninstall: Codable, Sendable, Equatable {
        public let group: String
        public let app: String
        public let bundleID: String
        public let role: UninstallTag.Role
        /// A leftovers-only tidy (the app stayed installed). Absent for an uninstall.
        public let leftoversOnly: Bool?
        /// On the app's item: its data the user didn't tick, still in their Library.
        public let leftBehind: [String]?
        public let leftBehindBytes: Int64?

        public init(group: String, app: String, bundleID: String, role: UninstallTag.Role, leftoversOnly: Bool? = nil,
                    leftBehind: [String]? = nil, leftBehindBytes: Int64? = nil) {
            self.group = group
            self.app = app
            self.bundleID = bundleID
            self.role = role
            self.leftoversOnly = leftoversOnly
            self.leftBehind = leftBehind
            self.leftBehindBytes = leftBehindBytes
        }

        public init(_ tag: UninstallTag) {
            self.init(group: tag.group, app: tag.app, bundleID: tag.bundleID, role: tag.role, leftoversOnly: tag.leftoversOnly,
                      leftBehind: tag.leftBehind, leftBehindBytes: tag.leftBehindBytes)
        }

        public var isLeftoversOnly: Bool { leftoversOnly == true }
        public var title: String { UninstallTag.title(app: app, leftoversOnly: isLeftoversOnly) }
    }

    public struct Item: Codable, Sendable, Equatable {
        public let originalPath: String
        public let bytes: Int64
        /// Where the system says it landed in the Trash. Absent when it didn't say.
        public let trashPath: String?
        public let binID: String
        /// Moved back to `originalPath` by put-back.
        public var restored: Bool
        /// Absent unless it was part of an uninstall.
        public let uninstall: Uninstall?
        /// True when it went out from one of head office's proposal cards, so putting it back can be
        /// remembered as a no to that suggestion (`Decisions`). Absent otherwise. Only the fact, never
        /// the card's title: those are the model's words.
        public let fromProposal: Bool?

        public init(originalPath: String, bytes: Int64, trashPath: String?, binID: String, restored: Bool = false,
                    uninstall: Uninstall? = nil, fromProposal: Bool? = nil) {
            self.originalPath = originalPath
            self.bytes = bytes
            self.trashPath = trashPath
            self.binID = binID
            self.restored = restored
            self.uninstall = uninstall
            self.fromProposal = fromProposal
        }

        public var name: String { URL(fileURLWithPath: originalPath).lastPathComponent }
    }

    public enum Restoration: Sendable, Equatable {
        case none
        case partly
        case fully
    }

    /// Something that didn't go in this collection (0.13): only on a partly-failed one.
    public struct Failure: Codable, Sendable, Equatable {
        public let path: String
        public let problem: CollectProblem
        public init(path: String, problem: CollectProblem) {
            self.path = path
            self.problem = problem
        }
    }

    public let id: UUID
    public let date: Date
    public let trigger: Trigger
    public internal(set) var items: [Item]
    /// What stayed on the kerb, and why. Absent when everything went.
    public var failures: [Failure]?

    public init(id: UUID = UUID(), date: Date, trigger: Trigger, items: [Item]) {
        self.id = id
        self.date = date
        self.trigger = trigger
        self.items = items
    }

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var itemCount: Int { items.count }

    /// The uninstalls in this haul: (group id, app name, its items), in the order they appear.
    /// The data an uninstall left behind on purpose (recorded on its app's item).
    public func leftBehind(group: String) -> (paths: [String], bytes: Int64) {
        let app = items.first { $0.uninstall?.group == group && $0.uninstall?.role == .app }?.uninstall
        return (app?.leftBehind ?? [], app?.leftBehindBytes ?? 0)
    }

    public var uninstalls: [(group: String, app: String, items: [Item])] {
        var order: [String] = []
        var byGroup: [String: [Item]] = [:]
        for item in items {
            guard let u = item.uninstall else { continue }
            if byGroup[u.group] == nil { order.append(u.group) }
            byGroup[u.group, default: []].append(item)
        }
        return order.compactMap { id in byGroup[id].flatMap { list in list.first?.uninstall.map { (id, $0.app, list) } } }
    }

    public var restoration: Restoration {
        let restored = items.filter(\.restored).count
        if restored == 0 { return .none }
        return restored == items.count ? .fully : .partly
    }
}

/// Running totals that survive trimming old hauls.
public struct HaulTotals: Codable, Sendable, Equatable {
    public var bytes: Int64
    public var items: Int
    /// Collections that took at least one thing away.
    public var hauls: Int

    public init(bytes: Int64 = 0, items: Int = 0, hauls: Int = 0) {
        self.bytes = bytes
        self.items = items
        self.hauls = hauls
    }
}

/// Something notable that wasn't a collection: the skip emptied, a rummage find dealt with.
/// Kept beside the hauls so the trophy shelf can be worked out from this one file.
public struct HaulEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// Items already in the Trash deleted for good.
        case skipEmptied
        /// A rummage find put out on the kerb.
        case findPutOut
        /// A rummage find kept.
        case findKept
    }

    public let kind: Kind
    public let date: Date
    public let bytes: Int64
    /// A name worth remembering (the find's file name). Never a path.
    public let name: String?

    public init(kind: Kind, date: Date, bytes: Int64 = 0, name: String? = nil) {
        self.kind = kind
        self.date = date
        self.bytes = bytes
        self.name = name
    }
}

/// Every collection, newest last, capped so the file stays small. Lifetime totals are kept
/// separately so trimming never loses them.
///
/// File: `~/Library/Application Support/BinMan/history.json`, written atomically.
///
/// Schema version 1:
/// ```
/// { "schemaVersion": 1, "savedAt": "…",
///   "lifetime": { "bytes": 123, "items": 4, "hauls": 2 },
///   "importedLegacy": true,                // the old UserDefaults tally has been folded in
///   "hauls": [{ "id": "UUID", "date": "…", "trigger": "manual",      // or "binDay"
///               "items": [{ "originalPath": "/Users/me/Library/Caches/foo", "bytes": 123,
///                           "trashPath": "/Users/me/.Trash/foo",     // absent when unknown
///                           "binID": "caches", "restored": false,
///                           "uninstall": { "group": "UUID", "app": "Figma",             // 0.13, only for
///                                          "bundleID": "…", "role": "app" },        // an uninstall
///                           "fromProposal": true }] }],     // only when it went out from a proposal card
///   "events": [{ "kind": "skipEmptied", "date": "…", "bytes": 123 }] }   // optional; added in 0.2
/// ```
public struct HaulHistory: Sendable {
    public static let fileName = "history.json"
    public static let defaultCap = 200
    static let version = 1

    private struct File: Codable {
        let schemaVersion: Int
        let savedAt: Date
        let lifetime: HaulTotals
        let importedLegacy: Bool
        let hauls: [Haul]
        /// Absent in files written before events existed.
        let events: [HaulEvent]?
    }

    public let fileURL: URL?
    public let cap: Int
    /// Oldest first.
    public private(set) var hauls: [Haul] = []
    /// Oldest first, capped like the hauls.
    public private(set) var events: [HaulEvent] = []
    public private(set) var lifetime = HaulTotals()
    public private(set) var importedLegacy = false
    public private(set) var loadProblem: String?

    /// `readOnly` never moves an unreadable file aside: for head office's tools, which only look.
    public init(directory: URL? = SupportFiles.defaultDirectory, cap: Int = HaulHistory.defaultCap, readOnly: Bool = false) {
        self.cap = max(1, cap)
        fileURL = directory?.appendingPathComponent(Self.fileName)
        guard let fileURL else { return }
        switch VersionedJSON.read(File.self, from: fileURL, version: Self.version, setAside: !readOnly) {
        case .missing: break
        case .loaded(let file):
            hauls = file.hauls
            lifetime = file.lifetime
            importedLegacy = file.importedLegacy
            events = file.events ?? []
            trim()
        case .setAside(let problem): loadProblem = problem
        }
    }

    public func save(now: Date = Date()) throws {
        guard let fileURL else { return }
        try VersionedJSON.write(File(schemaVersion: Self.version, savedAt: now, lifetime: lifetime,
                                     importedLegacy: importedLegacy, hauls: hauls, events: events), to: fileURL)
    }

    public var latest: Haul? { hauls.last }

    public func haul(id: UUID) -> Haul? { hauls.first { $0.id == id } }

    /// Adds a haul and counts it in the lifetime totals. Empty hauls are ignored.
    public mutating func record(_ haul: Haul) {
        guard !haul.items.isEmpty else { return }
        hauls.append(haul)
        let counted = haul.items.filter { !$0.restored }
        lifetime.bytes += counted.reduce(0) { $0 + $1.bytes }
        lifetime.items += counted.count
        lifetime.hauls += 1
        trim()
    }

    /// Marks items of a haul as put back. What's been put back no longer counts as hauled.
    public mutating func markRestored(haulID: UUID, originalPaths: Set<String>) {
        guard let h = hauls.firstIndex(where: { $0.id == haulID }) else { return }
        for i in hauls[h].items.indices where !hauls[h].items[i].restored && originalPaths.contains(hauls[h].items[i].originalPath) {
            hauls[h].items[i].restored = true
            lifetime.bytes = max(0, lifetime.bytes - hauls[h].items[i].bytes)
            lifetime.items = max(0, lifetime.items - 1)
        }
    }

    /// Notes something that wasn't a collection (see `HaulEvent`).
    public mutating func note(_ event: HaulEvent) {
        events.append(event)
        trim()
    }

    /// Folds in the tally older versions kept in UserDefaults. Only ever happens once.
    /// Returns whether it did anything.
    @discardableResult
    public mutating func importLegacy(bytes: Int64, rounds: Int) -> Bool {
        guard !importedLegacy else { return false }
        importedLegacy = true
        lifetime.bytes += max(0, bytes)
        lifetime.hauls += max(0, rounds)
        return true
    }

    private mutating func trim() {
        if hauls.count > cap { hauls.removeFirst(hauls.count - cap) }
        if events.count > cap { events.removeFirst(events.count - cap) }
    }
}
