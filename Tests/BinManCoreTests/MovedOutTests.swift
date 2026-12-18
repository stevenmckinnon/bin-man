import Foundation
import os
import Testing
@testable import BinManCore

/// What the system "knows", as a test says it does.
struct FakeFacts: InstalledFacts {
    var known: Set<String> = []
    var running: Set<String> = []
    var spotlight: Set<String> = []
    var answers = true
    func knowsApp(withID id: String) -> Bool { known.contains(id.lowercased()) }
    func runningIDs() -> Set<String> { running }
    func spotlightIDs() -> Set<String> { spotlight }
}

/// A pretend Mac with six apps installed, and whatever a test leaves in its Library.
final class MovedOutMac {
    let root: TempDir
    let home: URL
    var facts = FakeFacts()
    var keep = KeepList()
    static let old = Date().addingTimeInterval(-400 * 86_400)

    init() throws {
        root = try TempDir()
        home = try root.dir("home")
        for name in ["plugins", "agents", "helpers", "bin"] { try root.dir(name) }
        for n in 1...6 { try app("Filler \(n).app", id: "com.filler\(n).Thing\(n)") }
    }

    @discardableResult
    func app(_ name: String, id: String, in folder: String = "Applications") throws -> URL {
        let url = root.path(folder + "/" + name)
        try plist(url.appendingPathComponent("Contents/Info.plist"), ["CFBundleIdentifier": id])
        return url
    }

    func plist(_ url: URL, _ contents: [String: Any]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0).write(to: url)
    }

    /// A folder with a file in it, all of it last changed then.
    @discardableResult
    func left(_ relative: String, file: String = "data.bin", modified: Date = MovedOutMac.old, bytes: Int = 20_000) throws -> URL {
        try root.file("home/Library/\(relative)/\(file)", bytes: bytes, modified: modified)
        let top = home.appendingPathComponent("Library/\(relative)")
        var url = top.appendingPathComponent(file).deletingLastPathComponent()
        while url.path.count >= top.path.count {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            url.deleteLastPathComponent()
        }
        return top
    }

    @discardableResult
    func prefs(_ id: String, modified: Date = MovedOutMac.old) throws -> URL {
        try root.file("home/Library/Preferences/\(id).plist", modified: modified)
    }

    var world: InstalledWorld {
        InstalledWorld(appFolders: [root.path("Applications"), root.path("Caskroom")], commandFolders: [root.path("bin")],
                       pluginFolders: [root.path("plugins")], launchFolders: [root.path("agents")], helperFolders: [root.path("helpers")],
                       requiredFolders: [root.path("Applications")], facts: facts)
    }

    var policy: PathPolicy { PathPolicy(home: home, keep: keep, moveFacts: AlwaysMovable()) }
    func search() -> MovedOutSearch { MovedOutFinder(policy: policy, world: world).search() }
    var ids: [String] { search().apps.map(\.id) }
    var bins: [CleanupCategory] { CleanupCategory.kerbBins(home: home) }
    var bin: CleanupCategory { bins.first { $0.id == CleanupCategory.movedOutID }! }

    func result() async -> ScanResult {
        await DiskScanner(bins: [bin], policy: policy, installed: world).scan(bin)
    }
}

/// Records what it's asked to move, and moves it into a folder of the test's own.
final class RecordingTrasher: Trasher {
    let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
    func trash(_ url: URL) throws -> URL? { seen.withLock { $0.append(url.path) }; return nil }
    var paths: [String] { seen.withLock { $0 } }
}

@Suite struct MovedOutFinderTests {
    let mac: MovedOutMac
    init() throws { mac = try MovedOutMac() }

    static let gone = "com.gonesoft.Sketchette"

