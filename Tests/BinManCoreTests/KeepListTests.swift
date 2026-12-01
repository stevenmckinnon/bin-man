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

    @Test func aFolderHoldingSomethingKeptCantGo() throws {
        try home.file("Documents/Proj/thesis/ch1.txt")
        try home.file("Documents/Proj-old/x")
        var keep = KeepList()
        keep.add(home.path("Documents/Proj/thesis"))
        let policy = PathPolicy(home: home.url, keep: keep)
        #expect(policy.mayBin(home.path("Documents/Proj")).reason?.contains("holds thesis") == true)
        #expect(policy.mayBin(home.path("documents/PROJ")).reason != nil)
        #expect(policy.mayBin(home.path("Documents/Proj-old")).isAllowed)
        #expect(policy.mayList(home.path("Documents/Proj")).isAllowed)
        // No longer kept: it can go again.
        let removed = keep.remove(path: home.path("Documents/Proj/thesis").path)
        #expect(removed)
        #expect(PathPolicy(home: home.url, keep: keep).mayBin(home.path("Documents/Proj")).isAllowed)
        // And a list as loaded from disk says the same as one added to.
        let loaded = KeepList(entries: [.init(path: home.path("Documents/Proj/thesis").path, added: wholeSecond)])
        #expect(!PathPolicy(home: home.url, keep: loaded).mayBin(home.path("Documents/Proj")).isAllowed)
        #expect(loaded.entry(insideResolved: home.path("Documents/Proj/thesis").path) == nil)
    }

    @Test func noRouteTakesAFolderHoldingSomethingKept() throws {
        try home.file("Documents/Proj/thesis/ch1.txt")
        try home.file("Library/Containers/com.acme.App/Data/notes.txt")
        try home.file(".Trash/Old/kept.txt")
        let open = PathPolicy(home: home.url, moveFacts: AlwaysMovable())
        var keep = KeepList()
        for path in ["Documents/Proj/thesis", "Library/Containers/com.acme.App/Data/notes.txt", ".Trash/Old/kept.txt"] { keep.add(home.path(path)) }
        let keeping = PathPolicy(home: home.url, keep: keep, moveFacts: AlwaysMovable())
        let bins = CleanupCategory.kerbBins(home: home.url)
        let proj = home.path("Documents/Proj")

        // Dragged on, or on head office's card.
        for origin in [KerbItem.Origin.dropped, .proposal(title: "Tidy")] {
            var kerb = KerbStore(items: [])
            #expect(kerb.drop(proj, bytes: 1, bins: bins, policy: keeping, origin: origin).outcome != .added)
            #expect(kerb.isEmpty)
        }
        // Already out when something in it was kept: off the kerb, and not collected either.
        var kerb = KerbStore(items: [])
        #expect(kerb.drop(proj, bytes: 1, bins: bins, policy: open).outcome == .added)
        let item = kerb.items[0]
        let trasher = NeverTrasher()
        let itsBin = bins.first { $0.id == item.binID }
        let bin = try #require(itsBin)
        let target = Collector.Target(item: ScanItem(url: item.url, bytes: 1, modified: nil, sourceID: item.sourceID), bin: bin)
        #expect(Collector(policy: keeping, trasher: trasher).moveToTrash([target]).allSatisfy { !$0.outcome.succeeded })
        #expect(trasher.calls == 0)
        #expect(kerb.validate(bins: bins, policy: keeping).count == 1)
        // A sandboxed app's container, when it's uninstalled.
        let container = home.path("Library/Containers/com.acme.App")
        #expect(LeftoverPolicy.mayBin(container, owners: ["com.acme.App"], policy: open).isAllowed)
        #expect(!LeftoverPolicy.mayBin(container, owners: ["com.acme.App"], policy: keeping).isAllowed)
        // Emptying the Trash.
        let trashBin = CleanupCategory.catalog(home: home.url).first { $0.isTrash }
        let trash = try #require(trashBin)
        let old = Collector.Target(item: ScanItem(url: home.path(".Trash/Old"), bytes: 1, modified: nil, sourceID: trash.sources[0].id), bin: trash)
        #expect(Collector(policy: keeping, trasher: trasher, remover: trasher).deleteFromTrash([old]).allSatisfy { !$0.outcome.succeeded })
        #expect(trasher.calls == 0)
    }

    @Test func namesThatStartOddlyAreStillInsideTheirFolder() throws {
        for odd in ["\u{301}x", "\u{200D}x", "\u{FE0F}x", "\u{20E3}"] {
            let kept = try home.file("Documents/Kept/\(odd)/deep.txt"), below = try home.file("Documents/Proj/\(odd)")
            var keep = KeepList()
            keep.add(home.path("Documents/Kept"))
            keep.add(below)
            let policy = PathPolicy(home: home.url, keep: keep, moveFacts: AlwaysMovable())
            let inside = PathPolicy.realPath(kept.path) ?? kept.path
            #expect(keep.entry(coveringResolved: inside) != nil)
            #expect(keep.entry(coveringResolved: (inside as NSString).deletingLastPathComponent) != nil)
            #expect(!policy.mayBin(kept).isAllowed && !policy.mayBin(kept.deletingLastPathComponent()).isAllowed)
            #expect(!policy.mayBin(home.path("Documents/Proj")).isAllowed)
            #expect(keep.entries[0].covers(kept) && keep.entries[1].touches(home.path("Documents/Proj")))
            #expect(KerbStore.isInsideApp("/Applications/A.app/\(odd)"))
            #expect(!policy.mayList(try home.file(".ssh/\(odd)")).isAllowed)
            #expect(!policy.mayList(try home.file("Pictures/F.photoslibrary/\(odd)")).isAllowed)
        }
        #expect(PathText.ancestors(of: "/a/b/c") == ["/a/b", "/a"] && PathText.ancestors(of: "/a") == [] && PathText.ancestors(of: "a") == [])
        #expect(PathText.parts("/a//b/") == ["a", "b"])
        #expect(PathText.isInside("/a/b", "/a") && PathText.isInside("/a/b", "/a/") && !PathText.isInside("/a", "/a") && !PathText.isInside("/ab", "/a"))
        #expect(PathText.isInside("/caf\u{E9}/x", "/cafe\u{301}") && !PathText.isInside("/a", "/a/b"))
    }

    private final class NeverTrasher: Trasher, PermanentRemover, @unchecked Sendable {
        var calls = 0
        func trash(_ url: URL) throws -> URL? { calls += 1; return nil }
        func remove(_ url: URL) throws { calls += 1 }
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
        var inner = KeepList()
        inner.add(home.path("Library/Caches/Kept/x"))
        #expect(result.leavingOut(inner).items.map(\.name) == ["Kept2"])
        #expect(inner.entries[0].touches(home.path("Library/Caches/Kept")))
        #expect(!inner.entries[0].touches(home.path("Library/Caches/Kept2")))
        #expect(entry.covers(home.path("Library/Caches/Kept/x")))
        #expect(!entry.covers(home.path("Library/Caches/Kept2")))
    }
}
