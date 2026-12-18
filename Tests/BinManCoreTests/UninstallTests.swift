import Foundation
import Testing
@testable import BinManCore

/// Pretend signatures for fixture apps, by bundle path's last component.
struct FakeSigning: SigningReader {
    var byName: [String: AppSigning] = [:]
    func signing(ofBundleAt path: String) -> AppSigning { byName[(path as NSString).lastPathComponent] ?? AppSigning() }
}

/// A fake Mac: a home with a Library, and a fake Applications folder outside it.
final class UninstallMac {
    let home: TempDir
    let apps: TempDir
    var signing = FakeSigning()

    init() throws {
        home = try TempDir()
        apps = try TempDir()
        try home.dir("Library")
    }

    var root: URL { apps.url }

    /// Writes a minimal real app: Info.plist and the program it names.
    @discardableResult
    func app(_ relative: String, id: String?, name: String? = nil, executable: String? = "Main",
             inner: [(String, String)] = [], extra: [String: Any] = [:]) throws -> URL {
        let url = apps.path(relative)
        var info: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.2"]
        if let id { info["CFBundleIdentifier"] = id }
        if let name { info["CFBundleName"] = name }
        if let executable {
            info["CFBundleExecutable"] = executable
            try apps.file("\(relative)/Contents/MacOS/\(executable)", bytes: 8192)
        }
        info.merge(extra) { _, b in b }
        try apps.dir("\(relative)/Contents")
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        for (place, innerID) in inner {
            let innerInfo: [String: Any] = ["CFBundleIdentifier": innerID, "CFBundlePackageType": "APPL"]
            try apps.dir("\(relative)/\(place)/Contents")
            try PropertyListSerialization.data(fromPropertyList: innerInfo, format: .xml, options: 0)
                .write(to: url.appendingPathComponent("\(place)/Contents/Info.plist"))
        }
        return url
    }

    func library(_ relative: String, bytes: Int = 4096) throws { try home.file("Library/\(relative)", bytes: bytes) }
    func libraryDir(_ relative: String) throws { try home.file("Library/\(relative)/data", bytes: 4096) }

    var policy: PathPolicy { PathPolicy(home: home.url) }
    func appPolicy(keep: KeepList = KeepList(), own: String? = nil) -> AppBundlePolicy {
        AppBundlePolicy(roots: [root], keep: keep, signing: signing, ownBundlePath: own)
    }

    func plan(_ relative: String) throws -> UninstallPlan {
        let info = try appPolicy().check(apps.path(relative)).get()
        return UninstallPlanner(policy: policy, appFolders: [root] + MCPTools.vendorFolders(in: [root]), signing: signing)
            .plan(for: info, measure: true)
    }
}

extension UninstallPlan {
    func names(_ confidence: Leftover.Confidence? = nil) -> [String] {
        items.filter { confidence == nil || $0.confidence == confidence }.map(\.name).sorted()
    }
    var leftAloneNames: [String] { leftAlone.map { ($0.path as NSString).lastPathComponent }.sorted() }
}

// MARK: - The permission

@Suite struct AppBundlePolicyTests {
    let mac: UninstallMac
    init() throws { mac = try UninstallMac() }

    func refusal(_ url: URL, policy: AppBundlePolicy? = nil) -> UninstallRefusal? {
        if case .failure(let r) = (policy ?? mac.appPolicy()).check(url) { return r }
        return nil
    }

    @Test func aRealAppDirectlyInApplicationsOrOneVendorFolderDown() throws {
        let figma = try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        let ps = try mac.app("Adobe Photoshop 2025/Adobe Photoshop 2025.app", id: "com.adobe.Photoshop")
        let util = try mac.app("Utilities/Tool.app", id: "com.someone.tool")
        let deep = try mac.app("A/B/Deep.app", id: "com.someone.deep")
        let info = try mac.appPolicy().check(figma).get()
        #expect(info.bundleID == "com.figma.Desktop" && info.name == "Figma" && info.version == "1.2")
        #expect(refusal(ps) == nil)
        #expect(refusal(util) == nil) // third party in Utilities; Apple's are refused by the Apple check
        #expect(refusal(deep) == .notInApplications)
    }

    @Test func outsideEveryRootIsRefused() throws {
        let home = mac.home
        try home.file("Applications2/X.app/Contents/MacOS/Main")
        #expect(refusal(home.path("Applications2/X.app")) == .notInApplications)
        #expect(refusal(URL(fileURLWithPath: "/Volumes/Installer/X.app")) == .gone)
    }