    @Test func aRemovedAppsThingsAreListedByKindAndGroup() async throws {
        for place in ["Caches", "Logs", "HTTPStorages", "Application Support", "WebKit", "Containers"] { try mac.left("\(place)/\(Self.gone)") }
        try mac.left("Saved Application State/\(Self.gone).savedState")
        try mac.root.file("home/Library/HTTPStorages/\(Self.gone).binarycookies", modified: MovedOutMac.old)
        try mac.prefs(Self.gone)
        try mac.left("Containers/\(Self.gone).Widget")
        let search = mac.search()
        #expect(search.problem == nil)
        let app = try #require(search.apps.first)
        #expect(search.apps.count == 1 && app.id == Self.gone && app.name == "Sketchette")
        #expect(app.items.count == 10)   // its extension's container is under it
        let rebuildable = Set(app.items.filter(\.rebuildable).map(\.place))
        #expect(rebuildable == [.caches, .logs, .httpStorages, .savedState])
        #expect(app.items.filter { $0.path.hasSuffix(".binarycookies") }.allSatisfy { !$0.rebuildable })

        let result = await mac.result()
        let group = try #require(result.leftoverGroups.first)
        #expect(group.rebuildable.count == 4 && group.data.count == 6)
        #expect(Set(result.putAllItems.map(\.url)) == Set(group.rebuildable.map(\.url)), "Put the crumbs out never takes data")
        let changed = try #require(group.lastChanged)
        #expect(abs(changed.timeIntervalSince(MovedOutMac.old)) < 5)
        #expect(result.category.safety == .review)
    }

    @Test func withNoCrumbsThereIsNothingForTheButton() async throws {
        try mac.left("Application Support/\(Self.gone)")
        try mac.prefs(Self.gone)
        let result = await mac.result()
        #expect(result.items.count == 2 && result.putAllItems.isEmpty)
        #expect(result.leftoverGroups.first?.rebuildable.isEmpty == true)
    }

    @Test(arguments: ["Sketchette", "com.gonesoft", "Gone Soft", "com.gonesoft.Sketch pad", "ABCDE12345.com.gonesoft.Sketchette",
                      "group.com.gonesoft.Sketchette", "com.gonesoft.data.db", "my.app.data", "com..gonesoft", "com.gonesoft.", "com.gonesoft.1234",
                      "com.gonesoft.8F2B1C34-9A77-4D0E-BC11-0123456789AB", "com.gonesoft.Sketchette.savedState.bak", "com.gonesoft.ske/tch"])
    func onlyExactReverseDNSNames(_ name: String) {
        #expect(MovedOutRules.bundleID(of: name, in: .applicationSupport) == nil)
    }

    @Test func suffixesComeOffOnlyWhereTheyBelong() {
        #expect(MovedOutRules.bundleID(of: "com.a.B.plist", in: .preferences) == "com.a.B")
        #expect(MovedOutRules.bundleID(of: "com.a.B", in: .preferences) == nil)
        #expect(MovedOutRules.bundleID(of: "com.a.B.plist", in: .caches) == nil)
        #expect(MovedOutRules.bundleID(of: "com.a.B.savedState", in: .savedState) == "com.a.B")
        #expect(MovedOutRules.bundleID(of: "com.a.B", in: .savedState) == nil)
        #expect(MovedOutRules.bundleID(of: "com.a.B.binarycookies", in: .httpStorages) == "com.a.B")
        #expect(MovedOutRules.bundleID(of: "com.a.B", in: .groupContainers) == nil)
    }

    @Test func neverGroupContainersLaunchAgentsOrCrashReports() throws {
        try mac.left("Group Containers/com.gonesoft.Sketchette")
        #expect(mac.ids.isEmpty)
        #expect(MovedOutRules.locate(relative: "Library/Group Containers/com.gonesoft.Sketchette") == nil)
        #expect(MovedOutRules.locate(relative: "Library/LaunchAgents/com.gonesoft.Sketchette.plist") == nil)
        #expect(MovedOutRules.locate(relative: "Library/Caches/com.gonesoft.Sketchette/inside") == nil)
    }

    // MARK: Anything that could be somebody's

    @Test func installedByExactIDWhateverTheCase() throws {
        try mac.app("Sketchette.app", id: "COM.GoneSoft.SKETCHETTE")
        try mac.left("Caches/\(Self.gone)")
        #expect(mac.ids.isEmpty)
    }

