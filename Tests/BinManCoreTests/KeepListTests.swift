import Foundation
import Testing
@testable import BinManCore

@Suite struct KeepListTests {
    let home: TempDir

    init() throws {
        home = try TempDir()
        try home.file("Library/Caches/Kept/deep/inside/blob")
        try home.file("Library/Caches/KeptFile.bin")
        try home.file("Library/Caches/Kept-sibling/blob")
        try home.file("Library/Caches/other/blob")
    }

    @Test func aKeptFolderCoversEverythingInsideItButNotItsSiblings() {
        var keep = KeepList()
        keep.add(home.path("Library/Caches/Kept"))
        #expect(keep.covers(home.path("Library/Caches/Kept")))
        #expect(keep.covers(home.path("Library/Caches/Kept/deep/inside/blob")))
        // A name that merely starts the same isn't inside it.
        #expect(!keep.covers(home.path("Library/Caches/Kept-sibling")))
        #expect(!keep.covers(home.path("Library/Caches/other/blob")))
        #expect(!keep.covers(home.path("Library/Caches")))
    }

    @Test func matchingIgnoresCaseLinksAndDotDot() throws {
        var keep = KeepList()
        keep.add(home.path("Library/Caches/Kept"))
        #expect(keep.covers(home.path("library/caches/kept/deep")))
        #expect(keep.covers(home.path("Library/Caches/other/../Kept/deep")))
        try home.link("Shortcut", to: home.path("Library/Caches/Kept/deep"))
        #expect(keep.covers(home.path("Shortcut")))
    }

    @Test func addingTwiceIsANoOpAndRemovingWorks() {
        var keep = KeepList()
        let added = keep.add(home.path("Library/Caches/KeptFile.bin"))
        let again = keep.add(home.path("Library/Caches/keptfile.bin"))
        #expect(added != nil)
        #expect(again == nil)
        #expect(keep.entries.count == 1)
        let removed = keep.remove(path: keep.entries[0].path)
        #expect(removed)
        #expect(keep.isEmpty)
        #expect(!keep.covers(home.path("Library/Caches/KeptFile.bin")))
    }

    @Test func policyRefusesToBinKeptThingsButStillListsTheirFolder() {
        var keep = KeepList()
        keep.add(home.path("Library/Caches/Kept"))
        let policy = PathPolicy(home: home.url, keep: keep)
        #expect(policy.mayBin(home.path("Library/Caches/Kept")).reason == PathPolicy.keptReason)
        #expect(policy.mayBin(home.path("Library/Caches/Kept/deep/inside/blob")).reason?.contains("Kept") == true)
        #expect(policy.mayBin(home.path("Library/Caches/other")).isAllowed)
        #expect(policy.mayList(home.path("Library/Caches")).isAllowed)
        #expect(policy.mayList(home.path("Library/Caches/Kept")).isAllowed)
    }

    @Test func persistsAndReloads() throws {
        let dir = try TempDir()
        var store = KeepListStore(directory: dir.url)
        store.list.add(home.path("Library/Caches/Kept"), now: wholeSecond)
        store.list.add(home.path("Library/Caches/KeptFile.bin"), now: wholeSecond)
        try store.save()
        let again = KeepListStore(directory: dir.url)
        #expect(again.list == store.list)
        #expect(again.list.entries.map(\.name) == ["Kept", "KeptFile.bin"])
    }

    @Test func scannerLeavesKeptThingsOut() async throws {
        try home.file("Downloads/old.zip", modified: daysAgo(200))
        try home.file("Movies/Kept Films/huge.mov", bytes: 1_100_000, modified: daysAgo(400))
        try home.file("Movies/huge2.mov", bytes: 1_100_000, modified: daysAgo(400))
        var keep = KeepList()
        keep.add(home.path("Library/Caches/Kept"))
        keep.add(home.path("Movies/Kept Films"))
        keep.add(home.path("Downloads"))
        let bins = [
            bin("caches", [CleanupSource(id: "c", name: "Caches", root: home.path("Library/Caches"))]),
            bin("big", [CleanupSource(id: "m", name: "Movies", root: home.path("Movies"),
                                      strategy: .largeOldFiles(minBytes: 1_000_000, olderThanDays: 365))]),
            bin("downloads", [CleanupSource(id: "d", name: "Downloads", root: home.path("Downloads"),
                                            strategy: .childrenOlderThan(days: 90))]),
        ]
        let results = await collect(DiskScanner(bins: bins, policy: PathPolicy(home: home.url, keep: keep)))
        let caches = Set(results["caches"]?.items.map(\.name) ?? [])
        #expect(caches == ["KeptFile.bin", "Kept-sibling", "other"])
        #expect(results["big"]?.items.map(\.name) == ["huge2.mov"])
        #expect(results["downloads"]?.items.isEmpty == true)
        #expect(results["downloads"]?.note == Voice.binKept)
        #expect(results["downloads"]?.unreadableSourceIDs.isEmpty == true)
    }
}

@Suite struct KeepListSavedScanTests {
    @Test func savedResultsLoseKeptItemsAndTheirInsides() throws {
        let home = try TempDir()
        try home.file("Library/Caches/Kept/x")
        let source = CleanupSource(id: "c", name: "Caches", root: home.path("Library/Caches"))
        let result = ScanResult(category: bin("caches", [source]), items: [
            ScanItem(url: home.path("Library/Caches/Kept"), bytes: 1, modified: nil, sourceID: "c"),
            ScanItem(url: home.path("Library/Caches/Kept/x"), bytes: 1, modified: nil, sourceID: "c"),
            ScanItem(url: home.path("Library/Caches/Kept2"), bytes: 1, modified: nil, sourceID: "c"),
        ])
        var keep = KeepList()
        let added = keep.add(home.path("Library/Caches/Kept"))
        let entry = try #require(added)
        #expect(result.leavingOut(keep).items.map(\.name) == ["Kept2"])
        #expect(result.leavingOut(KeepList()).items.count == 3)
        #expect(entry.covers(home.path("Library/Caches/Kept/x")))
        #expect(!entry.covers(home.path("Library/Caches/Kept2")))
    }
}
