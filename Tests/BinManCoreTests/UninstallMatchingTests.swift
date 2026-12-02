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
        // A Developer ID vouches for the team, not for the names it picks: only its team plus its
        // own id is confidently its own.
        let plan = try mac.plan("Notes.app")
        #expect(plan.names(.confident) == ["ABCDE12345.com.vendor.notes"])
        #expect(plan.names(.possible) == ["ABCDE12345.shared", "group.com.someone.else", "group.com.vendor.notes"])
        // The App Store binds the id and its groups to the team: a group named for it is its own.
        mac.signing.byName["Notes.app"]?.appStore = true
        let store = try mac.plan("Notes.app")
        #expect(store.names(.confident) == ["ABCDE12345.com.vendor.notes", "group.com.vendor.notes"])
        #expect(store.names(.possible) == ["ABCDE12345.shared", "group.com.someone.else"])
        // Unvouched for, the same signature's team counts for nothing.
        mac.signing.byName["Notes.app"]?.appStore = false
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

/// Who a group, an extension or a container on the kerb really belongs to, checked against what
/// the signature can vouch for and what the app on disk still says.
@Suite struct UninstallOwnershipTests {
    let mac: UninstallMac
    let trash: TempDir
    init() throws {
        mac = try UninstallMac()
        trash = try TempDir()
    }

    var bins: [CleanupCategory] { CleanupCategory.kerbBins(home: mac.home.url) }

    func lorry() -> Lorry {
        Lorry(collector: Collector(policy: mac.policy, trasher: FakeTrasher(trashDir: trash.url), apps: mac.appPolicy(),
                                   running: NothingRunning()),
              bins: bins)
    }

    func putOut(_ plan: UninstallPlan, _ leftovers: [Leftover], kerb: inout KerbStore) throws {
        let out = kerb.putOutUninstall(app: ApprovedApp(plan.app), name: plan.app.name, appBytes: plan.appBytes, leftovers: leftovers,
                                       owners: plan.owners, apps: mac.appPolicy(), policy: mac.policy)
        #expect(out.outcome == .added)
    }

    // MARK: A team is the maker, not the app

    @Test func aGroupUnderTheTeamAloneIsOnlyPossible() throws {
        // Citrix Workspace: `TEAM.group.com.citrix.shared`, which its other programs use too.
        try mac.app("Workspace.app", id: "com.citrix.receiver.nomas", name: "Citrix Workspace")
        mac.signing.byName["Workspace.app"] = AppSigning(teamID: "S272Y5R93J", appGroups: [
            "S272Y5R93J.group.com.citrix.shared", "S272Y5R93J.com.citrix.receiver.nomas.widgets",
        ], verified: true)
        for name in ["S272Y5R93J.group.com.citrix.shared", "S272Y5R93J.com.citrix.receiver.nomas.widgets",
                     "S272Y5R93J.com.citrix.receiver.nomas", "S272Y5R93J.Office"] {
            try mac.libraryDir("Group Containers/\(name)")
        }
        let plan = try mac.plan("Workspace.app")
        #expect(plan.names(.confident) == ["S272Y5R93J.com.citrix.receiver.nomas", "S272Y5R93J.com.citrix.receiver.nomas.widgets"])
        #expect(plan.names(.possible) == ["S272Y5R93J.group.com.citrix.shared"])
    }

    @Test func aBackgroundProgramOutsideTheApplicationsFoldersUsesAGroupToo() throws {
        let system = try TempDir()
        try mac.app("Workspace.app", id: "com.citrix.receiver.nomas", name: "Citrix Workspace")
        mac.signing.byName["Workspace.app"] = AppSigning(teamID: "S272Y5R93J", appGroups: ["S272Y5R93J.group.com.citrix.shared"], verified: true)
        try mac.libraryDir("Group Containers/S272Y5R93J.group.com.citrix.shared")
        // Another of the maker's programs, in /Library/Application Support, started by a launch agent.
        try system.file("Application Support/Citrix/Service.app/Contents/MacOS/Service")
        try system.dir("LaunchAgents")
        let agent: [String: Any] = ["Label": "com.citrix.service", "Program": system.path("Application Support/Citrix/Service.app/Contents/MacOS/Service").path]
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
            .write(to: system.path("LaunchAgents/com.citrix.service.plist"))
        mac.signing.byName["Service.app"] = AppSigning(appGroups: ["S272Y5R93J.group.com.citrix.shared"])
        // And a helper tool that says the same.
        try system.file("PrivilegedHelperTools/com.citrix.helper")
        mac.signing.byName["com.citrix.helper"] = AppSigning(appGroups: ["S272Y5R93J.group.com.citrix.other"])
        try mac.libraryDir("Group Containers/S272Y5R93J.group.com.citrix.other")
        mac.signing.byName["Workspace.app"]?.appGroups.append("S272Y5R93J.group.com.citrix.other")
        let world = InstalledWorld(appFolders: [], launchFolders: [system.path("LaunchAgents")],
                                   helperFolders: [system.path("PrivilegedHelperTools")])
        let info = try mac.appPolicy().check(mac.apps.path("Workspace.app")).get()
        let plan = UninstallPlanner(policy: mac.policy, appFolders: [mac.root], signing: mac.signing, world: world).plan(for: info)
        #expect(plan.items.isEmpty, "\(plan.names())")
        #expect(plan.leftAlone.count == 2 && plan.leftAlone.allSatisfy(\.shared), "\(plan.leftAlone)")
        #expect(plan.leftAlone.contains { $0.why.contains("Service") })
    }

