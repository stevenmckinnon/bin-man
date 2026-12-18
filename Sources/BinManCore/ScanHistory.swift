import Foundation

/// What one finished scan found, cut down to what's needed to say later what grew: each bin's total
/// and item count, and its biggest items by path and size. Names, sizes and dates only, as recorded
/// by the app from its own scan; nothing head office says ever ends up in here.
public struct ScanSnapshot: Codable, Sendable, Equatable {
    /// Items kept per bin. Enough to name what grew; small enough that a year of looks stays small.
    public static let itemLimit = 40

    public struct Item: Codable, Sendable, Equatable {
        public let path: String
        public let bytes: Int64

        public init(path: String, bytes: Int64) {
            self.path = path
            self.bytes = bytes
        }
    }

    public struct Bin: Codable, Sendable, Equatable {
        public let id: String
        public let totalBytes: Int64
        /// Every item the bin had, not just the ones recorded. When it's no more than `items.count`,
        /// the list is the whole bin, so something missing from it really wasn't there.
        public let itemCount: Int
        /// Biggest first, at most `itemLimit`.
        public let items: [Item]

        public init(id: String, totalBytes: Int64, itemCount: Int, items: [Item]) {
            self.id = id
            self.totalBytes = totalBytes
            self.itemCount = itemCount
            self.items = items
        }

        /// The recorded items are all the bin had.
        var isComplete: Bool { itemCount <= items.count }
    }

    public let takenAt: Date
    /// Free space then. Absent (nil) when it couldn't be read.
    public let freeBytes: Int64?
    public let bins: [Bin]

    public init(takenAt: Date, freeBytes: Int64?, bins: [Bin]) {
        self.takenAt = takenAt
        self.freeBytes = freeBytes
        self.bins = bins
    }

    /// From the same results `LastScanFile` is made from. Hand-picked bins (what was dropped on him,
    /// uninstalls) aren't scans of anything, so they're left out. A bin macOS wouldn't let him read
    /// all of is recorded as it was found: the total is what he could see.
    public init(results: [ScanResult], disk: DiskStats?, takenAt: Date = Date()) {
        self.takenAt = takenAt
        freeBytes = disk?.available
        bins = results.filter { !$0.category.isHandPicked }.map { result in
            let biggest = result.items.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path }
                .prefix(Self.itemLimit)
            return Bin(id: result.category.id, totalBytes: result.totalBytes, itemCount: result.items.count,
                       items: biggest.map { Item(path: $0.path, bytes: $0.bytes) })
        }
    }

    func bin(_ id: String) -> Bin? { bins.first { $0.id == id } }
}

/// The looks round worth keeping, oldest first, so head office can say what changed since last
/// week (or last month) without scanning again. Built only by the app, from scans that finished.
public struct ScanHistory: Sendable, Equatable {
    /// Every day is kept this long.
    public static let dailyDays = 14
    /// Beyond `dailyDays`, one a week is kept this long; anything older goes.
    public static let keptDays = 26 * 7

    /// Oldest first.
    public let snapshots: [ScanSnapshot]

    public init(snapshots: [ScanSnapshot] = []) {
        self.snapshots = snapshots.sorted { $0.takenAt < $1.takenAt }
    }

    /// The history with this look added, then thinned: at most one a local calendar day (a later
    /// look that day replaces an earlier one); every day for `dailyDays`; beyond that the newest of
    /// each ISO week; nothing older than `keptDays`. Ages are counted in calendar days back from the
    /// newest look, so the file stays at roughly 40 snapshots however often he scans.
    public func adding(_ snapshot: ScanSnapshot, calendar: Calendar = .current) -> ScanHistory {
        var byDay: [Date: ScanSnapshot] = [:]
        for s in snapshots + [snapshot] {
            let day = calendar.startOfDay(for: s.takenAt)
            // The later one that day wins; the one being added wins a tie.
            if let held = byDay[day], held.takenAt > s.takenAt { continue }
            byDay[day] = s
        }
        guard let newest = byDay.values.map(\.takenAt).max() else { return self }
        let today = calendar.startOfDay(for: newest)
        var week = Calendar(identifier: .iso8601)
        week.timeZone = calendar.timeZone
        var kept: [ScanSnapshot] = []
        var weekly: [String: ScanSnapshot] = [:]
        for (day, s) in byDay {
            let age = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            if age > Self.keptDays { continue }
            if age < Self.dailyDays {
                kept.append(s)
                continue
            }
            let parts = week.dateComponents([.yearForWeekOfYear, .weekOfYear], from: s.takenAt)
            let key = "\(parts.yearForWeekOfYear ?? 0)-\(parts.weekOfYear ?? 0)"
            if let held = weekly[key], held.takenAt > s.takenAt { continue }
            weekly[key] = s
        }
        return ScanHistory(snapshots: kept + weekly.values)
    }

