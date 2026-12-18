import Foundation
import Testing
@testable import BinManCore

@Suite struct ScanHistoryTests {
    /// A fixed calendar, so local days and ISO weeks don't depend on where the tests run.
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    /// Saturday 5 December 2026, 09:00 UTC. Whole seconds, so dates survive ISO 8601.
    let base = Date(timeIntervalSince1970: 1_796_461_200)

    func day(_ offset: Int, hour: Int = 0) -> Date {
        base.addingTimeInterval(Double(offset) * 86_400 + Double(hour) * 3_600)
    }

    func snap(_ date: Date, free: Int64? = 100, _ bins: [ScanSnapshot.Bin] = []) -> ScanSnapshot {
        ScanSnapshot(takenAt: date, freeBytes: free, bins: bins)
    }

    func bin(_ id: String, _ items: [(String, Int64)], count: Int? = nil, total: Int64? = nil) -> ScanSnapshot.Bin {
        ScanSnapshot.Bin(id: id, totalBytes: total ?? items.reduce(0) { $0 + $1.1 }, itemCount: count ?? items.count,
                         items: items.map { ScanSnapshot.Item(path: $0.0, bytes: $0.1) })
    }

    // MARK: Building a snapshot

    @Test func aSnapshotKeepsTheBiggestFortyAndLeavesOutHandPickedBins() throws {
        let home = try TempDir()
        let caches = BinManCoreTests.bin("caches", [CleanupSource(id: "c", name: "c", root: home.path("Caches"))])
        let items = (1...50).map { ScanItem(url: home.path("Caches/\($0)"), bytes: Int64($0) * 1_000, modified: nil, sourceID: "c") }
        let dropped = CleanupCategory.dropped(home: home.url)
        let results = [
            ScanResult(category: caches, items: items.shuffled()),
            ScanResult(category: dropped, items: [ScanItem(url: home.path("x"), bytes: 9, modified: nil, sourceID: dropped.sources[0].id)]),
        ]
        let s = ScanSnapshot(results: results, disk: DiskStats(total: 1_000, available: 400), takenAt: base)
        #expect(s.bins.map(\.id) == ["caches"])
        let b = try #require(s.bins.first)
        #expect(b.itemCount == 50 && b.items.count == 40)
        #expect(b.items.first?.bytes == 50_000 && b.items.last?.bytes == 11_000)
        #expect(b.totalBytes == (1...50).reduce(0) { $0 + Int64($1) * 1_000 })
        #expect(s.freeBytes == 400)
        #expect(ScanSnapshot(results: results, disk: nil).freeBytes == nil)
    }

    // MARK: Retention

    @Test func aLaterLookTheSameDayReplacesTheEarlierOne() {
        var h = ScanHistory()
        h = h.adding(snap(day(0, hour: 1), free: 1), calendar: calendar)
        h = h.adding(snap(day(0, hour: 10), free: 2), calendar: calendar)
        #expect(h.snapshots.map(\.freeBytes) == [2])
        // An earlier one arriving late doesn't push out the later one.
        h = h.adding(snap(day(0, hour: 2), free: 3), calendar: calendar)
        #expect(h.snapshots.map(\.freeBytes) == [2])
        h = h.adding(snap(day(1), free: 4), calendar: calendar)
        #expect(h.snapshots.map(\.freeBytes) == [2, 4])
    }