    @Test func inAVendorFolderOrACaskroom() throws {
        try mac.left("Caches/com.gonesoft.Sketchette")
        try mac.left("Caches/com.brewed.Kettle")
        #expect(mac.ids.count == 2)
        try mac.app("Suite.app", id: "com.gonesoft.Suite", in: "Applications/Gone Soft")
        try mac.app("Kettle.app", id: "com.brewed.Kettle", in: "Caskroom/something-else/1.2")
        #expect(mac.ids.isEmpty)
    }

    @Test func anAppLinkedFromAnotherDisk() throws {
        try mac.left("Caches/\(Self.gone)")
        let real = try mac.app("Sketchette.app", id: Self.gone, in: "OtherDisk")
        try mac.root.link("Applications/Sketchette.app", to: real)
        #expect(mac.ids.isEmpty)
        // …and a linked folder of apps.
        try FileManager.default.removeItem(at: mac.root.path("Applications/Sketchette.app"))
        #expect(mac.ids == [Self.gone])
        try mac.root.link("Applications/More apps", to: mac.root.path("OtherDisk"))
        #expect(mac.ids.isEmpty)
    }

    @Test func anAppOnAnExternalDiskLaunchServicesKnows() throws {
        try mac.left("Caches/\(Self.gone)")
        try mac.left("Caches/\(Self.gone).Helper")
        mac.facts.known = [Self.gone.lowercased()]
        #expect(mac.ids.isEmpty, "its helper's things are its own too")
    }

    @Test func runningOrIndexedBySpotlight() throws {
        try mac.left("Caches/\(Self.gone)")
        mac.facts.running = [Self.gone + ".Renderer"]
        #expect(mac.ids.isEmpty)
        mac.facts.running = []
        mac.facts.spotlight = ["com.gonesoft.Another"]
        #expect(mac.ids.isEmpty, "the maker has something, wherever it is")
    }

    @Test(arguments: ["Contents/Library/LoginItems/H.app", "Contents/XPCServices/S.xpc", "Contents/PlugIns/E.appex", "Contents/Frameworks/H.app",
                      "Contents/Library/SystemExtensions/X.systemextension", "Contents/Helpers/H.app", "Contents/Resources/H.app",
                      "Contents/Frameworks/Core.framework/Versions/Current/Helpers/H.app"])
    func aPartInsideAnInstalledApp(_ place: String) throws {
        try mac.left("Caches/org.partmaker.Widgety")
        #expect(mac.ids == ["org.partmaker.Widgety"])
        let part = mac.root.path("Applications/Filler 1.app/" + place)
        try mac.plist(part.appendingPathComponent("Contents/Info.plist"), ["CFBundleIdentifier": "org.partmaker.Widgety"])
        #expect(mac.ids.isEmpty)
    }

    @Test func aPhoneAppsIDIsReadToo() throws {
        try mac.left("Caches/\(Self.gone)")
        try mac.plist(mac.root.path("Applications/Phone.app/WrappedBundle/Info.plist"), ["CFBundleIdentifier": Self.gone])
        #expect(mac.ids.isEmpty)
    }

    @Test func plugInsLaunchAgentsAndHelpers() throws {
        try mac.left("Caches/\(Self.gone)")
        let plugin = mac.root.path("plugins/Gone Maker/Reverb.component")
        try mac.plist(plugin.appendingPathComponent("Contents/Info.plist"), ["CFBundleIdentifier": "com.gonesoft.reverb"])
        #expect(mac.ids.isEmpty)
        try FileManager.default.removeItem(at: mac.root.path("plugins/Gone Maker"))
        #expect(mac.ids == [Self.gone])
        try mac.plist(mac.root.path("agents/updater.plist"), ["Label": "com.gonesoft.updater"])
        #expect(mac.ids.isEmpty)
        try mac.plist(mac.root.path("agents/updater.plist"), ["Label": "x"])
        #expect(mac.ids == [Self.gone])
        // An agent whose program is in an app somewhere odd.
        let odd = try mac.app("Odd.app", id: "com.gonesoft.Odd", in: "Elsewhere")
        try mac.plist(mac.root.path("agents/updater.plist"), ["Label": "x", "ProgramArguments": [odd.path + "/Contents/MacOS/Main"]])
        #expect(mac.ids.isEmpty)
        try FileManager.default.removeItem(at: mac.root.path("agents/updater.plist"))
        try mac.root.file("helpers/com.gonesoft.helper")
        #expect(mac.ids.isEmpty)
    }