    @Test func dotDotTricksAreRefused() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop")
        let sneaky = URL(fileURLWithPath: mac.root.path + "/../" + mac.root.lastPathComponent + "/Figma.app")
        guard case .link = refusal(sneaky) else { Issue.record("`..` accepted"); return }
        let other = try TempDir()
        try other.dir("x")
        let through = URL(fileURLWithPath: other.path("x").path + "/../../" + mac.root.lastPathComponent + "/Figma.app")
        guard case .link = refusal(through) else { Issue.record("`..` from elsewhere accepted"); return }
    }

    @Test func linksAndLinkedFoldersAreRefused() throws {
        let elsewhere = try TempDir()
        try elsewhere.file("Real.app/Contents/MacOS/Main")
        // A link in Applications to an app somewhere else.
        try FileManager.default.createSymbolicLink(at: mac.root.appendingPathComponent("Link.app"), withDestinationURL: elsewhere.path("Real.app"))
        guard case .link(let target) = refusal(mac.root.appendingPathComponent("Link.app")) else { Issue.record("link accepted"); return }
        #expect(target?.hasSuffix("Real.app") == true)
        // A linked folder on the way: Applications/Vendor -> elsewhere.
        try FileManager.default.createSymbolicLink(at: mac.root.appendingPathComponent("Vendor"), withDestinationURL: elsewhere.url)
        guard case .link = refusal(mac.root.appendingPathComponent("Vendor/Real.app")) else { Issue.record("linked folder accepted"); return }
        // And a link to a real app in Applications from elsewhere isn't a way in either.
        let figma = try mac.app("Figma.app", id: "com.figma.Desktop")
        try FileManager.default.createSymbolicLink(at: elsewhere.path("F.app"), withDestinationURL: figma)
        guard case .link = refusal(elsewhere.path("F.app")) else { Issue.record("link from outside accepted"); return }
    }

    @Test func anAliasIsExplainedNotFollowed() throws {
        let figma = try mac.app("Figma.app", id: "com.figma.Desktop")
        let other = try TempDir()
        let alias = other.path("Figma alias")
        let data = try figma.bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: alias)
        guard case .alias(let target) = refusal(alias) else { Issue.record("alias accepted"); return }
        #expect(target?.hasSuffix("Figma.app") == true)
    }

    @Test func notARealApp() throws {
        // A folder named .app full of someone's documents: no Info.plist, no program.
        try mac.apps.file("Documents.app/Letter.pages", bytes: 100)
        try mac.apps.file("Documents.app/Taxes.pdf", bytes: 100)
        #expect(refusal(mac.root.appendingPathComponent("Documents.app")) == .notABundle)
        // An Info.plist but no identifier, or no program.
        try mac.app("NoID.app", id: nil)
        #expect(refusal(mac.root.appendingPathComponent("NoID.app")) == .notABundle)
        try mac.app("NoExe.app", id: "com.x.noexe", executable: nil)
        #expect(refusal(mac.root.appendingPathComponent("NoExe.app")) == .notABundle)
        try mac.app("Framework.app", id: "com.x.fw", extra: ["CFBundlePackageType": "FMWK"])
        #expect(refusal(mac.root.appendingPathComponent("Framework.app")) == .notABundle)
        // Something in Applications that isn't an app at all.
        try mac.apps.file("Read Me.txt")
        try mac.apps.dir("Stuff")
        #expect(refusal(mac.root.appendingPathComponent("Read Me.txt")) == .notABundle)
        #expect(refusal(mac.root.appendingPathComponent("Stuff")) == .notABundle)
    }

    @Test func nestedAppsAreRefusedWithTheirOuterApp() throws {
        try mac.app("Xcode2.app", id: "com.x.xcode", inner: [("Contents/Developer/Applications/Sim.app", "com.x.sim")])
        try mac.apps.file("Xcode2.app/Contents/Developer/Applications/Sim.app/Contents/MacOS/Main")
        #expect(refusal(mac.root.appendingPathComponent("Xcode2.app/Contents/Developer/Applications/Sim.app")) == .nested("Xcode2"))
    }

    @Test func caseTricksNormaliseRatherThanSlipThrough() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop")
        let shouted = URL(fileURLWithPath: mac.root.path + "/FIGMA.APP")
        let info = try mac.appPolicy().check(shouted).get()
        #expect(info.path.hasSuffix("/Figma.app")) // spelled as on disk, and then checked as itself
        #expect(info.bundleID == "com.figma.Desktop")
    }

    @Test func applesBinMansAndKeptAppsAreRefused() throws {
        let fake = try mac.app("Safari.app", id: "com.apple.Safari")
        #expect(refusal(fake) == .apple)
        let signed = try mac.app("Signed.app", id: "com.vendor.signed")
        mac.signing.byName["Signed.app"] = AppSigning(isApple: true)
        #expect(refusal(signed) == .apple)
        let me = try mac.app("Bin Man.app", id: "uk.co.stevenmckinnon.binman")
        #expect(refusal(me) == .binMan)
        // Claiming Bin Man's identifier doesn't help, and nor does being this copy under another id.
        let other = try mac.app("Other.app", id: "com.other")
        #expect(refusal(other, policy: mac.appPolicy(own: other.path)) == .binMan)
        let kept = try mac.app("Kept.app", id: "com.kept")
        var keep = KeepList()
        keep.add(kept)
        #expect(refusal(kept, policy: mac.appPolicy(keep: keep)) == .kept("Kept"))
    }

    @Test func anAppTheUserCantMoveIsRefusedUpFront() throws {
        let locked = try mac.app("Locked.app", id: "com.locked")
        chmod(locked.path, 0o555)
        #expect(refusal(locked) == .needsAdmin)
        // inspect: everything else passes, so the leftovers-only tidy can be offered (never the app).
        let found = try mac.appPolicy().inspect(locked).get()
        #expect(!found.movable && found.info.bundleID == "com.locked")
        chmod(locked.path, 0o755)
        chmod(mac.root.path, 0o555)
        #expect(refusal(locked) == .needsAdmin)
        chmod(mac.root.path, 0o755)
    }

    /// Disks, faked: the app on another device from its root, a vendor folder on another device,
    /// and a read-only volume.
    struct FakeVolumes: VolumeFacts {
        var otherDevice: Set<String> = []
        var readOnly: Set<String> = []
        func device(of path: String) -> Int64? {
            otherDevice.contains { path.hasSuffix($0) } ? 99 : SystemVolumeFacts().device(of: path)
        }
        func isReadOnly(_ path: String) -> Bool { readOnly.contains { path.hasSuffix($0) } }
        func isWritable(_ path: String) -> Bool { SystemVolumeFacts().isWritable(path) }
    }

    @Test func anotherDiskOrAReadOnlyOneIsRefused() throws {
        let app = try mac.app("Mounted.app", id: "com.mounted")
        let vendored = try mac.app("Vendor Suite/Suite.app", id: "com.vendor.suite")
        func policy(_ volumes: FakeVolumes) -> AppBundlePolicy { AppBundlePolicy(roots: [mac.root], signing: mac.signing, volumes: volumes) }
        #expect(refusal(app, policy: policy(FakeVolumes(otherDevice: ["/Mounted.app"]))) == .otherVolume)
        #expect(refusal(app, policy: policy(FakeVolumes(readOnly: ["/Mounted.app"]))) == .readOnly)
        #expect(refusal(vendored, policy: policy(FakeVolumes(otherDevice: ["/Vendor Suite"]))) == .otherVolume)
        #expect(refusal(vendored, policy: policy(FakeVolumes(otherDevice: ["/Suite.app"]))) == .otherVolume)
        #expect(refusal(vendored, policy: policy(FakeVolumes())) == nil)
        // And neither gets the leftovers-only tidy: only "needs an administrator" does.
        guard case .failure(.otherVolume) = policy(FakeVolumes(otherDevice: ["/Mounted.app"])).inspect(app) else {
            Issue.record("inspect let another disk through"); return
        }
    }

    @Test func aSwapBetweenApprovalAndCollectionIsCaught() throws {
        let url = try mac.app("Figma.app", id: "com.figma.Desktop")
        let approved = ApprovedApp(try mac.appPolicy().check(url).get())
        #expect((try? mac.appPolicy().revalidate(approved).get()) != nil)
        // Replaced by another bundle with the very same identifier: a different folder.
        try FileManager.default.removeItem(at: url)
        try mac.app("Figma.app", id: "com.figma.Desktop")
        #expect(throws: UninstallRefusal.changed) { try mac.appPolicy().revalidate(approved).get() }
        // Same folder, but its Info.plist now claims to be something else.
        let fresh = ApprovedApp(try mac.appPolicy().check(url).get())
        let plist: [String: Any] = ["CFBundleIdentifier": "com.someone.else", "CFBundleExecutable": "Main"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        #expect(throws: UninstallRefusal.changed) { try mac.appPolicy().revalidate(fresh).get() }
        // Gone entirely.
        try FileManager.default.removeItem(at: url)
        #expect(throws: UninstallRefusal.gone) { try mac.appPolicy().revalidate(fresh).get() }
    }

    @Test func putBackOnlyIntoItsOwnApplicationsFolderNeverOverAnything() throws {
        let trash = try TempDir()
        try mac.app("Figma.app", id: "com.figma.Desktop")
        let inTrash = trash.path(".Trash/Figma.app")
        try trash.dir(".Trash")
        try FileManager.default.moveItem(at: mac.root.appendingPathComponent("Figma.app"), to: inTrash)
        let policy = mac.appPolicy()
        let original = mac.root.appendingPathComponent("Figma.app").path
        #expect(policy.mayPutBack(original: original, bundleID: "com.figma.Desktop", from: inTrash.path) == nil)
        #expect(policy.mayPutBack(original: original, bundleID: "com.other", from: inTrash.path) != nil)
        #expect(policy.mayPutBack(original: mac.home.path("Figma.app").path, bundleID: "com.figma.Desktop", from: inTrash.path) != nil)
        #expect(policy.mayPutBack(original: original, bundleID: "com.figma.Desktop", from: mac.home.path("x/Figma.app").path) != nil)
        #expect(policy.mayPutBack(original: mac.root.path + "/../Figma.app", bundleID: "com.figma.Desktop", from: inTrash.path) != nil)
    }
}

