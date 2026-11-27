import Foundation
import Testing
@testable import BinManCore

@Suite struct KerbStoreTests {
    let home: TempDir
    let support: TempDir
    let cachesBin: CleanupCategory
    let trashBin: CleanupCategory
    let policy: PathPolicy

    init() throws {
        home = try TempDir()
        support = try TempDir()
        cachesBin = bin("caches", [CleanupSource(id: "c", name: "Caches", root: home.path("Library/Caches"))])
        trashBin = bin("trash", [CleanupSource(id: "t", name: "Trash", root: home.path(".Trash"))], isTrash: true)
        policy = PathPolicy(home: home.url)
        for name in ["a", "b", "c"] { try home.file("Library/Caches/\(name)/blob") }
        try home.file(".Trash/old.dmg")
    }

    func item(_ relative: String, bytes: Int64 = 100, source: String = "c") -> ScanItem {
        ScanItem(url: home.path(relative), bytes: bytes, modified: nil, sourceID: source)
    }

    @Test func addsQueriesAndTotals() {
        var kerb = KerbStore(directory: nil)
        do { let outcome = kerb.add(item("Library/Caches/a", bytes: 100), bin: cachesBin, policy: policy); #expect(outcome == .added) }
        do { let outcome = kerb.add(item("Library/Caches/b", bytes: 250), bin: cachesBin, origin: .proposal(title: "Tidy"), policy: policy); #expect(outcome == .added) }
        do { let outcome = kerb.add(item("Library/Caches/a"), bin: cachesBin, policy: policy); #expect(outcome == .alreadyOut) }
        #expect(kerb.count == 2)
        #expect(kerb.totalBytes == 350)
        #expect(kerb.bytesByBin == ["caches": 350])
        #expect(kerb.countByBin == ["caches": 2])
        #expect(kerb.contains(home.path("Library/Caches/a")))
        #expect(kerb.items(inBin: "caches").map(\.name) == ["a", "b"])
        #expect(kerb.items(inBin: "trash").isEmpty)
        #expect(kerb.items[1].origin == .proposal(title: "Tidy"))

        let removed = kerb.remove(path: home.path("Library/Caches/a").path)
        #expect(removed?.name == "a")
        #expect(kerb.count == 1)
        kerb.removeAll(inBin: "caches")
        #expect(kerb.isEmpty)
    }

    @Test func refusesTrashKeptDeniedAndForeignItems() throws {
        try home.file(".ssh/id_ed25519")
        var keep = KeepList()
        keep.add(home.path("Library/Caches/c"))
        let keeping = PathPolicy(home: home.url, keep: keep)
        var kerb = KerbStore(directory: nil)

        guard case .refused = kerb.add(item(".Trash/old.dmg", source: "t"), bin: trashBin, policy: keeping) else {
            Issue.record("Trash item went on the kerb"); return
        }
        do { let outcome = kerb.add(item("Library/Caches/c"), bin: cachesBin, policy: keeping); #expect(outcome == .refused(PathPolicy.keptReason)) }
        guard case .refused = kerb.add(item(".ssh/id_ed25519"), bin: cachesBin, policy: keeping) else {
            Issue.record("denylisted item went on the kerb"); return
        }
        guard case .refused = kerb.add(item("Library/Caches/a", source: "nope"), bin: cachesBin, policy: keeping) else {
            Issue.record("item from an unknown source went on the kerb"); return
        }
        guard case .refused = kerb.add(item("Library/Caches/missing"), bin: cachesBin, policy: keeping) else {
            Issue.record("missing item went on the kerb"); return
        }
        #expect(kerb.isEmpty)
    }

    @Test func aFolderOnTheKerbCoversWhatsInsideIt() {
        var kerb = KerbStore(directory: nil)
        do { let outcome = kerb.add(item("Library/Caches/a/blob"), bin: cachesBin, policy: policy); #expect(outcome == .added) }
        do { let outcome = kerb.add(item("Library/Caches/a"), bin: cachesBin, policy: policy); #expect(outcome == .added) }
        #expect(kerb.items.map(\.name) == ["a"])
        guard case .refused = kerb.add(item("Library/Caches/a/blob"), bin: cachesBin, policy: policy) else {
            Issue.record("child of a folder on the kerb was added"); return
        }
    }

    @Test func survivesARelaunchAndTouchesNothingOnDisk() throws {
        var kerb = KerbStore(directory: support.url)
        kerb.add(item("Library/Caches/a"), bin: cachesBin, policy: policy, now: wholeSecond)
        kerb.add(item("Library/Caches/b"), bin: cachesBin, origin: .proposal(title: "Old builds"), policy: policy, now: wholeSecond)
        try kerb.save()

        let again = KerbStore(directory: support.url)
        #expect(again.items == kerb.items)
        #expect(again.loadProblem == nil)
        #expect(home.exists("Library/Caches/a/blob"))
        #expect(home.exists("Library/Caches/b/blob"))

        let json = try String(contentsOf: support.path(KerbStore.fileName), encoding: .utf8)
        #expect(json.contains("\"schemaVersion\":1"))
        #expect(json.contains("\"kind\":\"proposal\""))
    }

    @Test func validationDropsGoneKeptRefusedAndBinlessItemsAndSaysWhy() throws {
        var kerb = KerbStore(directory: nil)
        for name in ["a", "b", "c"] { kerb.add(item("Library/Caches/\(name)"), bin: cachesBin, policy: policy) }
        try home.file("Library/Caches/d")
        kerb.add(item("Library/Caches/d"), bin: cachesBin, policy: policy)
        try home.file("Library/Caches/e")
        kerb.add(item("Library/Caches/e"), bin: cachesBin, policy: policy)

        try FileManager.default.removeItem(at: home.path("Library/Caches/a"))             // gone
        var keep = KeepList()
        keep.add(home.path("Library/Caches/b"))                                              // kept
        // d is replaced by a link: no longer something policy will let be binned.
        try FileManager.default.removeItem(at: home.path("Library/Caches/d"))
        let outside = try TempDir()
        try home.link("Library/Caches/d", to: outside.url)
        let otherBins = [bin("caches", [CleanupSource(id: "c", name: "Caches", root: home.path("Library/Caches"))]),
                         trashBin]

        let drops = kerb.validate(bins: otherBins, policy: PathPolicy(home: home.url, keep: keep))
        let reasons = Dictionary(uniqueKeysWithValues: drops.map { ($0.item.name, $0.reason) })
        #expect(reasons["a"] == .gone)
        #expect(reasons["b"] == .kept)
        if case .refused = reasons["d"] {} else { Issue.record("expected d refused, got \(String(describing: reasons["d"]))") }
        #expect(reasons["c"] == nil)
        #expect(Set(kerb.items.map(\.name)) == ["c", "e"])

        // A bin that's gone from the street takes its items with it.
        let noBin = kerb.validate(bins: [trashBin], policy: policy)
        #expect(noBin.map(\.reason) == [.noBin, .noBin])
        #expect(kerb.isEmpty)
        #expect(home.exists("Library/Caches/c/blob"))
    }

    @Test func anUnreadableFileIsSetAsideNotOverwritten() throws {
        try Data("{ not json".utf8).write(to: support.path(KerbStore.fileName))
        let kerb = KerbStore(directory: support.url)
        #expect(kerb.isEmpty)
        #expect(kerb.loadProblem != nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: support.url.path)
        #expect(names.contains { $0.hasPrefix("kerb.unreadable-") })
        #expect(!names.contains(KerbStore.fileName))
    }

    @Test func aNewerSchemaIsRefused() throws {
        try Data(#"{"schemaVersion": 99, "savedAt": "2026-11-27T13:00:00Z", "items": []}"#.utf8)
            .write(to: support.path(KerbStore.fileName))
        let kerb = KerbStore(directory: support.url)
        #expect(kerb.loadProblem?.contains("99") == true)
    }
}