    @Test func aSharedMakerOrAnAppOfThatName() throws {
        try mac.left("Caches/com.filler1.SomethingElse")
        #expect(mac.ids.isEmpty, "com.filler1 has an app here")
        try mac.left("Caches/org.unrelated.Sketcher")
        #expect(mac.ids == ["org.unrelated.Sketcher"])
        try mac.app("Sketcher.app", id: "net.renamed.thing")
        #expect(mac.ids.isEmpty)
        try mac.left("Caches/org.tooly.Frobnicate")
        #expect(mac.ids == ["org.tooly.Frobnicate"])
        try mac.root.file("bin/frobnicate")
        #expect(mac.ids.isEmpty)
    }

    @Test func aTwoPartInstalledIDIsAMakerToo() throws {
        try mac.left("Caches/\(Self.gone)")
        try mac.app("Two.app", id: "com.gonesoft")
        #expect(mac.ids.isEmpty)
    }

    @Test(arguments: ["com.apple.Gone", "com.Apple.iCal", "is.workflow.my", "com.github.someone.App", "io.github.Someone.App", "uk.co.anybody.App",
                      "uk.co.stevenmckinnon.binman", "com.somebody.binman", "com.vercel.cli", "com.acme.tool.cli", "org.sparkle-project.Sparkle",
                      "com.crashlytics.data.mac", "com.todesktop.230313abc", "org.cups.PrintingPrefs", "com.acme.App.ShipIt", "org.swift.swiftpm"])
    func neverTheSystemsOrSharedNames(_ id: String) throws {
        try mac.left("Caches/\(id)")
        try mac.left("Application Support/\(id)")
        #expect(mac.ids.isEmpty)
        #expect(!MovedOutRules.mayBin(mac.home.appendingPathComponent("Library/Application Support/\(id)"), policy: mac.policy).isAllowed)
    }

    @Test(arguments: ["com.1password.1password", "com.bitwarden.desktop", "org.mozilla.firefox", "com.brave.Browser", "com.google.Chrome", "com.acme.PasswordBox",
                      "io.exodus.App", "com.acme.CoolWallet", "com.acme.fastmail", "it.bloop.airmail2", "org.whispersystems.signal-desktop",
                      "net.whatsapp.WhatsApp", "com.nordvpn.macos", "com.acme.SuperVPN", "com.bombich.ccc", "com.getdropbox.dropbox",
                      "com.acme.FolderSync", "com.backblaze.bzbmenu", "com.acme.Authenticator", "com.acme.Backups"])
    func neverPrivateApps(_ id: String) throws {
        try mac.left("Caches/\(id)")
        try mac.left("Containers/\(id)")
        #expect(mac.ids.isEmpty)
        #expect(!MovedOutRules.mayBin(mac.home.appendingPathComponent("Library/Containers/\(id)"), policy: mac.policy).isAllowed)
    }

    // MARK: Signs of life

    @Test func anythingRecentLeavesTheWholeMakerAlone() throws {
        try mac.left("Caches/\(Self.gone)")
        try mac.left("Application Support/\(Self.gone)", modified: Date().addingTimeInterval(-59 * 86_400))
        try mac.left("Caches/com.gonesoft.Another")
        try mac.left("Caches/org.other.Thingummy", modified: Date().addingTimeInterval(-61 * 86_400))
        #expect(mac.ids == ["org.other.Thingummy"])
    }