    // MARK: A Developer ID vouches for the team, not the names

    @Test func aGroupNamedForTheAppIsOnlyConfidentFromTheAppStore() throws {
        // Notarised, verified, and calling itself com.victim.tool.
        try mac.app("Tool.app", id: "com.victim.tool")
        mac.signing.byName["Tool.app"] = AppSigning(teamID: "ZZZZZ99999", appGroups: ["group.com.victim", "group.com.victim.tool"], verified: true)
        try mac.libraryDir("Group Containers/group.com.victim")
        try mac.libraryDir("Group Containers/group.com.victim.tool")
        let plan = try mac.plan("Tool.app")
        #expect(plan.confident.isEmpty, "\(plan.names(.confident))")
        #expect(plan.names(.possible) == ["group.com.victim", "group.com.victim.tool"])
        #expect(!UninstallPlanner.containerOwners(of: plan.app).contains("group.com.victim"))
        // From the App Store, the same names are bound to its team.
        mac.signing.byName["Tool.app"]?.appStore = true
        let store = try mac.plan("Tool.app")
        #expect(store.names(.confident) == ["group.com.victim", "group.com.victim.tool"])
        #expect(UninstallPlanner.containerOwners(of: store.app).contains("group.com.victim"))
    }

    // MARK: Team groups under the app's own id, at collection