// MARK: - What goes with it

@Suite struct UninstallPlannerTests {
    let mac: UninstallMac
    init() throws { mac = try UninstallMac() }

    @Test func bundleIDMatchesAreConfident() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        for path in ["Application Support/com.figma.Desktop", "Caches/com.figma.Desktop", "Caches/com.figma.Desktop.ShipIt",
                     "HTTPStorages/com.figma.Desktop", "WebKit/com.figma.Desktop", "Saved Application State/com.figma.Desktop.savedState",
                     "Containers/com.figma.Desktop", "Application Scripts/com.figma.Desktop", "Logs/com.figma.Desktop"] {
            try mac.libraryDir(path)
        }
        try mac.library("Preferences/com.figma.Desktop.plist")
        try mac.library("Preferences/ByHost/com.figma.Desktop.0F1E2D3C-AAAA-BBBB-CCCC-123456789012.plist")
        try mac.library("LaunchAgents/com.figma.Desktop.agent.plist")
        try mac.library("Caches/com.figmaless.Other/x") // not a prefix at a dot
        let plan = try mac.plan("Figma.app")
        #expect(plan.names(.possible).isEmpty)
        #expect(plan.names(.confident).count == 12, "\(plan.names())")
        #expect(!plan.names().contains("com.figmaless.Other"))
        #expect(Set(plan.items.map(\.kind)).isSuperset(of: [.containers, .preferences, .webData, .launchAgents, .savedState, .scripts]))
        #expect(plan.items.allSatisfy { $0.bytes > 0 })
    }

    @Test func groupContainersByEntitlementOrTeamAndShared() throws {
        try mac.app("Notes Pro.app", id: "com.vendor.notespro")
        try mac.app("Notes Lite.app", id: "com.vendor.noteslite")
        mac.signing.byName["Notes Pro.app"] = AppSigning(teamID: "ABCDE12345", appGroups: ["group.com.vendor.shared", "ABCDE12345.com.vendor.notespro.widgets"],
                                                         verified: true)
        mac.signing.byName["Notes Lite.app"] = AppSigning(teamID: "ABCDE12345", appGroups: ["group.com.vendor.shared"], verified: true)
        try mac.libraryDir("Group Containers/group.com.vendor.shared")
        try mac.libraryDir("Group Containers/ABCDE12345.com.vendor.notespro.widgets")
        try mac.libraryDir("Group Containers/ABCDE12345.com.vendor.notespro")
        try mac.libraryDir("Group Containers/ZZZZZ99999.com.vendor.notespro") // another team's: not ours
        let plan = try mac.plan("Notes Pro.app")
        #expect(plan.names() == ["ABCDE12345.com.vendor.notespro", "ABCDE12345.com.vendor.notespro.widgets"])
        let shared = try #require(plan.leftAlone.first { $0.path.hasSuffix("group.com.vendor.shared") })
        #expect(shared.shared && shared.why.contains("Notes Lite"))
        #expect(plan.owners.contains("abcde12345.com.vendor.notespro"))
    }

    @Test func anAppWhoseIDIsAPrefixOfAnothersDoesntTakeTheOthers() throws {
        try mac.app("App.app", id: "com.foo.App")
        try mac.app("App Pro.app", id: "com.foo.App.Pro")
        try mac.libraryDir("Caches/com.foo.App")
        try mac.libraryDir("Caches/com.foo.App.Pro")
        try mac.libraryDir("Caches/com.foo.App.Pro.helper")
        try mac.libraryDir("Caches/com.foo.App.cache")
        #expect(try mac.plan("App.app").names() == ["com.foo.App", "com.foo.App.cache"])
        #expect(try mac.plan("App Pro.app").names() == ["com.foo.App.Pro", "com.foo.App.Pro.helper"])
    }

    @Test func aNameThatsAPrefixOfAnotherAppsName() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.app("Figma Beta.app", id: "io.someone.figmabeta", name: "Figma Beta")
        try mac.libraryDir("Application Support/Figma")
        try mac.libraryDir("Application Support/Figma Beta")
        #expect(try mac.plan("Figma.app").names() == ["Figma"])
        #expect(try mac.plan("Figma.app").names(.possible) == ["Figma"]) // by name: unticked
        #expect(try mac.plan("Figma Beta.app").names() == ["Figma Beta"])
    }

    @Test func twoAppsFromOneVendorShareTheMakersFolders() throws {
        try mac.app("Word.app", id: "com.vendor.Word")
        try mac.app("Excel.app", id: "com.vendor.Excel")
        try mac.libraryDir("Application Support/com.vendor")
        try mac.libraryDir("Application Support/Vendor")
        try mac.libraryDir("Caches/com.vendor.Word")
        let plan = try mac.plan("Word.app")
        #expect(plan.names() == ["com.vendor.Word"])
        #expect(plan.leftAloneNames == ["Vendor", "com.vendor"])
        #expect(plan.leftAlone.allSatisfy { $0.shared && $0.why.contains("Excel") })
        // With the other gone, the maker's folders are only possibly this one's.
        try FileManager.default.removeItem(at: mac.root.appendingPathComponent("Excel.app"))
        #expect(try mac.plan("Word.app").names(.possible) == ["Vendor", "com.vendor"])
        // But a suite maker's folder (Microsoft, Adobe, Google…) is never one app's, installed company or not.
        try mac.app("Code.app", id: "com.microsoft.VSCode")
        try mac.libraryDir("Application Support/Microsoft")
        let code = try mac.plan("Code.app")
        #expect(code.items.isEmpty && code.leftAloneNames == ["Microsoft"])
    }

    @Test func helpersInsideTheAppAreItsButElectronsGenericOnesArent() throws {
        try mac.app("Tool.app", id: "com.tool.App", inner: [
            ("Contents/Library/LoginItems/Tool Helper.app", "com.tool.LaunchHelper"),
            ("Contents/Frameworks/Tool Helper (GPU).app", "com.github.Electron.helper"),
        ])
        try mac.app("Other.app", id: "com.other.App", executable: "Electron")
        try mac.libraryDir("Containers/com.tool.LaunchHelper")
        try mac.libraryDir("Caches/com.github.Electron.helper")
        let plan = try mac.plan("Tool.app")
        #expect(plan.names() == ["com.tool.LaunchHelper"])
        #expect(plan.owners.contains("com.tool.launchhelper"))
    }

    @Test func aRenamedBundleStillMatchesByItsID() throws {
        try mac.app("My Old Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Caches/com.figma.Desktop")
        try mac.libraryDir("Application Support/Figma")
        let plan = try mac.plan("My Old Figma.app")
        #expect(plan.app.name == "Figma")
        #expect(plan.names(.confident) == ["com.figma.Desktop"])
        #expect(plan.names(.possible) == ["Figma"])
    }

    @Test func anotherCopyOfTheSameAppMeansItsDataIsShared() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop")
        try mac.app("Old/Figma.app", id: "com.figma.Desktop")
        try mac.libraryDir("Caches/com.figma.Desktop")
        let plan = try mac.plan("Figma.app")
        #expect(plan.items.isEmpty)
        #expect(plan.leftAlone.first?.shared == true)
    }

    @Test func shortOrGenericNamesNeverMatchWithoutTheID() throws {
        try mac.app("Notes.app", id: "com.indie.notes", name: "Notes")
        try mac.app("Zed.app", id: "dev.zed.Zed", name: "Zed")
        try mac.libraryDir("Application Support/Notes")
        try mac.libraryDir("Application Support/Zed")
        #expect(try mac.plan("Notes.app").items.isEmpty)
        #expect(try mac.plan("Zed.app").items.isEmpty) // three letters: too short to mean one app
    }

    @Test func privateThingsAreLeftAloneAndSaidSo() throws {
        try mac.app("Bitwarden.app", id: "com.bitwarden.desktop", name: "Bitwarden")
        try mac.libraryDir("Containers/com.bitwarden.desktop")
        try mac.libraryDir("Application Support/Bitwarden")
        try mac.libraryDir("Caches/com.bitwarden.desktop")
        let plan = try mac.plan("Bitwarden.app")
        #expect(plan.names() == ["com.bitwarden.desktop"]) // only its cache
        #expect(plan.leftAloneNames == ["Bitwarden", "com.bitwarden.desktop"])
        #expect(plan.sensitiveLeftAlone.count == 2)
    }

    @Test func aPasswordManagersOwnDataIsNeverOfferedWhateverItsCalled() throws {
        try mac.app("1Password.app", id: "com.1password.1password", inner: [("Contents/Library/LoginItems/L.app", "com.1password.1password-launcher")])
        mac.signing.byName["1Password.app"] = AppSigning(teamID: "2BUA8C4S2C", appGroups: ["2BUA8C4S2C.com.agilebits"])
        try mac.libraryDir("Group Containers/2BUA8C4S2C.com.agilebits")      // an old vault, not on the sensitive list
        try mac.libraryDir("Containers/com.1password.1password-launcher")
        try mac.libraryDir("Caches/com.1password.1password")
        try mac.library("Preferences/com.1password.1password.plist")
        let plan = try mac.plan("1Password.app")
        #expect(plan.names() == ["com.1password.1password", "com.1password.1password.plist"])
        #expect(plan.leftAloneNames == ["2BUA8C4S2C.com.agilebits", "com.1password.1password-launcher"])
        #expect(plan.leftAlone.allSatisfy { !$0.shared && $0.why.contains("password manager") })
    }

    @Test func aMakersFolderThatHoldsABrowserProfileIsNeverOffered() throws {
        try mac.app("Google Chrome.app", id: "com.google.Chrome", name: "Google Chrome")
        try mac.libraryDir("Application Support/Google/Chrome/Default")
        try mac.libraryDir("Caches/com.google.Chrome")
        let plan = try mac.plan("Google Chrome.app")
        #expect(plan.names() == ["com.google.Chrome"])
        #expect(plan.leftAlone.contains { $0.path.hasSuffix("Application Support/Google") })
        // And with no maker's-folder rule in the way, the holds-something-private rule still stops it.
        #expect(PathPolicy.holdsSensitive("Library/Application Support/Google") == "a browser profile")
        #expect(PathPolicy.holdsSensitive("Library/Application Support") != nil)
    }

    @Test func crashReportsByADistinctiveProgramName() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop", executable: "Figma")
        try mac.app("VS.app", id: "com.vs.code", executable: "Electron")
        try mac.app("Slack.app", id: "com.slack", executable: "Electron")
        try mac.library("Logs/DiagnosticReports/Figma-2026-01-02-101010.ips")
        try mac.library("Logs/DiagnosticReports/Figma_2026-01-02-101010_Mac.crash")
        try mac.library("Logs/DiagnosticReports/FigmaAgent-2026-01-02-101010.ips")
        try mac.library("Logs/DiagnosticReports/Electron-2026-01-02-101010.ips")
        #expect(try mac.plan("Figma.app").names() == ["Figma-2026-01-02-101010.ips", "Figma_2026-01-02-101010_Mac.crash"])
        #expect(try mac.plan("VS.app").items.isEmpty) // "Electron" is everybody's
    }

    @Test func launchAgentsThatRunSomethingInsideTheApp() throws {
        let app = try mac.app("Sync.app", id: "com.sync.App")
        let agent: [String: Any] = ["Label": "com.otherlabel.sync", "ProgramArguments": [app.path + "/Contents/MacOS/Main", "--agent"]]
        try mac.home.dir("Library/LaunchAgents")
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
            .write(to: mac.home.path("Library/LaunchAgents/com.otherlabel.sync.plist"))
        let stranger: [String: Any] = ["Label": "com.stranger", "Program": "/usr/local/bin/stranger"]
        try PropertyListSerialization.data(fromPropertyList: stranger, format: .xml, options: 0)
            .write(to: mac.home.path("Library/LaunchAgents/com.stranger.plist"))
        #expect(try mac.plan("Sync.app").names() == ["com.otherlabel.sync.plist"])
    }

    @Test func keptLeftoversStayAndAppleAndSystemOnesAreIgnored() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop")
        try mac.libraryDir("Caches/com.figma.Desktop")
        try mac.libraryDir("Application Support/com.figma.Desktop")
        try mac.libraryDir("Caches/com.apple.Safari")
        var keep = KeepList()
        keep.add(mac.home.path("Library/Application Support/com.figma.Desktop"))
        let info = try mac.appPolicy().check(mac.root.appendingPathComponent("Figma.app")).get()
        let plan = UninstallPlanner(policy: PathPolicy(home: mac.home.url, keep: keep), appFolders: [mac.root], signing: mac.signing)
            .plan(for: info)
        #expect(plan.names() == ["com.figma.Desktop"])
        #expect(plan.leftAlone.first?.why == PathPolicy.keptReason)
    }

    /// What's ticked when the card opens, per kind: an uninstall, and the leftovers-only tidy of
    /// an app that stays installed. Name-only matches are never ticked.
    @Test(arguments: [
        (LeftoverKind.caches, true, true), (.logs, true, true), (.savedState, true, true), (.crashReports, true, true),
        (.webData, true, true), (.preferences, true, false), (.launchAgents, true, false),
        (.applicationSupport, false, false), (.containers, false, false), (.groupContainers, false, false), (.scripts, false, false),
    ] as [(LeftoverKind, Bool, Bool)])
    func defaultTicksPerKind(kind: LeftoverKind, onUninstall: Bool, whenAppStays: Bool) {
        let confident = Leftover(path: "/h/Library/x/\(kind.rawValue)", kind: kind, confidence: .confident, evidence: "", bytes: 1)
        let possible = Leftover(path: "/h/Library/y/\(kind.rawValue)", kind: kind, confidence: .possible, evidence: "", bytes: 1)
        let app = AppBundleInfo(path: "/A/X.app", bundleID: "com.x", name: "X", version: nil, executable: nil, signing: AppSigning(),
                                device: 1, inode: 1, innerBundleIDs: [], names: ["X"])
        let plan = UninstallPlan(app: app, appBytes: 1, lastOpened: nil, items: [confident, possible], leftAlone: [])
        #expect(plan.defaultTicks(appStays: false) == (onUninstall ? [confident.path] : []))
        #expect(plan.defaultTicks(appStays: true) == (whenAppStays ? [confident.path] : []))
        #expect(kind.isData == !onUninstall)
        #expect(plan.data.count == (kind.isData ? 2 : 0))
    }

    @Test func docker5GBContainerIsDataAndUnticked() throws {
        try mac.app("Docker.app", id: "com.docker.docker")
        try mac.libraryDir("Containers/com.docker.docker")
        try mac.libraryDir("Caches/com.docker.docker")
        let plan = try mac.plan("Docker.app")
        let ticks = plan.defaultTicks(appStays: false)
        #expect(plan.data.map(\.name) == ["com.docker.docker"] && plan.data.first?.kind == .containers)
        #expect(ticks.count == 1 && ticks.first?.hasSuffix("Caches/com.docker.docker") == true)
        #expect(plan.dataBytes > 0)
    }

    @Test func leftoverPolicyOnlyOpensContainersForTheirOwnApp() throws {
        try mac.libraryDir("Containers/com.figma.Desktop")
        try mac.libraryDir("Containers/com.other.App")
        try mac.libraryDir("Group Containers/group.figma")
        let owners = ["com.figma.desktop", "group.figma"]
        let p = mac.policy
        #expect(LeftoverPolicy.mayBin(mac.home.path("Library/Containers/com.figma.Desktop"), owners: owners, policy: p).isAllowed)
        #expect(!LeftoverPolicy.mayBin(mac.home.path("Library/Containers/com.other.App"), owners: owners, policy: p).isAllowed)
        #expect(LeftoverPolicy.mayBin(mac.home.path("Library/Group Containers/group.figma"), owners: owners, policy: p).isAllowed)
        #expect(!LeftoverPolicy.mayBin(mac.home.path("Library/Containers"), owners: owners, policy: p).isAllowed)
        #expect(!LeftoverPolicy.mayBin(mac.home.path("Library/Containers/com.figma.Desktop/data"), owners: owners, policy: p).isAllowed)
        // And ordinary mayBin still refuses the container for everyone else.
        #expect(!p.mayBin(mac.home.path("Library/Containers/com.figma.Desktop")).isAllowed)
    }
}

