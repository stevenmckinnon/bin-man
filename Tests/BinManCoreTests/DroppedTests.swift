import Foundation
import Testing
@testable import BinManCore

/// Things dragged onto Bin Man: the kerb, validation, collection, history and put-back.
@Suite struct DroppedTests {
    let home: TempDir
    let trash: TempDir
    let bins: [CleanupCategory]
    let policy: PathPolicy

    init() throws {
        home = try TempDir()
        trash = try TempDir()
        bins = CleanupCategory.kerbBins(home: home.url)
        policy = PathPolicy(home: home.url)
        try home.file("Projects/old-app/build/huge.bin")
        try home.file("Library/Caches/Homebrew/downloads/x.tar")
        try home.file("Library/Caches/com.example/blob")
        try home.file(".Trash/already-binned")
        try home.file("Documents/Taxes/2019.pdf")
    }

    func lorry(policy: PathPolicy? = nil) -> Lorry {
        Lorry(collector: Collector(policy: policy ?? self.policy, trasher: FakeTrasher(trashDir: trash.url),
                                   remover: FakeRemover(allowedRoot: home.url)),
              bins: bins)
    }

    @Test func somethingNoBinLooksAtGoesInTheDroppedBin() throws {
        var kerb = KerbStore(directory: nil)
        let (outcome, binID) = kerb.drop(home.path("Projects/old-app/build"), bytes: 4096, bins: bins, policy: policy)
        #expect(outcome == .added)
        #expect(binID == CleanupCategory.droppedID)
        let item = try #require(kerb.items.first)
        #expect(item.origin == .dropped)
        #expect(item.sourceID == CleanupCategory.droppedSourceID)
        #expect(item.path == home.path("Projects/old-app/build").path)
    }

    @Test func somethingInsideABinsFolderJoinsTheMostSpecificBin() {
        var kerb = KerbStore(directory: nil)
        // Homebrew's cache sits inside ~/Library/Caches but belongs to Packages, as a whole folder.
        #expect(kerb.drop(home.path("Library/Caches/Homebrew"), bytes: 1, bins: bins, policy: policy).binID == "packages")
        #expect(kerb.drop(home.path("Library/Caches/com.example"), bytes: 1, bins: bins, policy: policy).binID == "caches")
        #expect(kerb.items.allSatisfy { $0.origin == .dropped })
    }

    @Test func refusesTheTrashKeptThingsAndWholeHomeFolders() {
        var kerb = KerbStore(directory: nil)
        func refused(_ path: String, _ policy: PathPolicy) -> Bool {
            if case .refused = kerb.drop(home.path(path), bytes: 1, bins: bins, policy: policy).outcome { return true }
            return false
        }
        #expect(refused(".Trash/already-binned", policy))
        #expect(refused("Documents", policy))           // a whole folder in home
        #expect(refused("Library/Caches", policy))      // one of macOS's own Library folders
        #expect(refused("nowhere/at/all", policy))      // not there
        var keep = KeepList()
        keep.add(home.path("Documents/Taxes"))
        #expect(refused("Documents/Taxes/2019.pdf", PathPolicy(home: home.url, keep: keep)))
        #expect(kerb.isEmpty)
    }

    @Test func refusesThingsOutsideHome() throws {
        let outside = try TempDir()
        try outside.file("elsewhere")
        var kerb = KerbStore(directory: nil)
        let (outcome, binID) = kerb.drop(outside.path("elsewhere"), bytes: 1, bins: bins, policy: policy)
        guard case .refused = outcome else { Issue.record("took something outside home"); return }
        #expect(binID == nil)
    }

    @Test func droppedItemsSurviveValidationAndSaving() throws {
        let dir = try TempDir()
        var kerb = KerbStore(directory: dir.url)
        kerb.drop(home.path("Projects/old-app/build"), bytes: 4096, bins: bins, policy: policy)
        try kerb.save()
        var loaded = KerbStore(directory: dir.url)
        #expect(loaded.items.first?.origin == .dropped)
        #expect(loaded.validate(bins: bins, policy: policy).isEmpty)
        #expect(loaded.count == 1)
        // Without the dropped bin it has no home and comes off.
        let streetOnly = CleanupCategory.catalog(home: home.url)
        #expect(loaded.validate(bins: streetOnly, policy: policy).first?.reason == .noBin)
    }

