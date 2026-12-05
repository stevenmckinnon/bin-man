import Foundation
import Testing
@testable import BinManCore

/// Moves things to the fake Trash, except the names it's told are stuck.
struct PickyTrasher: Trasher {
    let trashDir: URL
    let stuck: Set<String>
    func trash(_ url: URL) throws -> URL? {
        if stuck.contains(url.lastPathComponent) { throw FailingTrasher.Stuck() }
        return try FakeTrasher(trashDir: trashDir).trash(url)
    }
}

/// Real moves (only ever inside the tests' temp folders), with a hook to lose a race.
struct TestMover: FileMover {
    var beforeMove: @Sendable (URL) -> Void = { _ in }
    func itemExists(at url: URL) -> Bool { SystemFileMover().itemExists(at: url) }
    func moveItem(at source: URL, to destination: URL) throws {
        beforeMove(destination)
        try SystemFileMover().moveItem(at: source, to: destination)
    }
}

@Suite struct LorryTests {
    let home: TempDir
    let trash: TempDir
    let cachesBin: CleanupCategory
    let policy: PathPolicy

    init() throws {
        home = try TempDir()
        trash = try TempDir()
        cachesBin = bin("caches", [CleanupSource(id: "c", name: "Caches", root: home.path("Library/Caches"))])
        policy = PathPolicy(home: home.url)
        for name in ["a", "b", "busy"] { try home.file("Library/Caches/\(name)/blob") }
    }

    func lorry(stuck: Set<String> = []) -> Lorry {
        Lorry(collector: Collector(policy: policy, trasher: PickyTrasher(trashDir: trash.url, stuck: stuck),
                                   remover: FakeRemover(allowedRoot: home.url)),
              bins: [cachesBin])
    }

    func kerb(_ names: [String]) -> KerbStore {
        var kerb = KerbStore(directory: nil)
        for name in names {
            let item = ScanItem(url: home.path("Library/Caches/\(name)"), bytes: 100, modified: nil, sourceID: "c")
            do { let outcome = kerb.add(item, bin: cachesBin, policy: policy); #expect(outcome == .added) }
        }
        return kerb
    }

    @Test func aHaulNotesWhatCameFromAProposalCardAndNothingOfIt() throws {
        var kerb = kerb(["a"])
        let card = ScanItem(url: home.path("Library/Caches/b"), bytes: 100, modified: nil, sourceID: "c")
        #expect(kerb.add(card, bin: cachesBin, origin: .proposal(title: "Crumbs, says head office"), policy: policy) == .added)
        var history = HaulHistory(directory: nil)
        _ = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        let items = try #require(history.latest?.items)
        #expect(items.first { $0.name == "a" }?.fromProposal == nil)
        #expect(items.first { $0.name == "b" }?.fromProposal == true)
        // The fact, never the card's words.
        let text = String(decoding: try JSONEncoder().encode(items), as: UTF8.self)
        #expect(!text.contains("Crumbs"))
    }

    @Test func collectsEverythingRecordsAHaulAndClearsTheKerb() throws {
        var kerb = kerb(["a", "b"])
        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.collected.map(\.name) == ["a", "b"])
        #expect(summary.failed.isEmpty)
        #expect(kerb.isEmpty)
        #expect(!home.exists("Library/Caches/a"))
        let haul = try #require(history.latest)
        #expect(haul.id == summary.haul?.id)
        #expect(haul.totalBytes == 200)
        #expect(haul.trigger == .manual)
        for item in haul.items {
            let trashPath = try #require(item.trashPath)
            #expect(trashPath.hasPrefix(trash.url.path))
            #expect(FileManager.default.fileExists(atPath: trashPath))
        }
    }

    @Test func partialFailureLeavesTheStuckItemsOnTheKerb() throws {
        var kerb = kerb(["a", "busy", "b"])
        var history = HaulHistory(directory: nil)
        let summary = lorry(stuck: ["busy"]).collect(kerb: &kerb, history: &history, trigger: .binDay)
        #expect(summary.collected.map(\.name) == ["a", "b"])
        #expect(summary.failed.map(\.item.name) == ["busy"])
        #expect(summary.failed.first?.reason == "The Trash wouldn't take it: in use")
        #expect(summary.failed.first?.problem.code == .trashFailed)
        #expect(kerb.items.first { $0.name == "busy" }?.lastProblem?.code == .trashFailed) // kept on the kerb item
        #expect(summary.haul?.failures?.count == 1) // and with the haul
        #expect(kerb.items.map(\.name) == ["busy"])
        #expect(home.exists("Library/Caches/busy/blob"))
        #expect(history.latest?.items.map(\.name) == ["a", "b"])
        #expect(history.latest?.trigger == .binDay)
    }

