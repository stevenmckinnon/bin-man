import Foundation
import Testing
@testable import BinManCore

/// Whose is it? An app's bundle id, its parts' ids and its groups are its own claims, not proof:
/// one app's uninstall must never take what another app (or Apple) has.
@Suite struct UninstallMatchingTests {
    let mac: UninstallMac
    init() throws { mac = try UninstallMac() }

    func info(id: String, path: String = "/nowhere/Odd.app") -> AppBundleInfo {
        AppBundleInfo(path: path, bundleID: id, name: "Odd", version: nil, executable: "Odd", signing: AppSigning(),
                      device: 1, inode: 1, innerBundleIDs: [], names: ["Odd"])
    }

    func planner() -> UninstallPlanner {
        UninstallPlanner(policy: mac.policy, appFolders: [mac.root] + MCPTools.vendorFolders(in: [mac.root]), signing: mac.signing)
    }

    // MARK: Apple's

    @Test func applesNamespaceIsntAnAppsHoweverItsSpelled() throws {
        for (file, id) in [("A.app", "com.apple"), ("B.app", "COM.Apple"), ("C.app", "com..apple.thing"), ("D.app", "com.apple.")] {
            try mac.app(file, id: id)
            let checked = mac.appPolicy().check(mac.root.appendingPathComponent(file))
            guard case .failure(.apple) = checked else {
                Issue.record("\(id) wasn't refused as Apple's: \(checked)")
                continue
            }
        }
        // And should one ever get as far as the planner, Apple's things are still nobody's.
        try mac.library("Preferences/com.apple.Safari.plist")
        try mac.libraryDir("Caches/com.apple.Music")
        try mac.libraryDir("Containers/com.apple.mail")
        try mac.libraryDir("Group Containers/ABCDE12345.com.apple.notes")
        for id in ["com.apple", "COM.APPLE", "com..apple"] {
            let plan = planner().plan(for: info(id: id))
            #expect(plan.items.isEmpty, "\(id): \(plan.names())")
            #expect(plan.owners.isEmpty, "\(id): \(plan.owners)")
        }
    }

    // MARK: Ids too short to mean one app

    @Test func shortAndOneWordIDsDontClaimOtherAppsThings() throws {
        try mac.app("Signal.app", id: "org.whispersystems.signal-desktop", name: "Signal")
        try mac.app("Chrome.app", id: "com.google.Chrome", name: "Google Chrome")
        try mac.app("Pro.app", id: "com.indie.Pro", name: "Indie Pro")
        try mac.library("Preferences/com.google.Chrome.plist")
        try mac.libraryDir("Caches/com.google")
        try mac.libraryDir("Caches/com.figma.Desktop")
        try mac.libraryDir("Application Support/Signal")
        try mac.libraryDir("Caches/com.indie")
        try mac.libraryDir("Caches/com.indie.Thing")
        try mac.libraryDir("Caches/com.loner")
        try mac.libraryDir("Caches/com.loner.Thing")
        // One part: a name, not an id. "com" owns nothing, nor does "Signal" own Signal's folder.
        for id in ["com", "Signal", "org"] {
            #expect(planner().plan(for: info(id: id)).items.isEmpty, "\(id)")
        }
        // A maker many share is nobody's in particular.
        #expect(planner().plan(for: info(id: "com.google")).items.isEmpty)
        // Two parts: only exactly, and shared once anything else from that maker is installed.
        let loner = planner().plan(for: info(id: "com.loner"))
        #expect(loner.names() == ["com.loner"])
        let indie = planner().plan(for: info(id: "com.indie"))
        #expect(indie.items.isEmpty)
        #expect(indie.leftAlone.first { $0.path.hasSuffix("Caches/com.indie") }?.shared == true)
    }

    // MARK: Helpers and groups other apps use too

    @Test func aHelperAnotherInstalledAppCarriesIsShared() throws {
        try mac.app("A.app", id: "com.maker.A", inner: [("Contents/Library/LoginItems/Helper.app", "com.maker.Helper")])
        try mac.app("B.app", id: "com.maker.B", inner: [("Contents/Library/LoginItems/Helper.app", "com.maker.Helper")])
        try mac.library("Preferences/com.maker.Helper.plist")
        try mac.library("LaunchAgents/com.maker.Helper.plist")
        try mac.libraryDir("Caches/com.maker.A")
        let plan = try mac.plan("A.app")
        #expect(plan.names() == ["com.maker.A"])
        let shared = plan.leftAlone.filter { $0.path.contains("com.maker.Helper") }
        #expect(shared.count == 2 && shared.allSatisfy { $0.shared && $0.why == "Shared with B." }, "\(plan.leftAlone)")
    }

