import Foundation
import Testing
@testable import BinManCore

@Suite struct AppNamesTests {
    let root: TempDir
    init() throws { root = try TempDir() }

    @discardableResult
    func app(_ path: String, id: String) throws -> URL {
        let url = root.path(path)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"], format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }

    /// What LaunchServices would say: every app with the id, wherever it is.
    func namer(_ known: [String: [URL]], roots: [String] = ["Applications"]) -> AppNamer {
        let paths = Dictionary(uniqueKeysWithValues: known.map { ($0.key.lowercased(), $0.value.map(\.path)) })
        return AppNamer(roots: roots.map { root.path($0) }) { paths[$0.lowercased()] ?? [] }
    }

    @Test func anExactIDWhateverItsCase() throws {
        let paintbox = try app("Applications/Paintbox.app", id: "com.example.Paintbox")
        let found = namer(["com.example.Paintbox": [paintbox]]).names(for: ["com.example.paintbox", "COM.example.Paintbox", "com.example.Other", "Paintbox"])
        #expect(found.keys.sorted() == ["com.example.paintbox"])
        #expect(found["com.example.paintbox"]?.title == "Paintbox")
        #expect(found["com.example.paintbox"]?.appPath.hasSuffix("/Applications/Paintbox.app") == true)
    }

    @Test func theSameIDIsCheckedInTheAppItself() throws {
        // LaunchServices out of date: the app there now is somebody else's.
        let other = try app("Applications/Other.app", id: "com.example.Other")
        #expect(namer(["com.example.Paintbox": [other]]).names(for: ["com.example.Paintbox"]).isEmpty)
        #expect(namer(["com.example.Paintbox": [root.path("Applications/Gone.app")]]).names(for: ["com.example.Paintbox"]).isEmpty)
    }

    @Test func onlyAppsWhereAppsAreInstalled() throws {
        let build = try app("DerivedData/Paintbox.app", id: "com.example.Paintbox")
        #expect(namer(["com.example.Paintbox": [build]]).names(for: ["com.example.Paintbox"]).isEmpty)
    }

    @Test func helpersGoByTheAppTheyAreIn() throws {
        let paintbox = try app("Applications/Paintbox.app", id: "com.example.Paintbox")
        let updater = try app("Applications/Paintbox.app/Contents/Helpers/Updater.app", id: "org.example.Updater")
        try app("Applications/Paintbox.app/Contents/XPCServices/Draw.xpc", id: "com.example.Paintbox.draw")
        let n = namer(["com.example.Paintbox": [paintbox], "org.example.Updater": [updater]])
        let found = n.names(for: ["org.example.Updater", "com.example.Paintbox.draw", "com.example.Paintbox.notinside", "com.example.Paintboxing"])
        #expect(found.mapValues(\.title) == ["org.example.updater": "Paintbox", "com.example.paintbox.draw": "Paintbox"])
    }

    @Test func anUpdaterOnlyWhenTheAppHasOne() throws {
        let paintbox = try app("Applications/Paintbox.app", id: "com.example.Paintbox")
        let n = namer(["com.example.Paintbox": [paintbox]])
        #expect(n.names(for: ["com.example.Paintbox.ShipIt"]).isEmpty)
        try FileManager.default.createDirectory(at: paintbox.appendingPathComponent("Contents/Frameworks/Squirrel.framework"), withIntermediateDirectories: true)
        #expect(n.names(for: ["com.example.Paintbox.ShipIt"])["com.example.paintbox.shipit"]?.title == "Paintbox (updater)")
    }

    @Test func duplicates() throws {
        let a = try app("Applications/Paintbox.app", id: "com.example.Paintbox"), b = try app("Applications/Old/Paintbox copy.app", id: "com.example.Paintbox")
        #expect(namer(["com.example.Paintbox": [b, a]]).names(for: ["com.example.Paintbox"])["com.example.paintbox"]?.title == "Paintbox")
        // A helper two apps both carry is nobody's in particular.
        try app("Applications/Radio.app", id: "com.example.Radio")
        let one = try app("Applications/Paintbox.app/Contents/Helpers/H.app", id: "org.example.helper")
        let two = try app("Applications/Radio.app/Contents/Helpers/H.app", id: "org.example.helper")
        #expect(namer(["org.example.helper": [one, two]]).names(for: ["org.example.helper"]).isEmpty)
        // Unless it's installed by itself as well.
        let itself = try app("Applications/Helper.app", id: "org.example.helper")
        #expect(namer(["org.example.helper": [one, two, itself]]).names(for: ["org.example.helper"])["org.example.helper"]?.title == "Helper")
    }

    @Test func oddNames() throws {
        #expect(AppNamer.clean("Paint\u{202E}box\n") == "Paintbox")
        #expect(AppNamer.clean("\u{200B} \u{7}") == nil)
        #expect(AppNamer.clean("Ünïcode & “Friends” 画") == "Ünïcode & “Friends” 画")
        #expect(AppNamer.clean(String(repeating: "x", count: 500))?.count == 60)
        let odd = try app("Applications/Wéird & (Beta) 2.0.app", id: "com.example.odd")
        #expect(namer(["com.example.odd": [odd]]).names(for: ["com.example.odd"])["com.example.odd"]?.title == "Wéird & (Beta) 2.0")
    }

    @Test func whatIsWorthAskingAbout() {
        for id in ["com.example.Paintbox", "mega.thing", "us.zz-e2e.x_1", "com.apple.something"] { #expect(AppNamer.couldBeID(id), "\(id)") }
        for not in ["Adobe", "old.log", "a b.c", "..", "com..x", ".hidden", "cache.db", "Ünï.code", "x/y.z", "install.log.gz ", ""] { #expect(!AppNamer.couldBeID(not), "\(not)") }
        let asked = Asked()
        let namer = AppNamer(roots: []) { asked.note($0); return [] }
        #expect(namer.names(for: (0..<5_000).map { "x\($0).example" }).isEmpty)
        #expect(asked.count <= AppNamer.looked)
    }

    @Test func plainDescriptionsAreCaptionsOnly() {
        #expect(AppNamer.plainly("GeoServices", inBin: "caches") == "Maps and location")
        #expect(AppNamer.plainly("GeoServices", inBin: "logs") == nil)
        #expect(AppNamer.plainly("geoservices-old", inBin: "caches") == nil)
        #expect(AppNamer.plainly("DiagnosticReports", inBin: "logs") == "Crash reports")
    }

    /// Names are looked up by path; nothing about the item or what's saved changes.
    @Test func pathsStayAsTheyAre() throws {
        let caches = root.path("Library/Caches")
        try root.file("Library/Caches/com.example.Paintbox/blob")
        let category = bin("caches", [CleanupSource(id: "c", name: "Caches", root: caches)])
        var book = AppNameBook()
        book.set(["com.example.paintbox": AppName(title: "Paintbox", appPath: "/Applications/Paintbox.app")], for: category)
        // As a source spells its folder (a test's temporary folder has two spellings).
        let item = ScanItem(url: category.sources[0].root.appendingPathComponent("com.example.Paintbox"), bytes: 5, modified: nil, sourceID: "c")
        #expect(book.name(ofPath: item.path)?.title == "Paintbox")
        #expect(book.spoken(item.name, path: item.path) == "Paintbox, com.example.Paintbox")
        #expect(item.name == "com.example.Paintbox" && item.id == item.url)
        // Only right in that folder: not deeper, not elsewhere.
        #expect(book.name(ofPath: item.path + "/com.example.Paintbox") == nil)
        #expect(book.name(ofPath: root.path("Library/Other/com.example.Paintbox").path) == nil)
        #expect(book.spoken("x", path: "/x") == "x")
        // Other bins have no names; a later scan takes an uninstalled app's away.
        book.set(["com.example.paintbox": AppName(title: "Paintbox", appPath: "")], for: bin("xcode", [CleanupSource(id: "x", name: "X", root: root.path("X"))]))
        #expect(book.name(ofPath: root.path("X/com.example.Paintbox").path) == nil)
        book.set([:], for: category)
        #expect(book.name(ofPath: item.path) == nil)

        let folder = try TempDir()
        var kerb = KerbStore(directory: folder.url)
        kerb.add(item, bin: category, policy: PathPolicy(home: root.url))
        try kerb.save()
        let json = try String(contentsOf: folder.path(KerbStore.fileName), encoding: .utf8)
        #expect(json.contains("com.example.Paintbox") && !json.contains("Paintbox (") && !json.contains("title"))
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func note(_: String) { lock.withLock { n += 1 } }
        var count: Int { lock.withLock { n } }
    }
}