    @Test func aFileDeepInsideCountsAsDoesOneInGroupContainers() throws {
        try mac.left("Caches/\(Self.gone)", file: "a/b/c/old.bin")
        #expect(mac.ids == [Self.gone])
        try mac.root.file("home/Library/Caches/\(Self.gone)/a/b/c/new.bin")
        for folder in ["a/b/c", "a/b", "a", ""] {
            try FileManager.default.setAttributes([.modificationDate: MovedOutMac.old], ofItemAtPath: mac.home.path + "/Library/Caches/\(Self.gone)/\(folder)")
        }
        #expect(mac.ids.isEmpty)
        try FileManager.default.setAttributes([.modificationDate: MovedOutMac.old], ofItemAtPath: mac.home.path + "/Library/Caches/\(Self.gone)/a/b/c/new.bin")
        #expect(mac.ids == [Self.gone])
        try mac.root.dir("home/Library/Group Containers/ABCDE12345.com.gonesoft.shared")
        #expect(mac.ids.isEmpty, "a group container of the same maker changed today")
    }

    @Test func whatCantBeCheckedCountsAsRecent() throws {
        try mac.left("Caches/\(Self.gone)", file: "shut/data.bin")
        let shut = mac.home.path + "/Library/Caches/\(Self.gone)/shut"
        chmod(shut, 0o000)
        #expect(mac.ids.isEmpty)
        chmod(shut, 0o755)
        #expect(mac.ids == [Self.gone])
        var finder = MovedOutFinder(policy: mac.policy, world: mac.world)
        finder.limits.entries = 1
        #expect(finder.search().apps.isEmpty, "too much to look through")
    }

    @Test func aPreferencesFileAloneIsNotEnough() throws {
        try mac.prefs(Self.gone)
        #expect(mac.ids.isEmpty)
        try mac.left("Saved Application State/\(Self.gone).savedState")
        #expect(mac.ids == [Self.gone])
    }

    @Test func linksAreNeverListedOrFollowed() throws {
        let real = try mac.left("Elsewhere/stuff")
        try mac.root.link("home/Library/Caches/\(Self.gone)", to: real)
        try mac.root.link("home/Library/Preferences/\(Self.gone).plist", to: real.appendingPathComponent("data.bin"))
        #expect(mac.ids.isEmpty)
        // A place that's a link is left alone altogether.
        try mac.root.file("home/Away/com.linked.Thingy/data", modified: MovedOutMac.old)
        try mac.root.link("home/Library/Logs", to: mac.home.appendingPathComponent("Away"))
        #expect(mac.ids.isEmpty)
        #expect(!MovedOutRules.mayBin(mac.home.appendingPathComponent("Library/Logs/com.linked.Thingy"), policy: mac.policy).isAllowed)
    }

    // MARK: An index that can't be trusted

    @Test func tooFewAppsListsNothingAndSaysWhy() async throws {
        try mac.left("Caches/\(Self.gone)")
        for n in 1...2 { try FileManager.default.removeItem(at: mac.root.path("Applications/Filler \(n).app")) }
        #expect(mac.search().problem == .tooFewApps(4))
        let result = await mac.result()
        #expect(result.items.isEmpty && result.note?.contains("4 apps") == true)
    }

    @Test func anUnreadableFolderOrAppListsNothingAndSaysWhy() async throws {
        try mac.left("Caches/\(Self.gone)")
        #expect(mac.ids == [Self.gone])
        func unreadable() -> Bool { if case .unreadable? = mac.search().problem { true } else { false } }
        let apps = mac.root.path("Applications").path
        chmod(apps, 0o000)
        #expect(unreadable())
        let result = await mac.result()
        #expect(result.items.isEmpty && result.note?.contains("can't tell what's installed") == true)
        chmod(apps, 0o755)
        for shut in [try mac.root.dir("Applications/Vendor").path, mac.root.path("plugins").path, mac.root.path("agents").path,
                     mac.root.path("Applications/Filler 1.app/Contents").path] {
            chmod(shut, 0o000)
            #expect(unreadable(), "\(shut)")
            chmod(shut, 0o755)
        }
        #expect(mac.ids == [Self.gone])
        mac.facts.answers = false
        #expect(unreadable(), "LaunchServices doesn't even know Finder")
    }

