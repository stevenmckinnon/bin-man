import Foundation
import Testing
@testable import BinManCore

@Suite struct ScannerTests {
    @Test func measuresChildrenRecursivelyBiggestFirst() async throws {
        let home = try TempDir()
        try home.file("Caches/app/a", bytes: 40_000)
        try home.file("Caches/app/sub/b", bytes: 60_000)
        try home.file("Caches/small", bytes: 8_000)
        try home.file("Caches/.DS_Store", bytes: 8_000)
        let source = CleanupSource(id: "s", name: "S", root: home.path("Caches"))
        let result = await DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url)).scan(bin("b", [source]))

        #expect(result.items.map(\.name) == ["app", "small"])
        #expect(result.items[0].bytes >= 100_000)
        #expect(result.items[0].bytes < 120_000)
        #expect(result.items.allSatisfy { $0.sourceID == "s" })
        #expect(result.note == nil)
    }

    @Test func ageFilterUsesModifiedAndAddedDates() async throws {
        let home = try TempDir()
        try home.file("Downloads/old.zip", bytes: 10_000)
        try home.file("Downloads/future.zip", bytes: 10_000, modified: Date().addingTimeInterval(150 * 86_400))
        // Old modification date but it only just landed here: not "untouched".
        try home.file("Downloads/just-arrived.pdf", bytes: 10_000, modified: daysAgo(1000))
        let source = CleanupSource(id: "d", name: "D", root: home.path("Downloads"), strategy: .childrenOlderThan(days: 90))

        // With the clock 200 days ahead, "old.zip" (created and added today) is 200 days untouched;
        // "future.zip" was modified 150 days from now, so only 50 days before the clock.
        let later = Date().addingTimeInterval(200 * 86_400)
        let shifted = DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url), now: { later })
        let names = await shifted.scan(bin("b", [source])).items.map(\.name).sorted()
        #expect(names == ["just-arrived.pdf", "old.zip"])

        let today = DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url))
        #expect(await today.scan(bin("b", [source])).items.isEmpty)
    }

    @Test func largeOldFilesSkipsPackagesHiddenSmallAndNew() async throws {
        let home = try TempDir()
        let big = 300_000
        try home.file("Movies/old.mov", bytes: big, modified: daysAgo(400))
        try home.file("Movies/deep/er/old2.mov", bytes: big, modified: daysAgo(400))
        try home.file("Movies/new.mov", bytes: big)
        try home.file("Movies/small.mov", bytes: 10_000, modified: daysAgo(400))
        try home.file("Movies/Project.fcpbundle/render.mov", bytes: big, modified: daysAgo(400))
        try home.file("Movies/Thing.app/Contents/blob", bytes: big, modified: daysAgo(400))
        try home.file("Movies/.hidden/old.mov", bytes: big, modified: daysAgo(400))
        try home.file("Movies/.old-hidden.mov", bytes: big, modified: daysAgo(400))
        try home.file("Elsewhere/outside.mov", bytes: big, modified: daysAgo(400))
        try home.link("Movies/link.mov", to: home.path("Elsewhere/outside.mov"))
        try home.link("Movies/linkdir", to: home.path("Elsewhere"))

        let source = CleanupSource(id: "m", name: "M", root: home.path("Movies"),
                                   strategy: .largeOldFiles(minBytes: 200_000, olderThanDays: 365))
        let result = await DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url)).scan(bin("b", [source]))
        #expect(result.items.map(\.name).sorted() == ["old.mov", "old2.mov"])
        #expect(result.items.allSatisfy { $0.url.path.hasPrefix(home.path("Movies").path + "/") })
    }

    @Test func wholeFolderIsOneItem() async throws {
        let home = try TempDir()
        try home.file("tool/cache/x/1", bytes: 20_000)
        try home.file("tool/cache/y/2", bytes: 20_000)
        let source = CleanupSource(id: "w", name: "W", root: home.path("tool/cache"), strategy: .wholeFolder)
        let result = await DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url)).scan(bin("b", [source]))
        #expect(result.items.count == 1)
        #expect(result.items.first?.url.path == home.path("tool/cache").path)
        #expect((result.items.first?.bytes ?? 0) >= 40_000)
    }

    @Test func prefixExclusionsAndOwnershipCountBytesOnce() async throws {
        let home = try TempDir()
        try home.file("Library/Caches/com.apple.Safari/x", bytes: 20_000)
        try home.file("Library/Caches/CloudKit/x", bytes: 20_000)
        try home.file("Library/Caches/Homebrew/bottle.tar.gz", bytes: 50_000)
        try home.file("Library/Caches/pip/http/x", bytes: 30_000)
        try home.file("Library/Caches/com.example.app/x", bytes: 20_000)
        let catalog = CleanupCategory.catalog(home: home.url)
        let scanner = DiskScanner(bins: catalog, policy: PathPolicy(home: home.url))
        let results = await collect(scanner)

        #expect(results["caches"]?.items.map(\.name) == ["com.example.app"])
        let packages = results["packages"]?.items ?? []
        #expect(Set(packages.map(\.sourceID)) == ["packages.homebrew", "packages.pip"])
        #expect(results["packages"]?.sections.count == 2)
    }

    @Test func ownershipOnlyClaimsTheFirstChildBelowTheRoot() {
        let outer = CleanupSource(id: "outer", name: "", root: URL(fileURLWithPath: "/h/Library/Caches"))
        let inner = CleanupSource(id: "inner", name: "", root: URL(fileURLWithPath: "/h/Library/Caches/Yarn/v6"))
        let sibling = CleanupSource(id: "sib", name: "", root: URL(fileURLWithPath: "/h/Library/CachesExtra"))
        let owned = DiskScanner.ownership([outer, inner, sibling])
        #expect(owned["outer"] == ["yarn"])
        #expect(owned["inner"] == nil)
        #expect(owned["sib"] == nil)
    }

    @Test func symlinksAreNeverFollowed() async throws {
        let home = try TempDir()
        try home.file("outside/huge", bytes: 500_000)
        try home.file("Logs/real/log.txt", bytes: 10_000)
        try home.link("Logs/real/sneaky", to: home.path("outside"))
        try home.link("Logs/top-level-link", to: home.path("outside"))
        let source = CleanupSource(id: "l", name: "L", root: home.path("Logs"))
        let result = await DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url)).scan(bin("b", [source]))
        #expect(result.items.map(\.name) == ["real"])
        #expect((result.items.first?.bytes ?? .max) < 100_000)
    }

    @Test func rootThatLinksOutsideHomeIsNotScanned() async throws {
        let home = try TempDir(), elsewhere = try TempDir()
        try elsewhere.file("pkg/blob", bytes: 50_000)
        try home.link(".npm", to: elsewhere.url)
        let source = CleanupSource(id: "n", name: "N", root: home.path(".npm"))
        let result = await DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url)).scan(bin("b", [source]))
        #expect(result.items.isEmpty)
        #expect(result.unreadableSourceIDs == ["n"])
    }

    @Test func policyDeniedChildrenAreNeverProposed() async throws {
        let home = try TempDir()
        try home.file("Library/Application Support/BinMan/kerb.json", bytes: 10_000)
        try home.file("Library/Application Support/SomeApp/data", bytes: 10_000)
        let source = CleanupSource(id: "a", name: "A", root: home.path("Library/Application Support"))
        let result = await DiskScanner(bins: [bin("b", [source])], policy: PathPolicy(home: home.url)).scan(bin("b", [source]))
        #expect(result.items.map(\.name) == ["SomeApp"])
    }

    @Test func missingAndUnreadableRootsGiveNotesNotCrashes() async throws {
        let home = try TempDir()
        try home.file("locked/secret", bytes: 10_000)
        chmod(home.path("locked").path, 0o000)
        defer { chmod(home.path("locked").path, 0o755) }
        let missing = CleanupSource(id: "missing", name: "Missing", root: home.path("nope"))
        let locked = CleanupSource(id: "locked", name: "Locked", root: home.path("locked"))
        let scanner = DiskScanner(bins: [], policy: PathPolicy(home: home.url))

        let gone = await scanner.scan(bin("b1", [missing]))
        #expect(gone.items.isEmpty)
        #expect(gone.note == Voice.binEmpty)
        #expect(gone.unreadableSourceIDs.isEmpty)

        let shut = await scanner.scan(bin("b2", [locked, missing]))
        #expect(shut.items.isEmpty)
        #expect(shut.note == Voice.binNoAccess)
        #expect(shut.unreadableSourceIDs == ["locked"])
    }

    @Test func streamsStartAndFinishForEveryBin() async throws {
        let home = try TempDir()
        try home.file("a/x", bytes: 10_000)
        let bins = (1...5).map { bin("bin\($0)", [CleanupSource(id: "s\($0)", name: "", root: home.path($0 == 1 ? "a" : "none\($0)"))]) }
        var started: [String] = [], finished: [String] = []
        for await event in DiskScanner(bins: bins, policy: PathPolicy(home: home.url)).scan() {
            switch event {
            case .started(let id): started.append(id)
            case .finished(let r):
                #expect(started.contains(r.id), "finished before started")
                finished.append(r.id)
            }
        }
        #expect(Set(started) == Set(bins.map(\.id)))
        #expect(Set(finished) == Set(bins.map(\.id)))
        #expect(finished.count == bins.count)
    }

    @Test func walkStopsWhenCancelled() throws {
        let home = try TempDir()
        for i in 0..<1200 { try home.file("tree/d\(i % 30)/f\(i)", bytes: 1) }
        let flag = CancellationFlag()
        #expect(FileWalker.allocatedSize(atPath: home.path("tree").path, cancel: flag) != nil)
        flag.cancel()
        #expect(FileWalker.allocatedSize(atPath: home.path("tree").path, cancel: flag) == nil)
        #expect(FileWalker.largeFiles(under: home.path("tree").path, minBytes: 0, modifiedBefore: .distantFuture,
                                      cancel: flag, shouldDescend: { _ in true }) == nil)
    }

    @Test func cancellingTheStreamEndsItPromptly() async throws {
        let home = try TempDir()
        for i in 0..<3000 { try home.file("big/d\(i % 50)/f\(i)", bytes: 1) }
        let bins = (0..<8).map { bin("b\($0)", [CleanupSource(id: "s\($0)", name: "", root: home.path("big"))]) }
        let scanner = DiskScanner(bins: bins, policy: PathPolicy(home: home.url))

        let task = Task { () -> Int in
            var finished = 0
            for await event in scanner.scan() { if case .finished = event { finished += 1 } }
            return finished
        }
        task.cancel()
        let clock = ContinuousClock()
        let start = clock.now
        let finished = await task.value
        // The stopwatch is only a hang guard: on CI's shared runner, with the rest of the suite
        // running alongside, the same stop has taken 11.3 s (well under 1 ms on its own), so a tight bound measures the runner,
        // not the scanner. That the cancelled scan stops before finishing (below) is the real
        // check. Under Thread Sanitizer everything runs about ten times slower, so no stopwatch there.
        if !underThreadSanitizer { #expect(clock.now - start < .seconds(60)) }
        #expect(finished < bins.count)
    }
}