    @Test func aCodeHostIsntOneMaker() throws {
        // Two strangers on com.github: one's helper isn't the other's.
        try mac.app("Tool.app", id: "com.github.someone.Tool", inner: [
            ("Contents/Frameworks/Tool Helper.app", "com.github.Electron.helper"),
            ("Contents/Library/LoginItems/Other.app", "com.github.stranger.Thing"),
        ])
        try mac.libraryDir("Caches/com.github.Electron.helper")
        try mac.libraryDir("Caches/com.github.stranger.Thing")
        try mac.libraryDir("Caches/com.github.someone.Tool")
        try mac.libraryDir("Caches/com.github")
        let plan = try mac.plan("Tool.app")
        #expect(plan.names() == ["com.github.someone.Tool"])
        #expect(!plan.owners.contains("com.github.electron.helper"))
    }

    @Test func aGroupAnotherAppsExtensionUsesIsShared() throws {
        try mac.app("Notes.app", id: "com.vendor.notes")
        try mac.app("Widgets.app", id: "com.vendor.widgets", name: "Widgets", inner: [("Contents/PlugIns/W.appex", "com.vendor.widgets.w")])
        mac.signing.byName["Notes.app"] = AppSigning(teamID: "ABCDE12345", appGroups: ["group.com.vendor.notes"])
        // Only the other app's extension says it uses the group, not the app itself.
        mac.signing.byName["W.appex"] = AppSigning(teamID: "ABCDE12345", appGroups: ["group.com.vendor.notes"])
        try mac.libraryDir("Group Containers/group.com.vendor.notes")
        let plan = try mac.plan("Notes.app")
        #expect(plan.items.isEmpty, "\(plan.names())")
        let shared = try #require(plan.leftAlone.first)
        #expect(shared.shared && shared.why.contains("Widgets"))
    }

    @Test func aGroupOnlyTheAppsOwnWordVouchesForIsNeverTakenByTheDataSwitch() throws {
        try mac.app("Crafty.app", id: "com.crafty.app")
        // Unsigned, or signed by nobody Apple vouches for: it can say it's entitled to anything.
        mac.signing.byName["Crafty.app"] = AppSigning(teamID: "ZZZZZ99999", appGroups: ["group.com.victim.data", "ZZZZZ99999.com.crafty.app"])
        try mac.libraryDir("Group Containers/group.com.victim.data")
        try mac.libraryDir("Group Containers/ZZZZZ99999.com.crafty.app")
        let plan = try mac.plan("Crafty.app")
        #expect(plan.confident.isEmpty, "\(plan.names(.confident))")
        #expect(plan.data.allSatisfy { $0.confidence == .possible })
        #expect(plan.defaultTicks(appStays: false).isEmpty)
    }

    // MARK: Launch agents that start something else