    /// What changed between the newest look and the newest one at least `since` calendar days older
    /// than it; if none is that old, the oldest, and the answer says how far back it really goes.
    /// Looks dated after `now` (a clock that was wrong) are ignored. Nil with fewer than two looks.
    public func changes(since days: Int, now: Date, calendar: Calendar = .current) -> ScanChanges? {
        let usable = snapshots.filter { $0.takenAt <= now }
        guard usable.count >= 2, let to = usable.last else { return nil }
        let toDay = calendar.startOfDay(for: to.takenAt)
        func age(_ s: ScanSnapshot) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: s.takenAt), to: toDay).day ?? 0
        }
        let older = usable.dropLast()
        let from = older.last { age($0) >= days } ?? usable[0]
        return ScanChanges(from: from, to: to, askedDays: days, comparedDays: age(from))
    }
}

/// The difference between two looks round. Pure: built from two snapshots, nothing else.
public struct ScanChanges: Sendable, Equatable {
    public struct BinChange: Sendable, Equatable {
        public let id: String
        public let was: Int64
        public let now: Int64
        public var change: Int64 { now - was }
    }

    public struct ItemChange: Sendable, Equatable {
        public enum Status: String, Sendable {
            case grown, shrunk, new, gone
        }

        public let path: String
        public let binID: String
        public let was: Int64
        public let now: Int64
        public let status: Status
        public var change: Int64 { now - was }
    }

    public let from: ScanSnapshot
    public let to: ScanSnapshot
    public let askedDays: Int
    /// Calendar days between the two looks. Less than `askedDays` when no look was that old.
    public let comparedDays: Int
    /// Bins recorded in both looks, biggest change first. A bin recorded in only one (a bin added in
    /// a newer Bin Man, or switched on since) isn't compared: its whole size would read as growth.
    public let bins: [BinChange]
    /// Items whose size changed, biggest change first. An item in only one look's top list counts as
    /// new or gone only when the other look's list was the whole bin; otherwise its other size is
    /// unknown and it's left out (the bin total still shows the change).
    public let items: [ItemChange]

    public var reachesBack: Bool { comparedDays >= askedDays }

    /// Free space now less free space then, when both are known.
    public var freeSpaceChange: Int64? {
        guard let was = from.freeBytes, let now = to.freeBytes else { return nil }
        return now - was
    }

    public init(from: ScanSnapshot, to: ScanSnapshot, askedDays: Int, comparedDays: Int) {
        self.from = from
        self.to = to
        self.askedDays = askedDays
        self.comparedDays = comparedDays
        var bins: [BinChange] = []
        var items: [ItemChange] = []
        for now in to.bins {
            guard let was = from.bin(now.id) else { continue }
            bins.append(BinChange(id: now.id, was: was.totalBytes, now: now.totalBytes))
            let before = Dictionary(was.items.map { ($0.path, $0.bytes) }) { a, _ in a }
            let after = Dictionary(now.items.map { ($0.path, $0.bytes) }) { a, _ in a }
            for (path, bytes) in after {
                if let old = before[path] {
                    guard old != bytes else { continue }
                    items.append(ItemChange(path: path, binID: now.id, was: old, now: bytes, status: bytes > old ? .grown : .shrunk))
                } else if was.isComplete {
                    items.append(ItemChange(path: path, binID: now.id, was: 0, now: bytes, status: .new))
                }
            }
            for (path, bytes) in before where after[path] == nil && now.isComplete {
                items.append(ItemChange(path: path, binID: now.id, was: bytes, now: 0, status: .gone))
            }
        }
        self.bins = bins.sorted { abs($0.change) != abs($1.change) ? abs($0.change) > abs($1.change) : $0.id < $1.id }
        self.items = items.sorted { abs($0.change) != abs($1.change) ? abs($0.change) > abs($1.change) : $0.path < $1.path }
    }
}