    @Test func aTeamGroupUnderTheAppsOwnIDIsCollected() throws {
        try mac.app("NordVPN.app", id: "com.nordvpn.NordVPN", name: "NordVPN")
        mac.signing.byName["NordVPN.app"] = AppSigning(teamID: "W5W395V82Y", verified: true)
        try mac.libraryDir("Group Containers/W5W395V82Y.com.nordvpn.NordVPN.NetworkFilterGroup")
        let plan = try mac.plan("NordVPN.app")
        #expect(plan.names(.confident) == ["W5W395V82Y.com.nordvpn.NordVPN.NetworkFilterGroup"])
        var kerb = KerbStore(directory: nil)
        try putOut(plan, plan.confident, kerb: &kerb)
        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.failed.isEmpty, "\(summary.failed.map(\.reason))")
        #expect(!mac.home.exists("Library/Group Containers/W5W395V82Y.com.nordvpn.NordVPN.NetworkFilterGroup"))
    }

    // MARK: Two-part ids keep their own extensions

    @Test func aTwoPartIDKeepsTheExtensionsInsideIt() throws {
        try mac.app("MEGAsync.app", id: "mega.mac", name: "MEGAsync", inner: [("Contents/PlugIns/Finder.appex", "mega.mac.MEGAShellExtFinder")])
        try mac.app("Dove.app", id: "email.dove", name: "Dove", inner: [("Contents/PlugIns/Share.appex", "email.dove.ShareExtension")])
        try mac.libraryDir("Containers/mega.mac.MEGAShellExtFinder")
        try mac.libraryDir("Containers/email.dove.ShareExtension")
        try mac.libraryDir("Caches/mega.mac")
        let mega = try mac.plan("MEGAsync.app")
        #expect(mega.names(.confident) == ["mega.mac", "mega.mac.MEGAShellExtFinder"])
        #expect(mega.owners.contains("mega.mac.megashellextfinder"))
        let dove = try mac.plan("Dove.app")
        #expect(dove.names(.confident) == ["email.dove.ShareExtension"])
        // Carried by something else too: shared, and left alone.
        try mac.app("Other.app", id: "com.other.app", name: "Other", inner: [("Contents/PlugIns/Share.appex", "email.dove.ShareExtension")])
        let shared = try mac.plan("Dove.app")
        #expect(shared.items.isEmpty)
        #expect(shared.leftAlone.first?.why == "Shared with Other.")
    }

    // MARK: An app that went on an earlier trip

    func earlierTrip() throws -> (plan: UninstallPlan, kerb: KerbStore, history: HaulHistory) {
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Caches/com.figma.Desktop")
        try mac.libraryDir("Containers/com.figma.Desktop")
        let plan = try mac.plan("Figma.app")
        var kerb = KerbStore(directory: nil)
        try putOut(plan, plan.confident, kerb: &kerb)
        // The app goes on its own first; its leftovers stay on the kerb for another trip.
        var appOnly = kerb
        appOnly.remove(paths: plan.confident.map(\.path))
        var history = HaulHistory(directory: nil)
        let first = lorry().collect(kerb: &appOnly, history: &history, trigger: .manual)
        #expect(first.collected.count == 1 && !FileManager.default.fileExists(atPath: plan.app.path))
        kerb.remove(path: plan.app.path)
        return (plan, kerb, history)
    }

    @Test func leftoversOfAnAppThatWentOnAnEarlierTripStillGo() throws {
        var (_, kerb, history) = try earlierTrip()
        let second = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(second.failed.isEmpty, "\(second.failed.map(\.reason))")
        #expect(!mac.home.exists("Library/Containers/com.figma.Desktop"))
    }

    @Test func leftoversOfAnAppNoLongerInTheTrashStayAndSaySo() throws {
        var (_, kerb, history) = try earlierTrip()
        // Something else with its name and id, where the Trash put it.
        let trashed = try #require(history.latest?.items.first { $0.uninstall?.role == .app }?.trashPath)
        try FileManager.default.removeItem(atPath: trashed)
        try FileManager.default.createDirectory(atPath: trashed + "/Contents/MacOS", withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: trashed + "/Contents/MacOS/Main"))
        let info: [String: Any] = ["CFBundleIdentifier": "com.figma.Desktop", "CFBundleExecutable": "Main", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: trashed + "/Contents/Info.plist"))
        let swapped = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        let held = try #require(swapped.failed.first { $0.item.path.hasSuffix("Containers/com.figma.Desktop") })
        #expect(mac.home.exists("Library/Containers/com.figma.Desktop"))
        #expect(held.reason.contains("Take it back in"), "\(held.reason)")
        // Gone from the Trash altogether: the same.
        try FileManager.default.removeItem(atPath: trashed)
        let gone = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(gone.failed.first?.reason.contains("Take it back in") == true)
        #expect(mac.home.exists("Library/Containers/com.figma.Desktop"))
    }

    // MARK: A leftovers-only tidy reads the app the way the collector does

    /// A leftovers-only group for an app Bin Man can't move, with these leftovers ticked by hand.
    func tidy(_ relative: String, ticking names: [String]) throws -> (plan: UninstallPlan, kerb: KerbStore) {
        let plan = try mac.plan(relative)
        chmod(plan.app.path, 0o555)
        var kerb = KerbStore(directory: nil)
        let out = kerb.putOutLeftovers(app: plan.app, leftovers: plan.items.filter { names.contains($0.name) }, owners: plan.owners,
                                       apps: mac.appPolicy(), policy: mac.policy)
        #expect(out.outcome == .added)
        #expect(kerb.count == names.count)
        return (plan, kerb)
    }

    @Test func aLeftoversOnlyTidyOnlyTrustsTheApprovedApp() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Containers/com.figma.Desktop")
        var (plan, kerb) = try tidy("Figma.app", ticking: ["com.figma.Desktop"])
        // Replaced in place by something else calling itself the same.
        chmod(plan.app.path, 0o755)
        try FileManager.default.removeItem(atPath: plan.app.path)
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        chmod(plan.app.path, 0o555)
        defer { chmod(plan.app.path, 0o755) }
        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.collected.isEmpty && summary.failed.count == 1)
        #expect(mac.home.exists("Library/Containers/com.figma.Desktop"))
    }

    @Test func aLeftoversOnlyTidyNeverReadsAnAppOutsideTheApplicationsFolders() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.libraryDir("Containers/com.figma.Desktop")
        try mac.libraryDir("Group Containers/group.com.victim")
        let (plan, kerb) = try tidy("Figma.app", ticking: ["com.figma.Desktop"])
        defer { chmod(plan.app.path, 0o755) }
        // The record says the app is somewhere else, where a lookalike that claims another app's
        // group, and whose signature checks out, waits.
        let elsewhere = try TempDir()
        try elsewhere.file("Lookalike.app/Contents/MacOS/Main")
        try FileManager.default.copyItem(at: plan.app.url.appendingPathComponent("Contents/Info.plist"),
                                         to: elsewhere.path("Lookalike.app/Contents/Info.plist"))
        mac.signing.byName["Lookalike.app"] = AppSigning(teamID: "ZZZZZ99999", appGroups: ["group.com.victim"], verified: true, appStore: true)
        let item = try #require(kerb.items.first)
        let template = try #require(item.uninstall)
        func forged(_ path: String) -> KerbItem {
            KerbItem(path: path, bytes: item.bytes, binID: item.binID, sourceID: item.sourceID, added: item.added,
                     origin: .uninstall(UninstallTag(group: template.group, app: template.app, bundleID: template.bundleID, role: .leftover,
                                                     owners: template.owners + ["group.com.victim"], kind: template.kind, leftoversOnly: true,
                                                     appPath: elsewhere.path("Lookalike.app").path)))
        }
        let trip = lorry().run([forged(mac.home.path("Library/Group Containers/group.com.victim").path)], trigger: .manual)
        #expect(trip.collected.isEmpty && trip.failed.count == 1, "\(trip.failed.map(\.reason))")
        #expect(mac.home.exists("Library/Group Containers/group.com.victim"))
    }

    @Test func anUnvouchedForGroupIsNeverAContainerOwner() throws {
        try mac.app("Crafty.app", id: "com.crafty.app", name: "Crafty")
        mac.signing.byName["Crafty.app"] = AppSigning(teamID: "ZZZZZ99999", appGroups: ["group.com.victim.data", "ZZZZZ99999.stuff"])
        try mac.libraryDir("Group Containers/group.com.victim.data")
        try mac.libraryDir("Group Containers/ZZZZZ99999.stuff")
        let owners = UninstallPlanner.containerOwners(of: try mac.appPolicy().check(mac.apps.path("Crafty.app")).get())
        #expect(!owners.contains("group.com.victim.data") && !owners.contains("zzzzz99999.stuff"), "\(owners)")
        // Ticked by hand on a leftovers-only tidy: still not taken.
        let (plan, kerb) = try tidy("Crafty.app", ticking: ["group.com.victim.data", "ZZZZZ99999.stuff"])
        defer { chmod(plan.app.path, 0o755) }
        var k = kerb
        var history = HaulHistory(directory: nil)
        let summary = lorry().collect(kerb: &k, history: &history, trigger: .manual)
        #expect(summary.collected.isEmpty && summary.failed.count == 2)
        #expect(mac.home.exists("Library/Group Containers/group.com.victim.data"))
        // Vouched for, its own team's group (possible, so ticked by hand) can go.
        mac.signing.byName["Crafty.app"]?.verified = true
        let vouched = UninstallPlanner.containerOwners(of: try mac.appPolicy().inspect(mac.apps.path("Crafty.app")).get().info)
        #expect(vouched.contains("zzzzz99999.stuff") && !vouched.contains("group.com.victim.data"))
    }

    // MARK: Apple's, behind a team

    @Test func applesTeamPrefixedGroupsAreApples() throws {
        for name in ["243LU875E5.groups.com.apple.podcasts", "ABCDE12345.group.com.apple.notes", "groups.com.apple.x", "ABCDE12345.com.apple.y"] {
            #expect(AppLeftovers.isApple(name), "\(name)")
        }
        for name in ["ABCDE12345.com.vendor.app", "groups.com.vendor", "243LU875E5.groups.com.applesauce"] {
            #expect(!AppLeftovers.isApple(name), "\(name)")
        }
        try mac.libraryDir("Group Containers/243LU875E5.groups.com.apple.podcasts")
        #expect(!LeftoverPolicy.mayBin(mac.home.path("Library/Group Containers/243LU875E5.groups.com.apple.podcasts"),
                                       owners: ["243lu875e5.groups.com.apple.podcasts"], policy: mac.policy).isAllowed)
        try mac.app("Pods.app", id: "com.pods.app")
        mac.signing.byName["Pods.app"] = AppSigning(teamID: "243LU875E5", appGroups: ["243LU875E5.groups.com.apple.podcasts"], verified: true)
        let plan = try mac.plan("Pods.app")
        #expect(plan.items.isEmpty && plan.leftAlone.isEmpty, "\(plan.names())")
        #expect(!plan.owners.contains("243lu875e5.groups.com.apple.podcasts"))
    }

    // MARK: Another copy, and where

    @Test func anotherCopySaysWhereItIs() throws {
        try mac.app("Figma.app", id: "com.figma.Desktop", name: "Figma")
        try mac.home.file("Downloads/Figma.app/Contents/MacOS/Figma")
        try mac.libraryDir("Caches/com.figma.Desktop")
        let world = InstalledWorld(appFolders: [], facts: UninstallClaimsElsewhereTests.Elsewhere(
            paths: ["com.figma.desktop": [mac.home.path("Downloads/Figma.app").path]]))
        let info = try mac.appPolicy().check(mac.apps.path("Figma.app")).get()
        let plan = UninstallPlanner(policy: mac.policy, appFolders: [mac.root], signing: mac.signing, world: world).plan(for: info)
        let why = try #require(plan.leftAlone.first?.why)
        #expect(why.contains("another copy") && why.contains("~/Downloads/Figma.app"), "\(why)")
    }
}