    @Test func aMissingApplicationsFolderIsNotAnEmptyOne() throws {
        try mac.left("Caches/\(Self.gone)")
        var world = mac.world
        world.requiredFolders = [mac.root.path("Nowhere")]
        #expect(MovedOutFinder(policy: mac.policy, world: world).search().problem != nil)
    }

    @Test func withNoIndexNothingIsListed() async throws {
        try mac.left("Caches/\(Self.gone)")
        let result = await DiskScanner(bins: [mac.bin], policy: mac.policy).scan(mac.bin)
        #expect(result.items.isEmpty && result.note != nil)
    }

    // MARK: Keep, holds, and counting once

    @Test func keptThingsAreLeftOut() throws {
        let cache = try mac.left("Caches/\(Self.gone)")
        try mac.left("Application Support/\(Self.gone)")
        mac.keep.add(cache)
        #expect(mac.search().apps.flatMap(\.items).map(\.place) == [.applicationSupport])
        // Something kept inside keeps the whole.
        mac.keep.add(mac.home.appendingPathComponent("Library/Application Support/\(Self.gone)/data.bin"))
        #expect(mac.ids.isEmpty)
    }

    @Test func guardedContainersAreShownNotOffered() async throws {
        try mac.left("Containers/\(Self.gone)")
        try mac.left("Caches/\(Self.gone)")
        let guarded = PathPolicy(home: mac.home, moveFacts: SystemMoveFacts(realHome: mac.home, fullDiskAccess: false))
        let result = await DiskScanner(bins: [mac.bin], policy: guarded, installed: mac.world).scan(mac.bin)
        #expect(result.items.map { $0.leftover?.kind } == [.caches])
        let held = try #require(result.held.first)
        #expect(held.hold == .needsFullDiskAccess && held.leftover?.kind == .containers)
        #expect(result.leftoverGroups.first?.held.count == 1)
        var kerb = KerbStore(directory: nil)
        #expect(!kerb.add(held, bin: mac.bin, policy: guarded).added)
        // With access it's offered, as data.
        let open = PathPolicy(home: mac.home, moveFacts: SystemMoveFacts(realHome: mac.home, fullDiskAccess: true))
        let again = await DiskScanner(bins: [mac.bin], policy: open, installed: mac.world).scan(mac.bin)
        let container = try #require(again.items.first { $0.leftover?.kind == .containers })
        #expect(container.leftover?.rebuildable == false)
        #expect(kerb.add(container, bin: mac.bin, policy: open).added)
        #expect(!PathPolicy(home: mac.home).mayBin(container.url).isAllowed, "nobody else may bin a container")
    }

    @Test func cachesAndLogsLeaveThemToTheBinUnlessItsOff() async throws {
        try mac.left("Caches/\(Self.gone)")
        try mac.left("Logs/\(Self.gone)")
        try mac.left("Caches/com.filler1.Thing1")
        let all = CleanupCategory.catalog(home: mac.home)
        let on = await collect(DiskScanner(bins: all, policy: mac.policy, installed: mac.world))
        #expect(on["caches"]?.items.map(\.name) == ["com.filler1.Thing1"])
        #expect(on["logs"]?.items.isEmpty == true)
        #expect(on[CleanupCategory.movedOutID]?.items.count == 2)
        let off = all.filter { $0.id != CleanupCategory.movedOutID }
        let without = await collect(DiskScanner(bins: off, policy: mac.policy, installed: mac.world))
        #expect(without["caches"]?.items.count == 2 && without["logs"]?.items.count == 1)
    }

    @Test func lastScanRemembersWhoseItWas() async throws {
        try mac.left("Caches/\(Self.gone)")
        let result = await mac.result()
        let restored = LastScanFile(results: [result]).results(for: [mac.bin])
        #expect(restored.first?.items.first?.leftover == result.items.first?.leftover)
        #expect(restored.first?.leftoverGroups.first?.name == "Sketchette")
    }