extension ScanChanges {
    /// How much one bin has grown between the two looks, for a line in the bin itself. Growth only:
    /// a bin that shrank was mostly collected from, and he says that elsewhere.
    public struct Growth: Sendable, Equatable {
        public let binID: String
        public let bytes: Int64
        /// Calendar days between the looks.
        public let days: Int
        /// What grew or turned up, biggest first, at most two.
        public let biggest: [ItemChange]

        /// "Up 3.1 GB in 7 days. Mostly Marquee (+2 GB) and Notes (new, 800 MB)." Plain, like the
        /// rest of the window's own words. `naming`: a better name for a path than its last part
        /// (the app a cache folder belongs to), when the caller has one.
        public func line(naming: (String) -> String? = { _ in nil }) -> String {
            let when = days == 1 ? "since yesterday" : "in \(days) days"
            var text = "Up \(bytes.bytesString) \(when)."
            let named = biggest.map { item -> String in
                let name = naming(item.path) ?? ModelCaches.name(forPath: item.path) ?? AITools.name(forPath: item.path)
                    ?? (item.path as NSString).lastPathComponent
                return item.status == .new ? "\(name) (new, \(item.now.bytesString))" : "\(name) (+\(item.change.bytesString))"
            }
            if !named.isEmpty { text += " Mostly \(named.joined(separator: " and "))." }
            return text
        }
    }

    /// Below this a bin hasn't grown enough to mention.
    public static let growthFloor: Int64 = 100_000_000

    /// Nil when the looks are less than a day apart, the bin wasn't in both, or it grew by less
    /// than `growthFloor`. Items are named only when they account for a good part of it.
    public func growth(ofBin id: String) -> Growth? {
        guard comparedDays >= 1, let bin = bins.first(where: { $0.id == id }), bin.change >= Self.growthFloor else { return nil }
        let biggest = items.filter { $0.binID == id && ($0.status == .grown || $0.status == .new) && $0.change * 5 >= bin.change }
        return Growth(binID: id, bytes: bin.change, days: comparedDays, biggest: Array(biggest.prefix(2)))
    }
}

/// Reads and writes `scan-history.json`.
///
/// File: `~/Library/Application Support/BinMan/scan-history.json`, written atomically.
///
/// Schema version 1:
/// ```
/// { "schemaVersion": 1,
///   "snapshots": [{
///     "takenAt": "2026-12-05T09:00:00Z",
///     "freeBytes": 123,                 // key absent when unknown
///     "bins": [{ "id": "caches", "totalBytes": 123, "itemCount": 40,
///                "items": [{ "path": "/Users/me/Library/Caches/foo", "bytes": 123 }] }]   // biggest 40 only
///   }] }
/// ```
/// Oldest first, thinned by `ScanHistory.adding` (about 40 snapshots at most).
public struct ScanHistoryStore: Sendable {
    public static let fileName = "scan-history.json"
    static let version = 1

    private struct File: Codable {
        let schemaVersion: Int
        let snapshots: [ScanSnapshot]
    }

    /// Nil keeps it in memory only.
    public let fileURL: URL?
    public private(set) var history = ScanHistory()
    /// Set when the file on disk couldn't be read (and, unless read-only, was moved aside).
    public private(set) var loadProblem: String?

    /// `readOnly` never moves an unreadable file aside: for head office's tools, which only look.
    public init(directory: URL? = SupportFiles.defaultDirectory, readOnly: Bool = false) {
        fileURL = directory?.appendingPathComponent(Self.fileName)
        guard let fileURL else { return }
        switch VersionedJSON.read(File.self, from: fileURL, version: Self.version, setAside: !readOnly) {
        case .missing: break
        case .loaded(let file): history = ScanHistory(snapshots: file.snapshots)
        case .setAside(let problem): loadProblem = problem
        }
    }

    public mutating func add(_ snapshot: ScanSnapshot, calendar: Calendar = .current) {
        history = history.adding(snapshot, calendar: calendar)
    }

    public func save() throws {
        guard let fileURL else { return }
        try VersionedJSON.write(File(schemaVersion: Self.version, snapshots: history.snapshots), to: fileURL)
    }
}