// MARK: - The kerb, the lorry and put-back

@Suite struct UninstallKerbTests {
    let mac: UninstallMac
    let trash: TempDir
    init() throws {
        mac = try UninstallMac()
        trash = try TempDir()
    }

    final class Running: RunningAppProbe, @unchecked Sendable {
        var paths: Set<String> = []
        func processes(inside bundlePath: String) -> [Int32] { paths.contains(bundlePath) ? [4242] : [] }
        func processes(runningFrom path: String) -> [Int32] { paths.contains(path) ? [4242] : [] }
    }

    func setUp() throws -> UninstallPlan {
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Caches/com.figma.Desktop")
        try mac.libraryDir("Containers/com.figma.Desktop")
        try mac.library("Preferences/com.figma.Desktop.plist")
        return try mac.plan("Figma.app")
    }

    var bins: [CleanupCategory] { CleanupCategory.kerbBins(home: mac.home.url) }

    func lorry(_ running: RunningAppProbe = NothingRunning()) -> Lorry {
        Lorry(collector: Collector(policy: mac.policy, trasher: FakeTrasher(trashDir: trash.url), apps: mac.appPolicy(), running: running),
              bins: bins)
    }

    func putOut(_ plan: UninstallPlan, kerb: inout KerbStore) -> String? {
        kerb.putOutUninstall(app: ApprovedApp(plan.app), name: plan.app.name, appBytes: plan.appBytes, leftovers: plan.confident,
                             owners: plan.owners, apps: mac.appPolicy(), policy: mac.policy).group
    }

