import Foundation
import os
import Testing
@testable import BinManCore

/// Private places are never opened by anything that looks around or adds up, and never go anywhere
/// with a folder they're in. Every walk reports each folder it opens (`QuietFolder.opened`), so these
/// tests see what was opened rather than only what was said; `everyFolderIsOpenedWhereTheHookSees`
/// keeps a walk from being added that doesn't report.
@Suite(.serialized) struct PrivatePlacesTests {
    let home: TempDir
    let support: TempDir
    let apps: TempDir
    let policy: PathPolicy

    /// Every static private place, and the named kinds in ordinary folders. All hold CANARY files.
    init() throws {
        home = try TempDir()
        support = try TempDir()
        apps = try TempDir()
        policy = PathPolicy(home: home.url, moveFacts: AlwaysMovable())
        for entry in PathPolicy.sensitive {
            if [".netrc"].contains(entry.path) || entry.path.contains("token") || entry.path.contains("id_ed25519") {
                try home.file(entry.path, bytes: 30_000)
            } else {
                try home.file(entry.path + "/inner/CANARY", bytes: 300_000)
            }
        }
        for folder in ["Documents/Holiday", "Downloads/Holiday", "Library/Caches/com.example.app", "Library/Logs/Holiday",
                       "Documents/proj/src", "Documents/proj/node_modules", "Library/Application Support/com.gone.app", ".Trash/Holiday"] {
            try home.file(folder + "/plain", bytes: 20_000, modified: daysAgo(400))
            try home.file(folder + "/Family.photoslibrary/originals/CANARY", bytes: 400_000, modified: daysAgo(10))
            try home.file(folder + "/vault.keychain-db", bytes: 400_000, modified: daysAgo(10))
        }
        try home.file("Documents/proj/package.json", bytes: 10, modified: daysAgo(400))
        try home.file("Documents/plain", bytes: 20_000)
        try home.file(".npm/_cacache/index", bytes: 20_000)
    }

    private var tools: MCPTools {
        MCPTools(environment: ToolEnvironment(home: home.url, supportDirectory: support.url, appFolders: [apps.url], commandFolders: [], timeBudget: 60))
    }

    /// Every private folder there is in the test's home.
    private func privateFolders() -> [String] {
        var out: [String] = []
        let all = FileManager.default.enumerator(atPath: home.url.path)
        while let relative = all?.nextObject() as? String {
            let path = home.url.path + "/" + relative
            var st = stat()
            guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { continue }
            if !policy.mayListResolved(path) { out.append(path) }
        }
        return out
    }