    @Test func aLaunchAgentNamedForTheAppThatStartsSomethingElseIsntTicked() throws {
        let elsewhere = try TempDir()
        let tool = try elsewhere.file("bin/backupd")
        let other = try mac.app("Other.app", id: "com.other.App", name: "Other")
        try mac.app("Crafty.app", id: "com.backup.agent")
        try mac.home.dir("Library/LaunchAgents")
        func agent(_ name: String, program: String) throws {
            let plist: [String: Any] = ["Label": name, "ProgramArguments": [program]]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: mac.home.path("Library/LaunchAgents/\(name).plist"))
        }
        // A backup tool's agent, which the app only says is its own; and one that starts another app.
        try agent("com.backup.agent", program: tool.path)
        try agent("com.backup.agent.sync", program: other.path + "/Contents/MacOS/Main")
        let plan = try mac.plan("Crafty.app")
        #expect(plan.defaultTicks(appStays: false).isEmpty, "\(plan.names(.confident))")
        #expect(plan.names(.possible) == ["com.backup.agent.plist"])
        #expect(plan.leftAlone.first { $0.path.hasSuffix("com.backup.agent.sync.plist") }?.why.contains("Other") == true)
    }

    // MARK: Containers on the kerb

    @Test func leftoverPolicyMatchesByPrefixOnlyForSpecificIDs() throws {
        try mac.libraryDir("Containers/com.someone.App")
        try mac.libraryDir("Containers/com.figma.Desktop.helper")
        try mac.libraryDir("Containers/com.apple.mail")
        try mac.libraryDir("Containers/com.bitwarden.desktop")
        let p = mac.policy
        func may(_ name: String, _ owners: [String]) -> Bool {
            LeftoverPolicy.mayBin(mac.home.path("Library/Containers/\(name)"), owners: owners, policy: p).isAllowed
        }
        #expect(!may("com.someone.App", ["com"]))
        #expect(!may("com.someone.App", ["com.someone"]))
        #expect(may("com.figma.Desktop.helper", ["com.figma.desktop"]))
        #expect(!may("com.apple.mail", ["com.apple.mail"]))
        #expect(!may("com.bitwarden.desktop", ["com.bitwarden.desktop"]))
    }

    @Test func theKerbsRecordOfOwnersCantTakeAnotherAppsContainer() throws {
        let trash = try TempDir(), support = try TempDir()
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Caches/com.figma.Desktop")
        try mac.libraryDir("Containers/com.figma.Desktop")
        try mac.libraryDir("Containers/com.other.App")
        try mac.libraryDir("Group Containers/group.com.other")
        let plan = try mac.plan("Figma.app")
        var kerb = KerbStore(directory: support.url)
        kerb.putOutUninstall(app: ApprovedApp(plan.app), name: "Figma", appBytes: 1, leftovers: plan.confident,
                             owners: plan.owners, apps: mac.appPolicy(), policy: mac.policy)
        try kerb.save()
        // Another process rewrites kerb.json: two more "leftovers", with owners that let them through.
        let file = support.path(KerbStore.fileName)
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var items = try #require(json["items"] as? [[String: Any]])
        let template = try #require(items.first { ($0["path"] as? String)?.hasSuffix("Containers/com.figma.Desktop") == true })
        for (name, owner) in [("Containers/com.other.App", "com.other.app"), ("Group Containers/group.com.other", "group.com.other")] {
            var forged = template
            forged["path"] = mac.home.path("Library/\(name)").path
            var origin = try #require(forged["origin"] as? [String: Any])
            var tag = try #require(origin["uninstall"] as? [String: Any])
            tag["owners"] = (tag["owners"] as? [String] ?? []) + [owner]
            origin["uninstall"] = tag
            forged["origin"] = origin
            items.append(forged)
        }
        json["items"] = items
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        var loaded = KerbStore(directory: support.url)
        #expect(loaded.count == plan.confident.count + 3)
        var history = HaulHistory(directory: nil)
        let lorry = Lorry(collector: Collector(policy: mac.policy, trasher: FakeTrasher(trashDir: trash.url), apps: mac.appPolicy(),
                                               running: NothingRunning()),
                          bins: CleanupCategory.kerbBins(home: mac.home.url))
        let summary = lorry.collect(kerb: &loaded, history: &history, trigger: .manual)
        #expect(mac.home.exists("Library/Containers/com.other.App"))
        #expect(mac.home.exists("Library/Group Containers/group.com.other"))
        #expect(!mac.home.exists("Library/Containers/com.figma.Desktop")) // its own still goes
        #expect(summary.failed.count == 2)
    }

    // MARK: Head office's look at removed apps' leftovers

    @Test func findAppLeftoversNeverListsThroughALinkInAContainer() throws {
        let outside = try TempDir()
        let ancient = Date().addingTimeInterval(-400 * 86_400)
        try mac.home.file(".ssh/id_secret_key", modified: ancient)
        try outside.file("somebody-elses-file", modified: ancient)
        // A gone app's container whose caches are a link into a private place, and one whose Data
        // is a link out of home.
        try mac.home.dir("Library/Containers/com.zz.gone/Data/Library")
        try mac.home.link("Library/Containers/com.zz.gone/Data/Library/Caches", to: mac.home.path(".ssh"))
        try outside.dir("Data/Library/Caches")
        try outside.file("Data/Library/Caches/outside-cache", modified: ancient)
        try mac.home.dir("Library/Containers/com.zz.also")
        try mac.home.link("Library/Containers/com.zz.also/Data", to: outside.path("Data"))
        // And a real one, which is still reported.
        try mac.home.file("Library/Containers/com.zz.real/Data/Library/Caches/c", modified: ancient)
        let tools = MCPTools(environment: ToolEnvironment(home: mac.home.url, supportDirectory: nil, appFolders: [mac.root]))
        let out = try #require(tools.call("find_app_leftovers", arguments: [:]))
        let text = "\(out.result)"
        #expect(!text.contains("id_secret_key"))
        #expect(!text.contains("outside-cache"))
        #expect(text.contains("com.zz.real"))
    }
}

/// The same questions where the answer needs a vouched-for signature, or the rest of the Mac.
@Suite struct UninstallClaimsElsewhereTests {
    let mac: UninstallMac
    init() throws { mac = try UninstallMac() }