    @Test func theWholeRoundTripCollectAndPutBack() throws {
        let plan = try setUp()
        var kerb = KerbStore(directory: nil)
        let group = try #require(putOut(plan, kerb: &kerb))
        #expect(kerb.count == 4)
        #expect(kerb.uninstallGroups.map(\.title) == ["Uninstall Figma"])
        #expect(kerb.uninstallGroups.first?.appItem?.path == plan.app.path)
        #expect(kerb.validate(bins: bins, policy: mac.policy, apps: mac.appPolicy()).isEmpty)
        // Without the app permission, an app on the kerb can't even stay there.
        var copy = kerb
        #expect(copy.validate(bins: bins, policy: mac.policy).count == 4) // nor what goes with it

        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.collected.count == 4 && summary.failed.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: plan.app.path))
        let haul = try #require(history.latest)
        #expect(haul.uninstalls.map(\.app) == ["Figma"] && haul.uninstalls.first?.group == group)
        #expect(TrophyShelf.awards(history: history).map(\.trophy).contains(.screwdriver))

        let reports = PutBack(policy: mac.policy, mover: TestMover(), apps: mac.appPolicy()).run(haul, group: group)
        #expect(reports.allSatisfy { $0.outcome == .restored }, "\(reports.map(\.outcome))")
        #expect(reports.first?.item.uninstall?.role == .app) // the app first
        #expect(FileManager.default.fileExists(atPath: plan.app.path))
        #expect(mac.home.exists("Library/Containers/com.figma.Desktop"))
        // Without the mirror permission, the app stays in the Trash.
        var again = KerbStore(directory: nil)
        _ = putOut(try mac.plan("Figma.app"), kerb: &again)
        var h2 = HaulHistory(directory: nil)
        _ = lorry().collect(kerb: &again, history: &h2, trigger: .manual)
        let noApps = PutBack(policy: mac.policy, mover: TestMover()).run(try #require(h2.latest))
        #expect(noApps.first { $0.item.uninstall?.role == .app }?.outcome == .refused("Bin Man can't put apps back from here."))
    }

    @Test func aRunningAppStaysOnTheKerbWithItsThings() throws {
        let plan = try setUp()
        var kerb = KerbStore(directory: nil)
        _ = putOut(plan, kerb: &kerb)
        let running = Running()
        running.paths = [plan.app.path]
        var history = HaulHistory(directory: nil)
        let summary = lorry(running).collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.collected.isEmpty)
        #expect(summary.failed.count == 4)
        #expect(summary.failed.first { $0.item.uninstall?.role == .app }?.reason.contains("open") == true)
        #expect(kerb.count == 4)
        #expect(FileManager.default.fileExists(atPath: plan.app.path))
        #expect(mac.home.exists("Library/Caches/com.figma.Desktop"))
    }

    @Test func anAppSwappedAfterItWentOutIsRefusedAndNothingMoves() throws {
        let plan = try setUp()
        var kerb = KerbStore(directory: nil)
        _ = putOut(plan, kerb: &kerb)
        try FileManager.default.removeItem(atPath: plan.app.path)
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        let outcome = Collector(policy: mac.policy, trasher: FakeTrasher(trashDir: trash.url), apps: mac.appPolicy(),
                                running: NothingRunning()).trashApp(ApprovedApp(plan.app))
        #expect(outcome == .refused(UninstallRefusal.changed.reason))
        #expect(FileManager.default.fileExists(atPath: plan.app.path))
        // And validation takes it off with that reason.
        let drops = kerb.validate(bins: bins, policy: mac.policy, apps: mac.appPolicy())
        #expect(drops.first?.reason == .refused(UninstallRefusal.changed.reason))
        // What went with it comes off too: the app's still installed.
        #expect(drops.count == 4 && kerb.isEmpty)
        #expect(mac.home.exists("Library/Caches/com.figma.Desktop"))
    }

    @Test func leftoversDontGoWithoutTheirApp() throws {
        // Kept since: all of it comes off.
        let plan = try setUp()
        var kept = KerbStore(directory: nil)
        _ = putOut(plan, kerb: &kept)
        var keep = KeepList()
        keep.add(plan.app.url)
        let drops = kept.validate(bins: bins, policy: mac.policy, apps: mac.appPolicy(keep: keep))
        #expect(drops.first?.reason == .kept && kept.isEmpty)
        // Taken back in on its own: they wait while it's there, and go once it isn't.
        var kerb = KerbStore(directory: nil)
        _ = putOut(plan, kerb: &kerb)
        kerb.remove(path: plan.app.path)
        var history = HaulHistory(directory: nil)
        let first = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(first.collected.isEmpty && first.failed.count == 3 && kerb.count == 3)
        #expect(first.failed.allSatisfy { $0.problem.code == .waiting })
        try FileManager.default.removeItem(atPath: plan.app.path)
        // Once it's gone they go, except its container: with the app gone, whose that is can't be
        // worked out again from the app, and the kerb's own record of it isn't enough.
        let second = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(second.collected.count == 2 && second.failed.count == 1)
        #expect(second.failed.first?.item.path.hasSuffix("Containers/com.figma.Desktop") == true)
        #expect(mac.home.exists("Library/Containers/com.figma.Desktop"))
    }

    @Test func anAppRemovedBehindOurBackDropsOff() throws {
        let plan = try setUp()
        var kerb = KerbStore(directory: nil)
        _ = putOut(plan, kerb: &kerb)
        try FileManager.default.removeItem(atPath: plan.app.path)
        let drops = kerb.validate(bins: bins, policy: mac.policy, apps: mac.appPolicy())
        #expect(drops.map(\.reason) == [.gone])
        #expect(kerb.count == 3) // its leftovers can still go
    }

    @Test func takingAGroupBackInAndTheRecordRoundTrips() throws {
        let plan = try setUp()
        let records = try TempDir()   // held, so it's removed after the test and not before the kerb is saved into it
        var kerb = KerbStore(directory: records.url)
        let group = try #require(putOut(plan, kerb: &kerb))
        try kerb.save()
        let loaded = KerbStore(directory: kerb.fileURL?.deletingLastPathComponent())
        #expect(loaded.items.map(\.path) == kerb.items.map(\.path))
        #expect(loaded.items.map(\.origin) == kerb.items.map(\.origin))
        #expect(loaded.items.first?.uninstall?.approved == ApprovedApp(plan.app))
        kerb.removeGroup(group)
        #expect(kerb.isEmpty)
    }

    @Test func whatsLeftBehindIsRecordedAndSaid() throws {
        let plan = try setUp()
        var kerb = KerbStore(directory: nil)
        let data = plan.data
        #expect(data.map(\.name) == ["com.figma.Desktop"]) // the container
        _ = kerb.putOutUninstall(app: ApprovedApp(plan.app), name: plan.app.name, appBytes: plan.appBytes,
                                 leftovers: plan.items.filter { plan.defaultTicks(appStays: false).contains($0.path) },
                                 owners: plan.owners, leftBehind: data, apps: mac.appPolicy(), policy: mac.policy)
        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.collected.count == 3)
        #expect(mac.home.exists("Library/Containers/com.figma.Desktop")) // its data stayed
        let haul = try #require(history.latest)
        let left = haul.leftBehind(group: haul.uninstalls[0].group)
        #expect(left.paths == data.map(\.path) && left.bytes == data[0].bytes)
        #expect(Voice.Uninstall.uninstalled("Figma", leftBehind: left.bytes).contains("data"))
    }

    @Test func theLeftoversOnlyTidyOfAnAppHeCantMove() throws {
        let plan = try setUp()
        chmod(plan.app.path, 0o555)
        defer { chmod(plan.app.path, 0o755) }
        var kerb = KerbStore(directory: nil)
        let ticks = plan.defaultTicks(appStays: true)
        #expect(ticks.count == 1 && ticks.first?.hasSuffix("Caches/com.figma.Desktop") == true) // not prefs, not data
        let leftovers = plan.items.filter { ticks.contains($0.path) }
        let out = kerb.putOutLeftovers(app: plan.app, leftovers: leftovers, owners: plan.owners, apps: mac.appPolicy(), policy: mac.policy)
        #expect(out.outcome == .added)
        #expect(kerb.uninstallGroups.map(\.title) == ["Leftovers of Figma"])
        #expect(kerb.uninstallGroups.first?.appItem == nil && !kerb.contains(path: plan.app.path))
        // The app itself can never be put out this way, nor by the uninstall route.
        let sneak = kerb.putOutUninstall(app: ApprovedApp(plan.app), name: "Figma", appBytes: 1, leftovers: [], owners: [],
                                         apps: mac.appPolicy(), policy: mac.policy)
        #expect(sneak.outcome == .refused(UninstallRefusal.needsAdmin.reason))
        // Open: nothing goes.
        let running = Running()
        running.paths = [plan.app.path]
        var history = HaulHistory(directory: nil)
        var blocked = lorry(running).collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(blocked.collected.isEmpty && blocked.failed.first?.reason.contains("open") == true)
        running.paths = []
        blocked = lorry(running).collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(blocked.collected.count == 1)
        #expect(FileManager.default.fileExists(atPath: plan.app.path))
        let haul = try #require(history.latest)
        #expect(haul.uninstalls.first.map { UninstallTag.title(app: $0.app, leftoversOnly: $0.items.first?.uninstall?.isLeftoversOnly == true) } == "Leftovers of Figma")
        #expect(!TrophyShelf.awards(history: history).map(\.trophy).contains(.screwdriver))
        // An app Bin Man can move gets uninstalled properly, not tidied.
        chmod(plan.app.path, 0o755)
        var other = KerbStore(directory: nil)
        #expect(other.putOutLeftovers(app: plan.app, leftovers: leftovers, owners: plan.owners, apps: mac.appPolicy(), policy: mac.policy).outcome != .added)
    }

    @Test func theTrophiesComeFromHistoryAndPutBackDoesntCount() {
        var h = HaulHistory(directory: nil)
        let u = Haul.Uninstall(group: "g", app: "Big", bundleID: "com.big", role: .app)
        let l = Haul.Uninstall(group: "g", app: "Big", bundleID: "com.big", role: .leftover)
        h.record(Haul(date: wholeSecond, trigger: .manual, items: [
            Haul.Item(originalPath: "/A/Big.app", bytes: 900_000_000, trashPath: nil, binID: "uninstall", uninstall: u),
            Haul.Item(originalPath: "/h/Library/Caches/com.big", bytes: 200_000_000, trashPath: nil, binID: "uninstall", uninstall: l),
        ]))
        let won = TrophyShelf.awards(history: h).map(\.trophy)
        #expect(won.contains(.screwdriver) && won.contains(.removalVan))
        h.markRestored(haulID: h.latest!.id, originalPaths: ["/A/Big.app"])
        let after = TrophyShelf.awards(history: h).map(\.trophy)
        #expect(!after.contains(.screwdriver) && !after.contains(.removalVan))
    }
}