    @Test func everyDayForTwoWeeksThenOneAWeekThenNothingAfterTwentySixWeeks() {
        var h = ScanHistory()
        for offset in -400...0 { h = h.adding(snap(day(offset)), calendar: calendar) }
        let ages = h.snapshots.map { calendar.dateComponents([.day], from: $0.takenAt, to: base).day ?? -1 }
        // The last fourteen days, every one.
        #expect(Set(ages.filter { $0 < 14 }) == Set(0..<14))
        // Nothing older than 26 weeks.
        #expect(ages.allSatisfy { $0 <= ScanHistory.keptDays })
        // Beyond two weeks, one per ISO week: the newest of each, a Sunday (but for the week cut by the two-week line).
        let older = h.snapshots.filter { (calendar.dateComponents([.day], from: $0.takenAt, to: base).day ?? 0) >= 14 }
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        let weeks = older.map { iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: $0.takenAt) }
        #expect(Set(weeks).count == older.count)
        #expect(older.dropLast().allSatisfy { calendar.component(.weekday, from: $0.takenAt) == 1 })
        // So the file stays small.
        #expect(h.snapshots.count <= 42)
        #expect(h.snapshots.map(\.takenAt) == h.snapshots.map(\.takenAt).sorted())
    }

    @Test func theTwentySixWeekEdge() {
        let edge = ScanHistory(snapshots: [snap(day(-ScanHistory.keptDays))]).adding(snap(day(0)), calendar: calendar)
        #expect(edge.snapshots.count == 2)
        let over = ScanHistory(snapshots: [snap(day(-ScanHistory.keptDays - 1))]).adding(snap(day(0)), calendar: calendar)
        #expect(over.snapshots.count == 1)
        // A week thinned beyond two weeks keeps its newest (Wednesday and Thursday of the same ISO week).
        let week = ScanHistory(snapshots: [snap(day(-17), free: 1), snap(day(-16), free: 2)]).adding(snap(day(0), free: 3), calendar: calendar)
        #expect(week.snapshots.map(\.freeBytes) == [2, 3])
    }

    // MARK: The file

    @Test func roundTripsAndWritesTheDocumentedShape() throws {
        let dir = try TempDir()
        var store = ScanHistoryStore(directory: dir.url)
        #expect(store.history.snapshots.isEmpty && store.loadProblem == nil)
        store.add(snap(day(-1), free: nil, [bin("caches", [("/u/a", 5)], count: 3, total: 9)]), calendar: calendar)
        store.add(snap(day(0), free: 7, []), calendar: calendar)
        try store.save()

        let again = ScanHistoryStore(directory: dir.url)
        #expect(again.history == store.history)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: dir.path("scan-history.json"))) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == 1)
        let snapshots = try #require(json["snapshots"] as? [[String: Any]])
        #expect(snapshots.count == 2)
        #expect(Set(snapshots[0].keys) == ["takenAt", "bins"])   // free space unknown: the key is absent
        #expect(snapshots[1]["freeBytes"] as? Int == 7)
        let b = try #require((snapshots[0]["bins"] as? [[String: Any]])?.first)
        #expect(Set(b.keys) == ["id", "totalBytes", "itemCount", "items"])
        #expect((b["items"] as? [[String: Any]])?.first?.keys.sorted() == ["bytes", "path"])
    }

    @Test func anUnknownVersionIsSetAsideNotOverwritten() throws {
        let dir = try TempDir()
        let file = dir.path("scan-history.json")
        try Data(#"{"schemaVersion": 99, "snapshots": []}"#.utf8).write(to: file)
        // Head office's tools only look: the file stays where it is.
        let looking = ScanHistoryStore(directory: dir.url, readOnly: true)
        #expect(looking.loadProblem != nil && looking.history.snapshots.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))

        let app = ScanHistoryStore(directory: dir.url)
        #expect(app.loadProblem != nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let aside = try FileManager.default.contentsOfDirectory(atPath: dir.url.path).filter { $0.hasPrefix("scan-history.unreadable-") }
        #expect(aside.count == 1)
    }

    // MARK: Comparing

    @Test func comparesBinsAndItems() throws {
        let old = snap(day(-7), free: 1_000, [
            bin("caches", [("/u/grew", 100), ("/u/shrank", 80), ("/u/gone", 50), ("/u/same", 10)]),
            bin("logs", [("/u/log", 5)]),
            bin("retired", [("/u/r", 1)]),
        ])
        let new = snap(day(0), free: 700, [
            bin("caches", [("/u/grew", 400), ("/u/shrank", 20), ("/u/new", 30), ("/u/same", 10)]),
            bin("logs", [("/u/log", 5)]),
            bin("added", [("/u/x", 99)]),
        ])
        let changes = try #require(ScanHistory(snapshots: [old, new]).changes(since: 7, now: day(0), calendar: calendar))
        #expect(changes.comparedDays == 7 && changes.reachesBack)
        #expect(changes.freeSpaceChange == -300)
        // Only bins in both looks; biggest change first.
        #expect(changes.bins.map(\.id) == ["caches", "logs"])
        #expect(changes.bins[0].was == 240 && changes.bins[0].now == 460 && changes.bins[0].change == 220)
        #expect(changes.items.map(\.path) == ["/u/grew", "/u/shrank", "/u/gone", "/u/new"])
        #expect(changes.items.map(\.status) == [.grown, .shrunk, .gone, .new])
        #expect(changes.items.first { $0.status == .gone }?.now == 0)
        #expect(changes.items.first { $0.status == .new }?.was == 0)
    }

    @Test func anItemOutsideAFullTopListIsUnknownNotNewOrGone() throws {
        // Both looks had more than they recorded: an item in only one list may be just below the other's.
        let old = snap(day(-7), [bin("caches", [("/u/a", 100), ("/u/dropped", 90)], count: 60, total: 5_000)])
        let new = snap(day(0), [bin("caches", [("/u/a", 120), ("/u/climbed", 95)], count: 60, total: 5_100)])
        let changes = try #require(ScanHistory(snapshots: [old, new]).changes(since: 7, now: day(0), calendar: calendar))
        #expect(changes.items.map(\.path) == ["/u/a"])
        #expect(changes.bins.first?.change == 100)

        // When the other look's list was the whole bin, missing really means missing.
        let small = snap(day(-7), [bin("caches", [("/u/a", 100)])])
        let full = snap(day(0), [bin("caches", [("/u/a", 100), ("/u/b", 5)], count: 60, total: 999)])
        let more = try #require(ScanHistory(snapshots: [small, full]).changes(since: 7, now: day(0), calendar: calendar))
        #expect(more.items.map(\.path) == ["/u/b"] && more.items.first?.status == .new)
        let less = try #require(ScanHistory(snapshots: [full.moved(to: day(-7)), small.moved(to: day(0))])
            .changes(since: 7, now: day(0), calendar: calendar))
        #expect(less.items.map(\.path) == ["/u/b"] && less.items.first?.status == .gone)
    }

    @Test func picksTheNewestLookOldEnoughOrSaysHowFarBackItGoes() throws {
        let h = ScanHistory(snapshots: [snap(day(-30), free: 1), snap(day(-9), free: 2), snap(day(-6), free: 3), snap(day(0), free: 4)])
        #expect(h.changes(since: 7, now: day(0), calendar: calendar)?.from.freeBytes == 2)
        #expect(h.changes(since: 1, now: day(0), calendar: calendar)?.from.freeBytes == 3)
        let far = try #require(h.changes(since: 90, now: day(0), calendar: calendar))
        #expect(far.from.freeBytes == 1 && far.comparedDays == 30 && !far.reachesBack && far.askedDays == 90)
        // A look dated after now (the clock was wrong) is left out.
        #expect(h.changes(since: 1, now: day(-1), calendar: calendar)?.to.freeBytes == 3)
        #expect(ScanHistory(snapshots: [snap(day(0))]).changes(since: 7, now: day(0), calendar: calendar) == nil)
        #expect(ScanHistory().changes(since: 7, now: day(0), calendar: calendar) == nil)
    }

    // MARK: A bin's own line

    @Test func aBinSaysHowMuchItGrewAndWhatMostly() {
        let gb: Int64 = 1_000_000_000
        let was = snap(day(0), [bin("xcode", [("/u/DerivedData/Marquee", 1 * gb), ("/u/DerivedData/Old", 1 * gb)]),
                                bin("logs", [("/u/Logs/a", 50_000_000)]), bin("caches", [("/u/Caches/a", 2 * gb)])])
        let now = snap(day(7), [bin("xcode", [("/u/DerivedData/Marquee", 3 * gb), ("/u/DerivedData/Old", 1 * gb), ("/u/DerivedData/Notes", 800_000_000),
                                              ("/u/DerivedData/tiny", 10_000_000)]),
                                bin("logs", [("/u/Logs/a", 90_000_000)]), bin("caches", [("/u/Caches/a", 1 * gb)]),
                                bin("aitools", [("/u/x", 5 * gb)])])
        let changes = ScanChanges(from: was, to: now, askedDays: 7, comparedDays: 7)
        let growth = changes.growth(ofBin: "xcode")
        #expect(growth?.bytes == 2_810_000_000 && growth?.days == 7)
        #expect(growth?.biggest.map(\.path) == ["/u/DerivedData/Marquee", "/u/DerivedData/Notes"])
        #expect(growth?.line() == "Up \(Int64(2_810_000_000).bytesString) in 7 days. Mostly Marquee (+\((2 * gb).bytesString)) and Notes (new, \(Int64(800_000_000).bytesString)).")
        #expect(changes.growth(ofBin: "logs") == nil, "40 MB isn't worth a line")
        #expect(changes.growth(ofBin: "caches") == nil, "a bin that shrank says nothing")
        #expect(changes.growth(ofBin: "aitools") == nil, "a bin that's new isn't growth")
        #expect(changes.growth(ofBin: "nope") == nil)
    }

    @Test func noLineTheSameDayAndNoNamesForSmallParts() {
        let gb: Int64 = 1_000_000_000
        let was = snap(day(0), [bin("caches", [("/u/Caches/a", 1 * gb)], count: 900, total: 5 * gb)])
        let now = snap(day(1), [bin("caches", [("/u/Caches/a", 1 * gb + 50_000_000)], count: 900, total: 7 * gb)])
        #expect(ScanChanges(from: was, to: now, askedDays: 7, comparedDays: 0).growth(ofBin: "caches") == nil)
        let growth = ScanChanges(from: was, to: now, askedDays: 7, comparedDays: 1).growth(ofBin: "caches")
        #expect(growth?.biggest.isEmpty == true)
        #expect(growth?.line() == "Up \((2 * gb).bytesString) since yesterday.")
    }
}

extension ScanSnapshot {
    func moved(to date: Date) -> ScanSnapshot { ScanSnapshot(takenAt: date, freeBytes: freeBytes, bins: bins) }
}