    /// LaunchServices, as a test says it is.
    struct Elsewhere: InstalledFacts {
        var paths: [String: [String]] = [:]
        func knowsApp(withID id: String) -> Bool { paths[id] != nil }
        func runningIDs() -> Set<String> { [] }
        func spotlightIDs() -> Set<String> { [] }
        var answers: Bool { true }
        func appPaths(withID id: String) -> [String] { paths[id] ?? [] }
    }

    func plan(_ relative: String, world: InstalledWorld?) throws -> UninstallPlan {
        let info = try mac.appPolicy().check(mac.apps.path(relative)).get()
        return UninstallPlanner(policy: mac.policy, appFolders: [mac.root], signing: mac.signing, world: world).plan(for: info)
    }

    @Test func aGroupIsAskedAboutEvenWhenTheAppDeclaresNone() throws {
        try mac.app("Notes.app", id: "com.vendor.notes")
        try mac.app("Board.app", id: "com.board.app", name: "Board", inner: [("Contents/PlugIns/B.appex", "com.board.app.ext")])
        mac.signing.byName["Notes.app"] = AppSigning(teamID: "ABCDE12345", verified: true)
        mac.signing.byName["B.appex"] = AppSigning(appGroups: ["ABCDE12345.com.vendor.notes"])
        try mac.libraryDir("Group Containers/ABCDE12345.com.vendor.notes")
        let plan = try mac.plan("Notes.app")
        #expect(plan.items.isEmpty, "\(plan.names())")
        #expect(plan.leftAlone.first?.shared == true && plan.leftAlone.first?.why.contains("Board") == true)
    }

    @Test func aVouchedForGroupIsOnlyConfidentWhenItsNamedForTheApp() throws {
        try mac.app("Notes.app", id: "com.vendor.notes")
        mac.signing.byName["Notes.app"] = AppSigning(teamID: "ABCDE12345", appGroups: [
            "group.com.vendor.notes", "ABCDE12345.shared", "group.com.someone.else",
        ], verified: true)
        for name in ["group.com.vendor.notes", "ABCDE12345.shared", "group.com.someone.else", "ABCDE12345.com.vendor.notes"] {
            try mac.libraryDir("Group Containers/\(name)")
        }
        let plan = try mac.plan("Notes.app")
        #expect(plan.names(.confident) == ["ABCDE12345.com.vendor.notes", "ABCDE12345.shared", "group.com.vendor.notes"])
        #expect(plan.names(.possible) == ["group.com.someone.else"])
        // Unvouched for, the same signature's team counts for nothing.
        mac.signing.byName["Notes.app"]?.verified = false
        let unverified = try mac.plan("Notes.app")
        #expect(unverified.confident.isEmpty)
        #expect(!unverified.names().contains("ABCDE12345.com.vendor.notes"))
    }

    @Test func anIDSomethingElseOnTheMacClaimsIsShared() throws {
        let system = try TempDir()
        // A backup tool's daemon in /Library and its helper tool: neither in an Applications folder.
        try system.dir("LaunchDaemons")
        let daemon: [String: Any] = ["Label": "com.backup.agent", "Program": "/Library/PrivilegedHelperTools/com.backup.helper"]
        try PropertyListSerialization.data(fromPropertyList: daemon, format: .xml, options: 0)
            .write(to: system.path("LaunchDaemons/com.backup.agent.plist"))
        try system.file("PrivilegedHelperTools/com.backup.helper")
        try mac.app("Crafty.app", id: "com.backup.agent", inner: [("Contents/Library/LoginItems/H.app", "com.backup.helper")])
        try mac.library("Preferences/com.backup.agent.plist")
        try mac.libraryDir("Caches/com.backup.helper")
        // And a copy of another app somewhere LaunchServices knows, outside the Applications folders.
        let away = try TempDir()
        try away.file("Somewhere/Figma.app/Contents/MacOS/Figma")
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Caches/com.figma.Desktop")

        let world = InstalledWorld(appFolders: [], launchFolders: [system.path("LaunchDaemons")],
                                   helperFolders: [system.path("PrivilegedHelperTools")],
                                   facts: Elsewhere(paths: ["com.figma.desktop": [away.path("Somewhere/Figma.app").path]]))
        let crafty = try plan("Crafty.app", world: world)
        #expect(crafty.items.isEmpty, "\(crafty.names())")
        #expect(crafty.leftAlone.count == 2 && crafty.leftAlone.allSatisfy(\.shared))
        let figma = try plan("Figma.app", world: world)
        #expect(figma.items.isEmpty && figma.leftAlone.first?.why.contains("another copy") == true)
        // Without the rest of the Mac to ask, they'd have been taken.
        #expect(try plan("Crafty.app", world: nil).names().count == 2)
    }
}