    @Test func headOfficeReadsTheSameAnswer() throws {
        try mac.left("Caches/\(Self.gone)")
        try mac.left("Application Support/Mystery Program")
        var env = ToolEnvironment(home: mac.home, supportDirectory: nil, appFolders: [mac.root.path("Applications")])
        env.installed = mac.world
        let out = try #require(MCPTools(environment: env).call("find_app_leftovers", arguments: [:]))
        let items = out.result["items"]?.array ?? []
        #expect(items.count == 2)
        for item in items {
            let inBin = item["path"]?.string?.contains(Self.gone) == true
            #expect((item["in_moved_out_bin"] == true) == inBin)
        }
        #expect(out.result["moved_out_bin"]?["apps"]?.array?.first?["id"] == .string(Self.gone))
        // What a plug-in shows is installed, the tool knows too.
        try mac.plist(mac.root.path("plugins/R.component/Contents/Info.plist"), ["CFBundleIdentifier": Self.gone])
        let after = try #require(MCPTools(environment: env).call("find_app_leftovers", arguments: [:]))
        #expect(after.result["items"]?.array?.count == 1)
    }

    @Test func friendlyNames() {
        #expect(MovedOutRules.friendlyName("com.acme.SketchPad") == "SketchPad")
        #expect(MovedOutRules.friendlyName("com.acme.sketch-pad.macos") == "Sketch pad")
        #expect(MovedOutRules.friendlyName("org.jd.launcher") == "Jd")
        #expect(MovedOutRules.friendlyName("com.app.mac") == "com.app.mac")
    }

    @Test func hisLinesFit() {
        let lines = Lines.capturing {
            _ = Voice.MovedOut.nothing; _ = Voice.MovedOut.kept("Sketchette Professional"); _ = Voice.binOpinion(CleanupCategory.movedOutID)
        }.flatMap(\.options)
        #expect(lines.count >= 9)
        for line in lines { #expect(line.count <= Voice.bubbleLimit, "\(line)") }
        #expect(Voice.Quip.movedOut.count <= 120)
        #expect(Voice.MovedOut.unplugged == "An app on a disk that isn't plugged in can look like it's gone.")
    }
}

@Suite struct MovedOutCollectionTests {
    let mac: MovedOutMac
    let trasher = RecordingTrasher()
    static let gone = "com.gonesoft.Sketchette"

    init() throws { mac = try MovedOutMac() }