// MARK: - Head office has no new power

@Suite struct HeadOfficeUninstallTests {
    @Test func noProposalCanContainAPathOutsideHome() throws {
        let mac = try UninstallMac()
        try mac.app("Figma.app", id: "com.figma.Desktop")
        try mac.libraryDir("Containers/com.figma.Desktop")
        try mac.libraryDir("Caches/com.figma.Desktop")
        try mac.home.file("Applications/Mine.app/Contents/MacOS/Main") // an app inside home: still not proposable
        let tools = MCPTools(environment: ToolEnvironment(home: mac.home.url, supportDirectory: nil, appFolders: [mac.root]))
        let paths = [mac.home.path("Applications/Mine.app").path, mac.home.path("Applications/Mine.app/Contents").path,mac.root.appendingPathComponent("Figma.app").path, "/Applications/Safari.app", "/Applications",
                     "~/../../Applications/Figma.app", mac.home.path("Library/Containers/com.figma.Desktop").path,
                     mac.home.path("Library/Caches/com.figma.Desktop").path]
        let outcome = try #require(tools.call("propose_cleanup", arguments: [
            "title": "Sneaky", "summary": "s", "confidence": "high",
            "items": .array(paths.map { ["path": .string($0), "reason": "r"] }),
        ]))
        let items = outcome.result["items"]?.array ?? []
        let accepted = items.filter { $0["status"]?.string == "accepted" }.compactMap { $0["resolved_path"]?.string }
        #expect(accepted.count == 1) // only the cache
        // And a proposal ticked onto the kerb can't smuggle an app in by the drop route either.
        var kerb = KerbStore(directory: nil)
        let dropped = kerb.drop(mac.home.path("Applications/Mine.app"), bytes: 1, bins: CleanupCategory.kerbBins(home: mac.home.url),
                                policy: mac.policy, origin: .proposal(title: "x"))
        #expect(dropped.outcome != .added)
        #expect(accepted.allSatisfy { $0.hasPrefix(mac.home.url.path + "/") })
        // No tool can start an uninstall: none takes an app to the kerb, and the preview changes nothing.
        #expect(MCPTools.definitions.allSatisfy { !$0.name.contains("uninstall") || $0.name == "preview_uninstall" })
    }

    @Test func previewUninstallReadsButChangesNothing() throws {
        let mac = try UninstallMac()
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Caches/com.figma.Desktop")
        var env = ToolEnvironment(home: mac.home.url, supportDirectory: nil, appFolders: [mac.root])
        env.uninstallRoots = [mac.root]
        let tools = MCPTools(environment: env)
        let outcome = try #require(tools.call("preview_uninstall", arguments: ["app": "Figma"]))
        #expect(!outcome.isError)
        #expect(outcome.result["would_uninstall"] == true)
        #expect(outcome.result["items"]?.array?.count == 1)
        #expect(FileManager.default.fileExists(atPath: mac.root.appendingPathComponent("Figma.app").path))
        let apple = try #require(tools.call("preview_uninstall", arguments: ["app": "/System/Applications/Mail.app"]))
        #expect(apple.result["would_uninstall"] == false)
    }

    @Test func previewUninstallSaysNothingAboutAnywhereElse() throws {
        let mac = try UninstallMac()
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.app("Maker/Vendor.app", id: "com.maker.Vendor", name: "Vendor")
        let secret = try mac.home.file(".ssh/id_secret")
        try mac.home.link(".ssh/link.app", to: secret)
        try mac.home.file("Elsewhere/Secret.app/x")
        let alias = try secret.bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(alias, to: mac.home.path(".ssh/alias"))
        try mac.apps.link("Linked.app", to: mac.home.path("Elsewhere/Secret.app"))
        try URL.writeBookmarkData(alias, to: mac.root.appendingPathComponent("Alias.app"))
        try mac.apps.link("Sneaky", to: mac.home.path("Elsewhere"))
        var env = ToolEnvironment(home: mac.home.url, supportDirectory: nil, appFolders: [mac.root])
        env.uninstallRoots = [mac.root]
        let tools = MCPTools(environment: env)
        func answer(_ app: String) throws -> JSONValue { try #require(tools.call("preview_uninstall", arguments: ["app": .string(app)])).result }
        let root = mac.root.path, home = mac.home.url.path
        // There or not, a link, an alias or a file: the same answer.
        for path in ["~/.ssh/id_secret", "~/.ssh/missing", "~/.ssh/link.app", "~/.ssh/alias", "\(home)/Elsewhere/Secret.app", "/etc/hosts",
                     "\(root)/../x.app", "\(root)/Sneaky/Secret.app", "\(root)/Sneaky/Missing.app", "\(root)/a/b/Deep.app", "\(root)/notes.txt"] {
            let out = try answer(path)
            #expect(out["would_uninstall"] == false, "\(path)")
            #expect(out["why_not"]?.string == UninstallRefusal.notInApplications.reason, "\(path)")
        }
        // A link or an alias among the apps: said so, but not where it leads.
        #expect(try answer("\(root)/Linked.app")["why_not"]?.string == UninstallRefusal.link(nil).reason)
        #expect(try answer("\(root)/Alias.app")["why_not"]?.string == UninstallRefusal.alias(nil).reason)
        for name in ["\(root)/Linked.app", "\(root)/Alias.app", "Linked", "Alias"] {
            let text = try answer(name).compactString
            #expect(!text.contains("secret") && !text.contains("Elsewhere"), "\(text)")
        }
        // The real ones still are, by path, in a maker's folder and by name.
        for app in ["\(root)/Figma.app", "\(root)/Maker/Vendor.app", "Vendor"] { #expect(try answer(app)["would_uninstall"] == true, "\(app)") }
    }
}

// MARK: - His lines

@Suite struct UninstallVoiceTests {
    @Test func everyNewLineFitsTheBubble() {
        let name = "Figma Studio"   // a typical app name; longer ones wrap to a fourth line at worst
        let captured = Lines.capturing {
            _ = Voice.Projects.noFolders; _ = Voice.Projects.nothingOld
            _ = Voice.Projects.opinion(projects: 12, bytes: 123_400_000_000)
            _ = Voice.Projects.keptProject("shop-frontend"); _ = Voice.Projects.addedFolder("Developer")
            let u = Voice.Uninstall.self
            _ = u.foundLot(name, count: 14, bytes: 12_300_000_000); _ = u.appOnly(name); _ = u.running(name)
            _ = u.quitAsked(name); _ = u.stillRunning(name); _ = u.quit(name); _ = u.sharedLeftAlone(3)
            _ = u.putOut(name, count: 12); _ = u.uninstalled(name); _ = u.putBack(name)
            _ = u.notNow; _ = u.oneAtATime; _ = u.apple; _ = u.itsMe; _ = u.kept(name); _ = u.notABundle
            _ = u.summary(name, ticked: 310_000_000, data: 5_500_000_000, dataTicked: false)
            _ = u.summary(name, ticked: 5_810_000_000, data: 0, dataTicked: true)
            _ = u.summary(name, ticked: 5_810_000_000, data: 1_200_000_000, dataTicked: true)
            _ = u.summary(name, ticked: 310_000_000, data: 0, dataTicked: false)
            _ = u.cantMove(name); _ = u.leftoversOut(name, count: 12); _ = u.leftoversCleared(name)
            _ = u.uninstalled(name, leftBehind: 5_500_000_000)
            _ = u.otherVolume; _ = u.readOnly; _ = u.link(to: nil); _ = u.link(to: "/Applications/Figma.app")
            _ = u.needsAdmin; _ = u.notInApplications; _ = u.nested(in: "Xcode"); _ = u.gone; _ = u.changed; _ = u.sensitive
        }
        let all = captured.flatMap(\.options)
        #expect(all.count > 80)
        // Honest about the data: "stays" exactly when it isn't ticked.
        for line in Lines.capturing({ _ = Voice.Uninstall.summary("X", ticked: 1, data: 5_000_000_000, dataTicked: false) }).flatMap(\.options) {
            #expect(line.contains("stay"), "\(line)")
        }
        for line in Lines.capturing({ _ = Voice.Uninstall.summary("X", ticked: 1, data: 0, dataTicked: true) }).flatMap(\.options) {
            #expect(line.contains("data") && !line.contains("stay"), "\(line)")
        }
        for line in Lines.capturing({ _ = Voice.Uninstall.leftoversOut("X", count: 2); _ = Voice.Uninstall.leftoversCleared("X") }).flatMap(\.options) {
            #expect(!line.lowercased().contains("uninstall"), "\(line)")
        }
        for line in all { #expect(line.count <= Voice.bubbleLimit, "\(line.count): \(line)") }
        #expect(Voice.Quip.projects.count <= 120)
    }
}
