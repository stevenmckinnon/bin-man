import Foundation
import Testing
@testable import BinManCore

@Suite struct SelectAllTests {
    let root = "/Users/me/Library/Caches"

    func item(_ name: String, _ bytes: Int64 = 100, source: String = "a") -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: "\(root)/\(name)"), bytes: bytes, modified: nil, sourceID: source)
    }

    func out(_ path: String, bin: String = "caches", bytes: Int64 = 100) -> KerbItem {
        KerbItem(path: path, bytes: bytes, binID: bin, sourceID: "a", added: Date(), origin: .scan)
    }

    func category(_ id: String = "caches", sources: [String] = ["a"], isTrash: Bool = false) -> CleanupCategory {
        bin(id, sources.map { CleanupSource(id: $0, name: $0, root: URL(fileURLWithPath: root)) }, isTrash: isTrash)
    }

    @Test func noneSomeAll() {
        let items = [item("x", 300), item("y", 200), item("z", 100)]
        var t = TickTally(items, binID: "caches", kerb: KerbStore(items: []))
        #expect(t.state == .none && t.count == 3 && t.bytes == 600 && t.ticked == 0 && t.clickSelects)
        #expect(t.title() == "Select all · 3 items · \(Int64(600).bytesString)")
        #expect(t.spoken() == "Select all, 3 items, \(Int64(600).bytesString)")

        t = TickTally(items, binID: "caches", kerb: KerbStore(items: [out("\(root)/x", bytes: 300)]))
        #expect(t.state == .some && t.ticked == 1 && t.tickedBytes == 300)
        #expect(t.clickSelects, "mixed selects the rest")
        #expect(t.title() == "Select all · 1 of 3 selected · \(Int64(300).bytesString)")
        #expect(t.spoken(of: "DerivedData") == "Select all in DerivedData, 1 of 3 selected, \(Int64(300).bytesString)")
        #expect(t.spoken() == "Select all, 1 of 3 selected, \(Int64(300).bytesString)" && t.shortTitle == "Select all · 1 of 3 selected")

        t = TickTally(items, binID: "caches", kerb: KerbStore(items: items.map { out($0.path, bytes: $0.bytes) }))
        #expect(t.state == .all && !t.clickSelects)
        #expect(t.title() == "Deselect all · 3 items · \(Int64(600).bytesString)")
        #expect(t.shortTitle == "Deselect all")
    }

    @Test func nothingToSelect() {
        let t = TickTally([ScanItem](), binID: "caches", kerb: KerbStore(items: []))
        #expect(t.isEmpty && t.state == .none)
        #expect(TickTally([item("x", 0)], binID: "caches", kerb: KerbStore(items: [])).title() == "Select all · 1 item · Empty")
    }

    /// Out because of something else: not counted, so the checkbox can still reach "all", and not taken in.
    @Test func otherBinsAndUninstallsAreLeftAlone() {
        let items = [item("x"), item("y"), item("z")]
        var kerb = KerbStore(items: [out("\(root)/x", bin: KerbStore.uninstallBinID)])
        var t = TickTally(items, binID: "caches", kerb: kerb)
        #expect(t.state == .none && t.count == 2)
        kerb = KerbStore(items: [out("\(root)/x", bin: "packages"), out("\(root)/y"), out("\(root)/z")])
        t = TickTally(items, binID: "caches", kerb: kerb)
        #expect(t.state == .all && t.count == 2)
        #expect(Set(kerb.outOf(items, binID: "caches")) == ["\(root)/y", "\(root)/z"])
        kerb.remove(paths: kerb.outOf(items, binID: "caches"))
        #expect(kerb.items.map(\.binID) == ["packages"])
        #expect(kerb.binID(ofPath: "\(root)/x") == "packages" && kerb.binID(ofPath: "\(root)/y") == nil)
    }

    /// Their folder's out already, so the kerb would refuse them one by one.
    @Test func thingsWhoseFolderIsOutAreNotCounted() {
        let items = [item("deep/x"), item("deep/y"), item("z")]
        let kerb = KerbStore(items: [out("\(root)/deep", bin: "dropped")])
        #expect(TickTally(items, binID: "caches", kerb: kerb).count == 1)
        #expect(kerb.covers(path: "\(root)/deep/x/y") && !kerb.covers(path: "\(root)/deep") && !kerb.covers(path: "\(root)/deeper"))
    }

    @Test func sectionsAndTheBinShareTicks() {
        let items = [item("x", source: "a"), item("y", source: "b"), item("z", source: "b")]
        let result = ScanResult(category: category(sources: ["a", "b"]), items: items)
        let kerb = KerbStore(items: [out("\(root)/y"), out("\(root)/z")])
        let states = result.sections.map { TickTally($0.items, binID: "caches", kerb: kerb).state }
        #expect(states == [.none, .all])
        #expect(TickTally(result.putAllItems, binID: "caches", kerb: kerb).state == .some)
    }

    @Test func cappedListsCountWhatIsNotListed() {
        let items = (0..<700).map { item("a\($0)", source: "a") } + (0..<510).map { item("b\($0)", source: "b") }
        let two = ScanResult(category: category(sources: ["a", "b"]), items: items)
        #expect(two.unlisted(limit: 500) == 210)
        #expect(two.listedRows(limit: 500).count == 1000)
        #expect(TickTally(two.putAllItems, binID: "caches", kerb: KerbStore(items: [])).count == 1210)
        let one = ScanResult(category: category(), items: Array(items.prefix(700)))
        #expect(one.unlisted(limit: 500) == 200)
        // Every listed row ticked isn't all of it.
        let kerb = KerbStore(items: one.listedRows(limit: 500).map { out($0.path) })
        #expect(TickTally(one.putAllItems, binID: "caches", kerb: kerb).state == .some)
        #expect(SelectAllText.note(unlisted: 1200, crumbs: false).contains("Includes \(1200.formatted()) smaller things not listed"))
        #expect(SelectAllText.note(unlisted: 1, crumbs: false).contains("1 smaller thing not"))
        #expect(SelectAllText.note(unlisted: 0, crumbs: false).contains("Nothing moves until you collect"))
        #expect(ScanResult(category: category(), items: Array(items.prefix(500))).unlisted(limit: 500) == 0)
    }

    @Test func heldThingsNeverCount() {
        let held = ScanItem(url: URL(fileURLWithPath: "\(root)/h"), bytes: 1, modified: nil, sourceID: "a", hold: .system)
        let result = ScanResult(category: category(), items: [item("x")], held: [held])
        #expect(TickTally(result.putAllItems, binID: "caches", kerb: KerbStore(items: [])).count == 1)
        #expect(result.listedRows(limit: 500).map(\.name) == ["x"])
    }

    @Test func theTrashHasNoRowsToTick() {
        #expect(ScanResult(category: category("trash", isTrash: true), items: [item("x")]).listedRows(limit: 500).isEmpty)
    }

    @Test func movedOutIsCrumbsOnly() {
        func left(_ name: String, _ kind: LeftoverKind, _ rebuildable: Bool) -> ScanItem {
            ScanItem(url: URL(fileURLWithPath: "/Users/me/Library/\(name)"), bytes: 10, modified: nil, sourceID: "a",
                     leftover: .init(app: "com.example.Gone", appName: "Gone", kind: kind, rebuildable: rebuildable))
        }
        let crumbs = [left("Caches/com.example.Gone", .caches, true), left("Logs/com.example.Gone", .logs, true)]
        let data = [left("Application Support/com.example.Gone", .applicationSupport, false), left("Preferences/com.example.Gone.plist", .preferences, false)]
        let result = ScanResult(category: category(CleanupCategory.movedOutID), items: data + crumbs)
        func tally(_ kerb: [ScanItem]) -> TickTally {
            TickTally(result.putAllItems, binID: CleanupCategory.movedOutID, kerb: KerbStore(items: kerb.map { out($0.path, bin: CleanupCategory.movedOutID) }))
        }
        #expect(tally([]).title(crumbs: true) == "Select all crumbs · 2 items · \(Int64(20).bytesString)")
        #expect(tally(data).state == .none, "data ticked by hand doesn't half-tick the crumbs")
        #expect(tally(crumbs).state == .all, "nor does data left unticked")
        #expect(tally([crumbs[0]] + data).title(crumbs: true) == "Select all crumbs · 1 of 2 selected · \(Int64(10).bytesString)")
        #expect(tally(crumbs + data).spoken(crumbs: true).hasPrefix("Deselect all crumbs, 2 items"))
        // A shift-click, or Space on several rows, never sweeps data up.
        #expect(Set(result.tickableTogether(result.items)) == Set(crumbs))
        #expect(result.tickableTogether([data[0]]) == [data[0]])
        #expect(result.listedRows(limit: 500).count == 4)
    }

    @Test func rowsFollowTheList() {
        let items = [item("x", 300, source: "b"), item("y", 200, source: "a"), item("z", 100, source: "b")]
        #expect(ScanResult(category: category(sources: ["a", "b"]), items: items).listedRows(limit: 500).map(\.name) == ["y", "x", "z"])
        #expect(ScanResult(category: category(sources: ["b"]), items: items.filter { $0.sourceID == "b" }).listedRows(limit: 1).map(\.name) == ["x"])
        func project(_ p: String, _ bytes: Int64) -> ScanItem {
            ScanItem(url: URL(fileURLWithPath: "/Users/me/Developer/\(p)/node_modules\(bytes)"), bytes: bytes, modified: nil, sourceID: "a",
                     project: .init(project: "/Users/me/Developer/\(p)", lastWorked: .distantPast, relative: "node_modules", reason: ""))
        }
        let result = ScanResult(category: category(CleanupCategory.projectsID), items: [project("one", 50), project("two", 40), project("one", 30)])
        #expect(result.listedRows(limit: 500).map(\.bytes) == [50, 30, 40])
        #expect(result.unlisted(limit: 1) == 1)
    }

    @Test func fiftyThousandIsQuick() {
        let items = (0..<50_000).map { item("n\($0)") }
        let kerb = KerbStore(items: items.prefix(25_000).map { out($0.path) })
        let start = Date()
        let t = TickTally(items, binID: "caches", kerb: kerb)
        #expect(t.count == 50_000 && t.ticked == 25_000)
        // About 30 ms; generous for a busy CI machine's debug build.
        #expect(Date().timeIntervalSince(start) < 2)
    }
}
