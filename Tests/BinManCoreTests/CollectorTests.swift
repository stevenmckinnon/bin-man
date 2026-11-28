import Foundation
import Testing
@testable import BinManCore

/// Moves files into a folder of the test's own instead of the real Trash.
struct FakeTrasher: Trasher {
    let trashDir: URL
    func trash(_ url: URL) throws -> URL? {
        // Inside a folder called .Trash, like the real one: put-back only moves things out of a Trash.
        let folder = trashDir.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

struct FailingTrasher: Trasher {
    struct Stuck: LocalizedError { var errorDescription: String? { "in use" } }
    func trash(_ url: URL) throws -> URL? { throw Stuck() }
}

/// Removes for real, but only inside the test's temp folder (asserted).
struct FakeRemover: PermanentRemover {
    let allowedRoot: URL
    func remove(_ url: URL) throws {
        precondition(url.path.hasPrefix(allowedRoot.path + "/"), "test remover asked to delete outside its sandbox")
        try FileManager.default.removeItem(at: url)
    }
}

@Suite struct CollectorTests {
    let home: TempDir
    let trash: TempDir
    let caches: CleanupSource
    let cachesBin: CleanupCategory
    let trashBin: CleanupCategory
    let collector: Collector

    init() throws {
        home = try TempDir()
        trash = try TempDir()
        caches = CleanupSource(id: "c", name: "Caches", root: home.path("Library/Caches"))
        cachesBin = bin("caches", [caches, CleanupSource(id: "w", name: "Whole", root: home.path(".npm/_cacache"), strategy: .wholeFolder)])
        trashBin = bin("trash", [CleanupSource(id: "t", name: "Trash", root: home.path(".Trash"))], isTrash: true)
        collector = Collector(policy: PathPolicy(home: home.url), trasher: FakeTrasher(trashDir: trash.url),
                              remover: FakeRemover(allowedRoot: home.url))
    }

    func item(_ relative: String, source: String = "c") -> ScanItem {
        ScanItem(url: home.path(relative), bytes: 1, modified: nil, sourceID: source)
    }

    @Test func trashesItemsInsideTheirSourceAndReportsWhereTheyWent() throws {
        try home.file("Library/Caches/app/blob")
        try home.file(".npm/_cacache/index")
        let reports = collector.moveToTrash([
            .init(item: item("Library/Caches/app"), bin: cachesBin),
            .init(item: item(".npm/_cacache", source: "w"), bin: cachesBin),
        ])
        #expect(reports.count == 2)
        for report in reports {
            guard case .trashed(let to?) = report.outcome else {
                Issue.record("expected trashed, got \(report.outcome)"); continue
            }
            #expect(to.path.hasPrefix(trash.url.path))
            #expect(FileManager.default.fileExists(atPath: to.path))
        }
        #expect(!home.exists("Library/Caches/app"))
        #expect(!home.exists(".npm/_cacache"))
    }

    @Test func refusesOutOfRootDeniedAndUnknownItemsButStillDoesTheRest() throws {
        try home.file("Library/Caches/ok")
        try home.file("Documents/novel.txt")
        try home.file(".ssh/id_ed25519")
        try home.file("Library/Caches/other")
        let reports = collector.moveToTrash([
            .init(item: item("Documents/novel.txt"), bin: cachesBin),                 // outside its source root
            .init(item: item(".ssh/id_ed25519"), bin: cachesBin),                     // denylisted
            .init(item: item("Library/Caches"), bin: cachesBin),                      // the source folder itself
            .init(item: item("Library/Caches/other", source: "nope"), bin: cachesBin), // unknown source
            .init(item: item("Library/Caches/gone"), bin: cachesBin),                 // doesn't exist
            .init(item: item("Library/Caches/ok"), bin: cachesBin),
        ])
        #expect(reports.map(\.item.name) == ["novel.txt", "id_ed25519", "Caches", "other", "gone", "ok"])
        for report in reports.dropLast() {
            guard case .refused = report.outcome else { Issue.record("\(report.item.name): \(report.outcome)"); continue }
        }
        #expect(reports.last?.outcome.succeeded == true)
        #expect(home.exists("Documents/novel.txt"))
        #expect(home.exists(".ssh/id_ed25519"))
        #expect(home.exists("Library/Caches/other"))
        #expect(!home.exists("Library/Caches/ok"))
    }

    @Test func refusesSymlinksAndLinkedEscapes() throws {
        let outside = try TempDir()
        try outside.file("precious")
        try home.link("Library/Caches/link", to: outside.path("precious"))
        try home.link("Library/Caches/dirlink", to: outside.url)
        let reports = collector.moveToTrash([
            .init(item: item("Library/Caches/link"), bin: cachesBin),
            .init(item: item("Library/Caches/dirlink/precious"), bin: cachesBin),
        ])
        #expect(reports.allSatisfy { if case .refused = $0.outcome { true } else { false } })
        #expect(outside.exists("precious"))
        #expect(home.exists("Library/Caches/link"))
    }

    @Test func linkToASiblingDoesNotTrashTheSibling() throws {
        // The link resolves inside the root, so only the link check stops the sibling being binned.
        try home.file("Library/Caches/keep-me")
        try home.link("Library/Caches/shortcut", to: home.path("Library/Caches/keep-me"))
        let reports = collector.moveToTrash([.init(item: item("Library/Caches/shortcut"), bin: cachesBin)])
        #expect(reports.first?.outcome == .refused("It's a link, not the real thing."))
        #expect(home.exists("Library/Caches/keep-me"))
        #expect(home.exists("Library/Caches/shortcut"))
    }

    @Test func trashFailuresAreReportedPerItem() throws {
        try home.file("Library/Caches/busy")
        let stuck = Collector(policy: PathPolicy(home: home.url), trasher: FailingTrasher(),
                              remover: FakeRemover(allowedRoot: home.url))
        let reports = stuck.moveToTrash([.init(item: item("Library/Caches/busy"), bin: cachesBin)])
        #expect(reports.first?.outcome == .failed("The Trash wouldn't take it: in use"))
        #expect(reports.first?.problem?.code == .trashFailed && reports.first?.problem?.errorText == "in use")
        #expect(home.exists("Library/Caches/busy"))
    }

    @Test func trashBinItemsOnlyGoThroughTheExplicitDeletePath() throws {
        try home.file(".Trash/old.dmg")
        try home.file("Library/Caches/x")
        let trashItem = ScanItem(url: home.path(".Trash/old.dmg"), bytes: 1, modified: nil, sourceID: "t")

        let moved = collector.moveToTrash([.init(item: trashItem, bin: trashBin)])
        #expect(moved.first?.outcome == .refused("It's already in the Trash."))
        #expect(home.exists(".Trash/old.dmg"))

        let wrongBin = collector.deleteFromTrash([.init(item: item("Library/Caches/x"), bin: cachesBin)])
        guard case .refused = wrongBin.first?.outcome else { Issue.record("deleted a non-Trash item"); return }
        #expect(home.exists("Library/Caches/x"))

        let deleted = collector.deleteFromTrash([.init(item: trashItem, bin: trashBin)])
        #expect(deleted.first?.outcome == .deleted)
        #expect(!home.exists(".Trash/old.dmg"))
    }
}