    @Test func keepingADroppedThingTakesItOffAtValidation() {
        var kerb = KerbStore(directory: nil)
        kerb.drop(home.path("Projects/old-app/build"), bytes: 4096, bins: bins, policy: policy)
        var keep = KeepList()
        keep.add(home.path("Projects"))
        #expect(kerb.validate(bins: bins, policy: PathPolicy(home: home.url, keep: keep)).first?.reason == .kept)
    }

    @Test func collectedAndPutBack() throws {
        var kerb = KerbStore(directory: nil)
        kerb.drop(home.path("Projects/old-app/build"), bytes: 4096, bins: bins, policy: policy)
        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &kerb, history: &history, trigger: .binDay)
        #expect(summary.collected.count == 1)
        #expect(summary.failed.isEmpty)
        #expect(kerb.isEmpty)
        #expect(!home.exists("Projects/old-app/build"))
        let haul = try #require(history.latest)
        #expect(haul.items.first?.binID == CleanupCategory.droppedID)
        #expect(haul.trigger == .binDay)

        let putBack = PutBack(policy: policy, mover: TestMover())
        #expect(putBack.canPutBack(haul))
        let reports = putBack.run(haul)
        #expect(reports.map(\.outcome) == [.restored])
        #expect(home.exists("Projects/old-app/build/huge.bin"))
        PutBack.apply(reports, haulID: haul.id, history: &history)
        #expect(history.latest?.restoration == .fully)
    }

    @Test func theCollectorStillRefusesADroppedThingThatsNowKept() {
        var kerb = KerbStore(directory: nil)
        kerb.drop(home.path("Projects/old-app/build"), bytes: 4096, bins: bins, policy: policy)
        var keep = KeepList()
        keep.add(home.path("Projects/old-app"))
        // Straight to `run`, skipping validation.
        let trip = lorry(policy: PathPolicy(home: home.url, keep: keep)).run(kerb.items, trigger: .manual)
        #expect(trip.collected.isEmpty)
        #expect(trip.failed.count == 1)
        #expect(home.exists("Projects/old-app/build/huge.bin"))
    }

    @Test func theScannerNeverWalksTheDroppedBin() async {
        let scanner = DiskScanner(bins: [CleanupCategory.dropped(home: home.url)], policy: policy)
        let result = await scanner.scan(CleanupCategory.dropped(home: home.url))
        #expect(result.items.isEmpty)
    }

    @Test func originRoundTripsAndOldReadersSeeAScan() throws {
        let data = try JSONEncoder().encode(KerbItem.Origin.dropped)
        #expect(String(decoding: data, as: UTF8.self).contains("dropped"))
        #expect(try JSONDecoder().decode(KerbItem.Origin.self, from: data) == .dropped)
    }
}

@Suite struct ScanSettingsTests {
    @Test func thresholdsFlowIntoTheCatalog() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let settings = ScanSettings(downloadsAgeDays: 30, bigFileMinBytes: 1_000_000_000, bigFileAgeDays: 730)
        let bins = CleanupCategory.catalog(home: home, scan: settings)
        let downloads = bins.first { $0.id == "downloads" }!
        #expect(downloads.sources.first?.strategy == .childrenOlderThan(days: 30))
        #expect(downloads.detail.contains("30 days"))
        let big = bins.first { $0.id == "bigfiles" }!
        #expect(big.sources.prefix(3).allSatisfy { $0.strategy == .largeOldFiles(minBytes: 1_000_000_000, olderThanDays: 730) })
        // The rest are downloaded models, which have a size but no age.
        #expect(big.sources.dropFirst(3).allSatisfy { if case .models(_, 1_000_000_000) = $0.strategy { true } else { false } })
        #expect(big.detail.contains("2 years"))
        // Defaults match the old hard-coded values.
        let plain = CleanupCategory.catalog(home: home)
        #expect(plain.first { $0.id == "downloads" }!.sources.first?.strategy == .childrenOlderThan(days: 90))
        #expect(plain.first { $0.id == "bigfiles" }!.detail.contains("a year"))
    }

    @Test func disabledBinsLeaveTheStreetButNotTheKerb() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let settings = ScanSettings(disabledBins: ["trash", "bigfiles"])
        let street = CleanupCategory.street(home: home, scan: settings).map(\.id)
        #expect(!street.contains("trash") && !street.contains("bigfiles"))
        #expect(street.count == 8)
        let kerb = CleanupCategory.kerbBins(home: home, scan: settings).map(\.id)
        #expect(kerb.contains("bigfiles"))
        #expect(kerb.suffix(2) == [CleanupCategory.droppedID, KerbStore.uninstallBinID])
        #expect(!street.contains(CleanupCategory.droppedID))
    }
}