    @Test func nothingCollectedMeansNoHaul() {
        var kerb = kerb(["busy"])
        var history = HaulHistory(directory: nil)
        let summary = lorry(stuck: ["busy"]).collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.haul == nil)
        #expect(history.hauls.isEmpty)
        #expect(kerb.count == 1)
    }

    @Test func validationRunsFirstAndReportsWhatItDropped() throws {
        var kerb = kerb(["a", "b"])
        try FileManager.default.removeItem(at: home.path("Library/Caches/a"))
        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.dropped.map(\.item.name) == ["a"])
        #expect(summary.dropped.first?.reason == .gone)
        #expect(summary.collected.map(\.name) == ["b"])
    }

    @Test func aKeptItemIsNeverCollectedEvenIfItsStillOnTheKerb() throws {
        var kerb = kerb(["a", "b"])
        var keep = KeepList()
        keep.add(home.path("Library/Caches/a"))
        let keeping = Lorry(collector: Collector(policy: PathPolicy(home: home.url, keep: keep),
                                                 trasher: FakeTrasher(trashDir: trash.url),
                                                 remover: FakeRemover(allowedRoot: home.url)),
                            bins: [cachesBin])
        // Straight to `run`, skipping validation: the collector still refuses it.
        let trip = keeping.run(kerb.items, trigger: .manual)
        #expect(trip.collected.map(\.name) == ["b"])
        #expect(trip.failed.first?.item.name == "a")
        #expect(home.exists("Library/Caches/a/blob"))
        var history = HaulHistory(directory: nil)
        Lorry.apply(trip, kerb: &kerb, history: &history)
        #expect(kerb.items.map(\.name) == ["a"])
    }

    // MARK: Put back

    func collected(_ names: [String]) -> (HaulHistory, Haul) {
        var kerb = kerb(names)
        var history = HaulHistory(directory: nil)
        _ = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        return (history, history.latest!)
    }

    @Test func putBackRestoresEverythingAndMarksTheHaul() throws {
        var (history, haul) = collected(["a", "b"])
        let putBack = PutBack(policy: policy, mover: TestMover())
        #expect(putBack.canPutBack(haul))
        let reports = putBack.run(haul)
        #expect(reports.map(\.outcome) == [.restored, .restored])
        #expect(PutBack.result(of: reports) == .all)
        #expect(home.exists("Library/Caches/a/blob"))
        #expect(home.exists("Library/Caches/b/blob"))
        PutBack.apply(reports, haulID: haul.id, history: &history)
        let updated = try #require(history.haul(id: haul.id))
        #expect(updated.restoration == .fully)
        #expect(!putBack.canPutBack(updated))
        #expect(putBack.run(updated).map(\.outcome) == [.alreadyBack, .alreadyBack])
    }

    @Test func putBackNeverOverwritesWhatsThereNow() throws {
        var (history, haul) = collected(["a", "b"])
        try home.file("Library/Caches/a", bytes: 10) // something new took a's place
        let putBack = PutBack(policy: policy, mover: TestMover())
        let reports = putBack.run(haul)
        #expect(reports.map(\.outcome) == [.occupied, .restored])
        #expect(PutBack.result(of: reports) == .some)
        // The newcomer is untouched and a is still in the Trash.
        let attrs = try FileManager.default.attributesOfItem(atPath: home.path("Library/Caches/a").path)
        #expect(attrs[.type] as? FileAttributeType == .typeRegular)
        #expect(FileManager.default.fileExists(atPath: try #require(haul.items[0].trashPath)))
        PutBack.apply(reports, haulID: haul.id, history: &history)
        let updated = try #require(history.haul(id: haul.id))
        #expect(updated.restoration == .partly)
        #expect(putBack.canPutBack(updated)) // a is still in the Trash
    }

    @Test func putBackThatLosesARaceStillDoesntOverwrite() throws {
        let (_, haul) = collected(["a"])
        let racer = TestMover(beforeMove: { destination in
            try? Data("new".utf8).write(to: destination)
        })
        let reports = PutBack(policy: policy, mover: racer).run(haul)
        #expect(reports.map(\.outcome) == [.occupied])
        #expect(try String(contentsOf: home.path("Library/Caches/a"), encoding: .utf8) == "new")
    }

    @Test func putBackReportsItemsThatLeftTheTrashOrWhoseFolderWent() throws {
        let (_, haul) = collected(["a", "b"])
        try FileManager.default.removeItem(atPath: try #require(haul.items[0].trashPath)) // Trash emptied
        try FileManager.default.removeItem(at: home.path("Library/Caches"))               // folder gone
        let putBack = PutBack(policy: policy, mover: TestMover())
        let reports = putBack.run(haul)
        #expect(reports.map(\.outcome) == [.notInTrash, .folderGone])
        #expect(PutBack.result(of: reports) == .none)
    }

    @Test func putBackRefusesToRestoreOutsideHome() throws {
        let outside = try TempDir()
        try trash.file("stray")
        let haul = Haul(date: Date(), trigger: .manual, items: [
            Haul.Item(originalPath: outside.path("stray").path, bytes: 1, trashPath: trash.path("stray").path, binID: "caches"),
        ])
        let reports = PutBack(policy: policy, mover: TestMover()).run(haul)
        guard case .refused = reports.first?.outcome else { Issue.record("restored outside home"); return }
        #expect(trash.exists("stray"))
        #expect(!outside.exists("stray"))
    }
}