    /// Runs `body`, and fails if it opened anywhere private. Returns how many folders it did open.
    @discardableResult
    private func opensNothingPrivate(_ what: String, _ body: () throws -> Void) rethrows -> Int {
        let folders = privateFolders()
        #expect(folders.count > 40)
        let seen = OSAllocatedUnfairLock(initialState: [String]())
        let base = home.url.path
        QuietFolder.opened.withLock { $0 = { path in if path == base || path.hasPrefix(base + "/") { seen.withLock { $0.append(path) } } } }
        defer { QuietFolder.opened.withLock { $0 = nil } }
        try body()
        let opened = seen.withLock { $0 }
        for path in opened { #expect(policy.mayListResolved(path), "\(what) opened \(path)") }
        return opened.count
    }

    /// Nothing in Core lists a folder except through what reports it, or in the few places that only
    /// ever look in Applications, plug-in and tool folders (or ask whether Full Disk Access is on).
    @Test func everyFolderIsOpenedWhereTheHookSees() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/BinManCore").standardizedFileURL
        let allowed: [String: Int] = [
            "QuietFolder.swift": 1, "BulkDirectory.swift": 1, "FileWalker.swift": 1, "Scanner.swift": 1, // reported
            "Movability.swift": 1,            // the Full Disk Access check, in PRIVACY.md
            "Rummage.swift": 1, "InstalledWorld.swift": 5, "AppLeftovers.swift": 8, "AppBundle.swift": 1, // apps and plug-ins
            "UninstallPlanner.swift": 3, // Applications, and background items and helper tools outside home
            "HeadOfficeEndpoint.swift": 1, // the tidy-up of head office's socket folders, in the user's temporary folder
        ]
        var found: [String: Int] = [:]
        let calls = ["contentsOfDirectory(", "enumerator(at", "opendir(", "fts_open(", "getattrlistbulk(fd", "subpathsOfDirectory", "subpaths(atPath"]
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            let count = code.reduce(0) { n, line in n + calls.reduce(0) { $0 + line.components(separatedBy: $1).count - 1 } }
            if count > 0 { found[file.lastPathComponent] = count }
        }
        #expect(found == allowed)
    }

    // MARK: Adding up

    @Test func sizingAParentLeavesPrivatePlacesOutAndSaysHowMany() throws {
        for (folder, privates) in [("Documents/Holiday", 2), ("Library/Application Support/Google", PathPolicy.sensitive.filter { $0.path.hasPrefix("Library/Application Support/Google/") }.count), ("Documents", 6)] {
            let opened = opensNothingPrivate(folder) {
                let m = BulkSizer.measure(atPath: home.path(folder).path, policy: policy, cancel: CancellationFlag())
                #expect(m.privatePlaces == privates, "\(folder)")
                #expect(m.complete)
                #expect(m.notLooked == 0)
                #expect(m.bytes < 200_000, "\(folder): \(m.bytes)") // any private file would take it over
            }
            #expect(opened > 0)
        }
        // A private place itself, or one by its name, is nothing at all.
        for path in [".ssh", "Library/Mail", ".netrc", "Documents/Holiday/Family.photoslibrary", "Documents/Holiday/vault.keychain-db"] {
            opensNothingPrivate(path) {
                let m = BulkSizer.measure(atPath: home.path(path).path, policy: policy, cancel: CancellationFlag())
                #expect(m.bytes == 0 && m.files == 0 && m.privatePlaces == 1, "\(path)")
            }
        }
        #expect(ItemSize.look(home.path("Documents/Holiday"), policy: policy).hold == .holdsPrivate)
        #expect(ItemSize.look(home.path(".npm/_cacache"), policy: policy).hold == nil)
    }

    @Test func noPermissionOnThePrivateFoldersChangesNothing() throws {
        // If anything tried them, it would be counted as not looked in.
        let home = home.url.path
        for path in [home + "/Library/Mail", home + "/.ssh", home + "/Documents/Holiday/Family.photoslibrary"] { chmod(path, 0) }
        let m = BulkSizer.measure(atPath: home + "/Documents", policy: policy, cancel: CancellationFlag())
        #expect(m.notLooked == 0 && m.privatePlaces == 6)
        let library = tools.call("measure", arguments: ["path": "~/Library"])
        #expect(library?.result["excludes_not_looked_in"] == nil)
        #expect((library?.result["excludes_private_places"]?.int ?? 0) >= 20)
    }

    @Test func headOfficesToolsNeverOpenThemAndSayWhatATotalLeavesOut() throws {
        var calls: [(String, JSONValue)] = [
            ("measure", ["path": "~"]), ("measure", ["path": "~/Library"]), ("measure", ["path": "~/Documents/Holiday"]),
            ("list_folder", ["path": "~"]), ("list_folder", ["path": "~/Library"]), ("list_folder", ["path": "~/Library/Application Support"]),
            ("list_folder", ["path": "~/Documents"]), ("list_folder", ["path": "~/Documents/Holiday"]),
            ("find_dev_leftovers", ["root": "~", "stale_days": 30]), ("find_dev_leftovers", ["root": "~/Documents", "stale_days": 30]),
            ("find_app_leftovers", [:]),
            ("propose_cleanup", ["title": "t", "summary": "s", "confidence": "low",
                                 "items": [["path": "~/Documents/Holiday", "reason": "r"], ["path": "~/Library/Application Support/Google", "reason": "r"],
                                           ["path": "~/.npm/_cacache", "reason": "r"]]]),
        ]
        for depth in 1...4 { calls.append(("largest_items", ["path": "~", "depth": .int(Int64(depth)), "limit": 100])) }
        // Asked for outright, too.
        for path in ["~/.ssh", "~/Library/Mail", "~/Documents/Holiday/Family.photoslibrary", "~/Library/Application Support/Google/Chrome"] {
            for name in ["measure", "list_folder", "largest_items"] { calls.append((name, ["path": .string(path)])) }
            calls.append(("find_dev_leftovers", ["root": .string(path)]))
        }
        for (name, args) in calls {
            opensNothingPrivate("\(name) \(args)") {
                let out = tools.call(name, arguments: args)
                let text = String(describing: out?.result)
                #expect(!text.contains("CANARY") && !text.contains("originals"), "\(name) \(args)")
                // list_folder says a private place is there, by name and nothing else; nothing else does.
                if name != "list_folder", name != "propose_cleanup", out?.isError == false {
                    for word in ["photoslibrary", "keychain-db", "netrc", "id_ed25519\""] { #expect(!text.contains(word), "\(name) \(args): \(word)") }
                }
            }
        }
        func result(_ name: String, _ args: JSONValue) -> JSONValue? { tools.call(name, arguments: args)?.result }
        for (name, path, privates) in [("measure", "~/Documents/Holiday", Int64(2)), ("largest_items", "~/Documents/Holiday", 2), ("list_folder", "~/Documents/Holiday", 2),
                                       ("list_folder", "~/Documents", 6)] {
            let out = result(name, ["path": .string(path)])
            #expect(out?["excludes_private_places"] == .int(privates), "\(name) \(path)")
            #expect(out?["excludes"]?.string?.contains("\(privates) private places") == true)
        }
        // Each listed folder says its own.
        let rows = result("list_folder", ["path": "~/Documents"])?["items"]?.array ?? []
        #expect(rows.first { $0["name"] == "Holiday" }?["excludes_private_places"] == 2)
        #expect(result("list_folder", ["path": "~/.npm"])?["excludes_private_places"] == nil)
        // Private things listed by name have no size.
        let holiday = result("list_folder", ["path": "~/Documents/Holiday"])?["items"]?.array ?? []
        #expect(holiday.first { $0["name"] == "Family.photoslibrary" }?["bytes"] == nil)
        #expect(holiday.first { $0["name"] == "Family.photoslibrary" }?["off_limits"] == true)
        // And it isn't something he'd put on a card.
        #expect(result("measure", ["path": "~/Documents/Holiday"])?["proposable"] == false)
    }

    @Test func aProjectsLastActivityNeverComesFromSomethingPrivateInIt() throws {
        // The Photos library in it changed ten days ago; its own files, over a year ago.
        try FileManager.default.removeItem(at: home.path("Documents/proj/node_modules"))
        try home.file("Documents/proj/node_modules/lib/index.js", bytes: 5_000, modified: daysAgo(400))
        let finder = ProjectFinder(policy: policy)
        opensNothingPrivate("projects") {
            let found = finder.search(roots: [home.path("Documents")], olderThanDays: 30, now: Date())
            #expect(found.projects.count == 1)
            #expect((found.projects.first?.lastWorked ?? Date()) < daysAgo(300))
        }
        let out = tools.call("find_dev_leftovers", arguments: ["root": "~/Documents", "stale_days": 30])
        #expect(out?.result["found"] == 1)
    }

    // MARK: The bins

    @Test func aScanNeverOpensThemAndHoldsWhatHasOneInside() async throws {
        var scan = ScanSettings()
        scan.projectFolders = [home.path("Documents").path]
        let bins = CleanupCategory.catalog(home: home.url, scan: scan)
        let seen = OSAllocatedUnfairLock(initialState: [String]())
        let base = home.url.path
        QuietFolder.opened.withLock { $0 = { path in if path.hasPrefix(base) { seen.withLock { $0.append(path) } } } }
        defer { QuietFolder.opened.withLock { $0 = nil } }
        // (A year on, so the age filters are out of the way.)
        let results = await collect(DiskScanner(bins: bins, policy: policy, now: { Date().addingTimeInterval(400 * 86_400) }))
        let opened = seen.withLock { $0 }
        #expect(opened.count > 20)
        for path in opened { #expect(policy.mayListResolved(path), "a scan opened \(path)") }
        func held(_ id: String) -> [String] { results[id]?.held.filter { $0.hold == .holdsPrivate }.map(\.name) ?? [] }
        #expect(held("caches") == ["com.example.app"])
        #expect(held("logs") == ["Holiday"])
        #expect(held("downloads") == ["Holiday"])
        #expect(held("trash") == ["Holiday"])
        #expect(held("projects") == ["node_modules"])
        for result in results.values {
            #expect(!result.items.contains { ["Holiday", "com.example.app", "node_modules"].contains($0.name) }, "\(result.id)")
        }
        #expect(results["packages"]?.items.map(\.name) == ["_cacache"])
    }

    @Test func whatARemovedAppLeftIsLeftAloneWithSomethingPrivateInIt() throws {
        let path = home.path("Library/Application Support/com.gone.app").path
        for relative in ["", "/Family.photoslibrary", "/Family.photoslibrary/originals", "/plain"] { let long = timeval(tv_sec: 1_000_000_000, tv_usec: 0); var t = [long, long]; utimes(path + relative, &t) }
        opensNothingPrivate("moved out") {
            #expect(MovedOutFinder.lastChange(in: path, cutoff: Date()) == .unknown)
        }
    }

    // MARK: Nothing that holds one is ever binned

    @Test func noFolderAboveAPrivatePlaceMayBeBinned() throws {
        var parents = Set<String>()
        for entry in PathPolicy.sensitive {
            var parent = (entry.path as NSString).deletingLastPathComponent
            while !parent.isEmpty {
                parents.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        #expect(parents.contains("Library/Application Support/Google"))
        let bins = CleanupCategory.kerbBins(home: home.url)
        for parent in parents {
            for spelling in [parent, parent.uppercased()] where home.exists(spelling) {
                let url = home.path(spelling)
                #expect(!policy.mayBin(url).isAllowed, "\(spelling)")
                #expect(!LeftoverPolicy.mayBin(url, owners: [url.lastPathComponent], policy: policy).isAllowed, "\(spelling)")
                for origin in [KerbItem.Origin.dropped, .proposal(title: "t")] {
                    var kerb = KerbStore(items: [])
                    if case .refused = kerb.drop(url, bytes: 1, bins: bins, policy: policy, origin: origin).outcome {} else { Issue.record("\(spelling) went out") }
                }
                // Out already, from before this was checked: it comes off, untouched.
                var kerb = KerbStore(items: [KerbItem(path: url.path, bytes: 1, binID: CleanupCategory.droppedID, sourceID: CleanupCategory.droppedSourceID,
                                                      added: Date(), origin: .dropped)])
                #expect(kerb.validate(bins: bins, policy: policy).count == 1, "\(spelling)")
                // And a collection would refuse it.
                let target = Collector.Target(item: ScanItem(url: url, bytes: 1, modified: nil, sourceID: CleanupCategory.droppedSourceID),
                                              bin: CleanupCategory.dropped(home: home.url))
                #expect(!Collector(policy: policy).check(target).isAllowed, "\(spelling)")
            }
        }
        // A sibling is as binnable as ever.
        try home.file("Library/Application Support/Google/Earth/cache", bytes: 5_000)
        #expect(policy.mayBin(home.path("Library/Application Support/Google/Earth")).isAllowed)
    }

    @Test func collectionLooksInsideAndRefusesWhateverItsWay() throws {
        let trash = try TempDir()
        struct NoRemover: PermanentRemover { func remove(_ url: URL) throws { Issue.record("removed \(url.path)") } }
        let collector = Collector(policy: policy, trasher: FakeTrasher(trashDir: trash.url), remover: NoRemover())
        let bins = CleanupCategory.kerbBins(home: home.url)
        let dropped = try #require(bins.first { $0.id == CleanupCategory.droppedID })
        func target(_ path: String, _ bin: CleanupCategory, _ source: String) -> Collector.Target {
            .init(item: ScanItem(url: home.path(path), bytes: 1, modified: nil, sourceID: source), bin: bin)
        }
        let caches = try #require(bins.first { $0.id == "caches" }), downloads = try #require(bins.first { $0.id == "downloads" })
        let skip = try #require(bins.first { $0.isTrash })
        opensNothingPrivate("collection") {
            for report in collector.moveToTrash([target("Documents/Holiday", dropped, CleanupCategory.droppedSourceID),
                                                 target("Library/Caches/com.example.app", caches, "caches.library"),
                                                 target("Downloads/Holiday", downloads, "downloads.old")]) {
                #expect(report.outcome == .refused(HoldReason.holdsPrivate.explanation), "\(report.item.name)")
                #expect(report.problem?.code == .refused)
            }
            #expect(!collector.trashLeftover(home.path("Library/Application Support/com.gone.app"), owners: ["com.gone.app"]).succeeded)
            #expect(collector.deleteFromTrash([target(".Trash/Holiday", skip, "trash.user")]).first?.outcome.succeeded == false)
        }
        for path in ["Documents/Holiday", "Library/Caches/com.example.app", "Downloads/Holiday", "Library/Application Support/com.gone.app", ".Trash/Holiday"] {
            #expect(home.exists(path + "/Family.photoslibrary/originals/CANARY"))
        }
        // One that was fine when it went out, and isn't by the time the lorry comes.
        try home.file("Documents/Later/plain", bytes: 5_000)
        let later = target("Documents/Later", dropped, CleanupCategory.droppedSourceID)
        try home.file("Documents/Later/x.keychain", bytes: 5_000)
        #expect(collector.moveToTrash([later]).first?.outcome.succeeded == false)
        // Without it, it goes as it always did.
        try FileManager.default.removeItem(at: home.path("Documents/Later/x.keychain"))
        #expect(collector.moveToTrash([later]).first?.outcome.succeeded == true)
    }

    @Test func somewhereHeCantLookCountsAgainstIt() async throws {
        // A Photos library in a folder that won't open can't be seen, so the whole stays.
        for folder in ["Documents/Shut", "Downloads/Shut", "Library/Caches/com.example.shut", "Library/Caches/com.acme.shut", ".Trash/Shut"] {
            try home.file(folder + "/plain", bytes: 5_000, modified: daysAgo(400))
            try home.file(folder + "/inner/Family.photoslibrary/CANARY", bytes: 5_000)
            chmod(home.path(folder + "/inner").path, 0)
        }
        struct NoRemover: PermanentRemover { func remove(_ url: URL) throws { Issue.record("removed \(url.path)") } }
        struct NoTrasher: Trasher { func trash(_ url: URL) throws -> URL? { Issue.record("trashed \(url.path)"); return nil } }
        let collector = Collector(policy: policy, trasher: NoTrasher(), remover: NoRemover())
        let bins = CleanupCategory.kerbBins(home: home.url)
        func target(_ path: String, _ id: String, _ source: String) throws -> Collector.Target {
            let bin = bins.first { $0.id == id }
            return .init(item: ScanItem(url: home.path(path), bytes: 1, modified: nil, sourceID: source), bin: try #require(bin))
        }
        let refused = Collector.Outcome.refused(HoldReason.cantTell.explanation)
        let targets = [try target("Documents/Shut", CleanupCategory.droppedID, CleanupCategory.droppedSourceID),
                       try target("Library/Caches/com.example.shut", "caches", "caches.library"),
                       try target("Downloads/Shut", "downloads", "downloads.old")]
        for report in collector.moveToTrash(targets) {
            #expect(report.outcome == refused, "\(report.item.name)")
            #expect(report.problem?.code == .refused)
        }
        let skipBin = bins.first { $0.isTrash }
        let skip = try #require(skipBin)
        let emptied = collector.deleteFromTrash([try target(".Trash/Shut", skip.id, "trash.user")])
        #expect(emptied.first?.outcome == refused)
        #expect(collector.trashLeftover(home.path("Library/Caches/com.acme.shut"), owners: ["com.acme.shut"]) == refused)
        // Dropped, proposed, measured and scanned: the same answer.
        #expect(ItemSize.look(home.path("Documents/Shut"), policy: policy).hold == .cantTell)
        let card = tools.call("propose_cleanup", arguments: ["title": "t", "summary": "s", "confidence": "low",
                                                            "items": [["path": "~/Documents/Shut", "reason": "r"]]])
        #expect(card?.result["accepted"] == 0)
        let measured = tools.call("measure", arguments: ["path": "~/Documents/Shut"])
        #expect(measured?.result["proposable"] == false)
        let caches = bin("c", [CleanupSource(id: "c", name: "Caches", root: home.path("Library/Caches"))])
        let scanning = policy
        let result = await DiskScanner(bins: [caches], policy: scanning).scan(caches)
        #expect(result.held.filter { $0.hold == .cantTell }.count == 2)
        #expect(!result.items.contains { $0.name.hasSuffix(".shut") })
        // Once he can look, and there's nothing private, it can go.
        chmod(home.path("Library/Caches/com.example.shut/inner").path, 0o755)
        try FileManager.default.removeItem(at: home.path("Library/Caches/com.example.shut/inner/Family.photoslibrary"))
        #expect(BulkSizer.hold(inside: home.path("Library/Caches/com.example.shut").path, policy: policy) == nil)
    }

    @Test func aPrivatePlaceThatsALinkIsPrivateWhereItLeads() throws {
        let home = try TempDir()
        try home.file("dotfiles/ssh/id_ed25519", bytes: 5_000)
        try home.file("dotfiles/vimrc", bytes: 5_000)
        try home.file("dotfiles/config/gh/hosts.yml")
        try home.link(".ssh", to: home.path("dotfiles/ssh"))
        try home.link(".config", to: home.path("dotfiles/config"))
        let policy = PathPolicy(home: home.url, moveFacts: AlwaysMovable())
        for path in [".ssh", ".ssh/id_ed25519", "dotfiles/ssh", "dotfiles/ssh/id_ed25519", "DotFiles/SSH", ".config/gh", "dotfiles/config/gh/hosts.yml"] {
            #expect(!policy.mayList(home.path(path)).isAllowed && !policy.mayBin(home.path(path)).isAllowed, "\(path)")
        }
        #expect(policy.mayList(home.path("dotfiles")).isAllowed && policy.mayBin(home.path("dotfiles/vimrc")).isAllowed)
        // The folder around them holds them: not binned, not counted, not proposed.
        #expect(BulkSizer.hold(inside: home.path("dotfiles").path, policy: policy) == .holdsPrivate)
        let m = BulkSizer.measure(atPath: home.path("dotfiles").path, policy: policy, cancel: CancellationFlag())
        #expect(m.privatePlaces == 2 && m.files == 1)
        let tools = MCPTools(environment: ToolEnvironment(home: home.url, supportDirectory: nil, appFolders: []))
        let listed = tools.call("list_folder", arguments: ["path": "~/dotfiles"])
        #expect(listed?.result["items"]?.array?.filter { $0["off_limits"] == true }.compactMap { $0["name"]?.string } == ["ssh"])
        #expect(tools.call("list_folder", arguments: ["path": "~/.ssh"])?.isError == true)
        // Without links, nothing extra.
        #expect(PathPolicy(home: try TempDir().url).linkedPrivate.isEmpty)
    }

    @Test func everyBrowsersProfileIsPrivate() throws {
        let home = try TempDir()
        let policy = PathPolicy(home: home.url, moveFacts: AlwaysMovable())
        for folder in ["Google/Chrome Beta", "Google/Chrome Canary", "Chromium", "zen", "Orion", "TorBrowser-Data", "Dia", "LibreWolf", "Dashlane", "NordPass"] {
            let file = try home.file("Library/Application Support/\(folder)/Default/IndexedDB/x")
            #expect(!policy.mayList(file).isAllowed && !policy.mayBin(file.deletingLastPathComponent()).isAllowed, "\(folder)")
        }
        // Their caches are as binnable as ever.
        #expect(policy.mayBin(try home.file("Library/Caches/Chromium/x").deletingLastPathComponent()).isAllowed)
    }

    @Test func proposalsTurnThemDown() throws {
        let out = tools.call("propose_cleanup", arguments: ["title": "t", "summary": "s", "confidence": "low",
                                                           "items": [["path": "~/Documents/Holiday", "reason": "r"],
                                                                     ["path": "~/Library/Application Support/Google", "reason": "r"],
                                                                     ["path": "~/.npm/_cacache", "reason": "r"]]])
        #expect(out?.result["accepted"] == 1)
        #expect(out?.result["rejected"] == 2)
        let items = out?.result["items"]?.array ?? []
        #expect(items.first?["why_rejected"]?.string == HoldReason.holdsPrivate.explanation)
        #expect(items.dropFirst().first?["why_rejected"]?.string?.contains("a browser profile") == true)
    }

    @Test func uninstallingLeavesThemAlone() throws {
        try home.file("Library/Caches/com.acme.thing/x", bytes: 5_000)
        try home.file("Library/Application Support/com.acme.thing/Lib.photoslibrary/CANARY", bytes: 500_000)
        let app = AppBundleInfo(path: apps.url.path + "/Thing.app", bundleID: "com.acme.thing", name: "Thing", version: "1", executable: "Thing",
                                signing: AppSigning(), device: 0, inode: 0, innerBundleIDs: [], names: ["Thing"])
        opensNothingPrivate("uninstall") {
            let plan = UninstallPlanner(policy: policy, appFolders: [apps.url]).plan(for: app)
            #expect(plan.items.map(\.name) == ["com.acme.thing"])
            #expect(plan.items.first?.kind == .caches)
            #expect(plan.leftAlone.contains { $0.path.hasSuffix("Application Support/com.acme.thing") && $0.why.contains("private") })
        }
    }

    // MARK: The walk's own rules, shared

    @Test func linksAreNotFollowedByAnySizing() throws {
        let outside = try TempDir()
        try outside.file("huge", bytes: 2_000_000)
        try home.link("Documents/plainlink", to: outside.url)
        #expect(BulkSizer.measure(atPath: home.path("Documents/plainlink").path, policy: policy, cancel: CancellationFlag()) == BulkSizer.Measurement())
        #expect(BulkSizer.measure(atPath: home.path("Documents").path, policy: policy, cancel: CancellationFlag()).bytes < 200_000)
        // Outside home is nobody's business, except an app being uninstalled.
        #expect(BulkSizer.measure(atPath: outside.url.path, policy: policy, cancel: CancellationFlag()).bytes == 0)
        #expect(BulkSizer.measure(atPath: outside.url.path, policy: policy, cancel: CancellationFlag(), isApp: true).bytes >= 2_000_000)
    }

    @Test func thisThreadsSettingsArePutBack() {
        let before = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        QuietFolder.quietly {
            #expect(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD) == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            #expect(getiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD) == IOPOL_ATIME_UPDATES_OFF)
        }
        #expect(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD) == before)
    }

    @Test func devicePlistIsBehindOneSwitch() throws {
        #expect(SurveyOptions.weighIn(for: policy).namesSimulators == SimulatorDevice.readsDevicePlist)
        // Adding up a folder never reads one.
        #expect(!SurveyOptions.sizeOnly(for: policy, threads: 1).namesSimulators)
    }
}