    func put() async throws -> KerbStore {
        let result = await mac.result()
        var kerb = KerbStore(directory: nil)
        for item in result.items { #expect(kerb.add(item, bin: mac.bin, policy: mac.policy).added) }
        #expect(kerb.validate(bins: mac.bins, policy: mac.policy).isEmpty)
        return kerb
    }

    func collectNow(_ kerb: inout KerbStore, guarded: Bool = true) -> Lorry.Summary {
        var history = HaulHistory(directory: nil)
        let lorry = Lorry(collector: Collector(policy: mac.policy, trasher: trasher, movedOut: guarded ? MovedOutGuard(world: mac.world) : nil), bins: mac.bins)
        return lorry.collect(kerb: &kerb, history: &history, trigger: .manual)
    }

    @Test func stillGoneGoesToTheTrash() async throws {
        let cache = try mac.left("Caches/\(Self.gone)")
        let container = try mac.left("Containers/\(Self.gone)")
        var kerb = try await put()
        #expect(kerb.count == 2)
        let summary = collectNow(&kerb)
        #expect(summary.collected.count == 2 && kerb.isEmpty)
        #expect(Set(trasher.paths) == [cache.path, container.path])
    }

    @Test func installedAgainStaysOnTheKerbWithTheReason() async throws {
        try mac.left("Caches/\(Self.gone)")
        var kerb = try await put()
        try mac.app("Sketchette.app", id: Self.gone)
        let summary = collectNow(&kerb)
        #expect(summary.collected.isEmpty && trasher.paths.isEmpty && kerb.count == 1)
        #expect(kerb.items.first?.lastProblem?.code == .changed)
        #expect(kerb.items.first?.lastProblem?.message.contains("installed") == true)
    }

    @Test func knownOnAnotherDiskOrRunningSince() async throws {
        try mac.left("Caches/\(Self.gone)")
        var kerb = try await put()
        mac.facts.known = [Self.gone.lowercased()]
        #expect(collectNow(&kerb).failed.count == 1)
        mac.facts.known = []
        mac.facts.running = ["com.gonesoft.Helper"]
        #expect(collectNow(&kerb).failed.count == 1)
        #expect(trasher.paths.isEmpty)
    }

    @Test func changedSinceOrAnIndexThatCantBeRead() async throws {
        try mac.left("Caches/\(Self.gone)")
        var kerb = try await put()
        let apps = mac.root.path("Applications").path
        chmod(apps, 0o000)
        #expect(collectNow(&kerb).failed.first?.problem.code == .refused)
        chmod(apps, 0o755)
        try mac.root.file("home/Library/Caches/\(Self.gone)/new.bin")
        #expect(collectNow(&kerb).failed.first?.problem.code == .changed)
        #expect(trasher.paths.isEmpty)
    }

    @Test func withoutTheCheckNothingMoves() async throws {
        try mac.left("Caches/\(Self.gone)")
        var kerb = try await put()
        #expect(collectNow(&kerb, guarded: false).failed.count == 1)
        #expect(trasher.paths.isEmpty)
    }

    @Test func aKerbFileCantSmuggleAnythingElseThrough() throws {
        // An installed app's container, a group container, a file inside, another place: as if kerb.json said so.
        let support = mac.bin.sources.first { $0.name == "Application Support" }!, containers = mac.bin.sources.first { $0.name == "Containers" }!
        try mac.left("Containers/com.filler1.Thing1")
        try mac.left("Group Containers/com.gonesoft.Sketchette")
        try mac.left("Application Support/\(Self.gone)", file: "inner/data.bin")
        try mac.left("Application Support/Plain Name")
        try mac.left("Application Support/com.1password.1password")
        let tries: [(String, String)] = [
            ("Containers/com.filler1.Thing1", containers.id), ("Group Containers/com.gonesoft.Sketchette", containers.id),
            ("Application Support/\(Self.gone)/inner", support.id), ("Application Support/Plain Name", support.id),
            ("Application Support/com.1password.1password", support.id), ("Application Support/\(Self.gone)", containers.id),
        ]
        var kerb = KerbStore(items: tries.map {
            KerbItem(path: mac.home.path + "/Library/" + $0.0, bytes: 1, binID: mac.bin.id, sourceID: $0.1, added: Date(), origin: .scan)
        })
        let summary = collectNow(&kerb)
        #expect(summary.collected.isEmpty && trasher.paths.isEmpty)
    }

    @Test func swappedForALinkSince() async throws {
        let cache = try mac.left("Caches/\(Self.gone)")
        var kerb = try await put()
        let elsewhere = try mac.left("Elsewhere/precious")
        try FileManager.default.removeItem(at: cache)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: elsewhere)
        #expect(collectNow(&kerb).collected.isEmpty && trasher.paths.isEmpty)
    }

    @Test func droppedAndProposedThingsNeverJoinThisBin() throws {
        let folder = try mac.left("Application Support/\(Self.gone)")
        var kerb = KerbStore(directory: nil)
        #expect(kerb.drop(folder, bytes: 1, bins: mac.bins, policy: mac.policy).binID == CleanupCategory.droppedID)
        let container = try mac.left("Containers/\(Self.gone)")
        #expect(kerb.drop(container, bytes: 1, bins: mac.bins, policy: mac.policy).binID == nil)
    }

    @Test func theStreetHasElevenBinsInOrder() {
        let ids = CleanupCategory.catalog(home: mac.home).map(\.id)
        #expect(ids == ["caches", "logs", "xcode", "packages", "aitools", "projects", "leftovers", "downloads", "bigfiles", "backups", "trash"])
    }
}
