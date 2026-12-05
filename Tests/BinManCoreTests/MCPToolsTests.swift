import Foundation
import Testing
@testable import BinManCore

/// A pretend Mac in a temporary folder: a home, Bin Man's records, installed apps and commands.
final class FakeMac {
    let root: TempDir
    let home: URL
    let support: URL
    let apps: URL
    let commands: URL
    let defaults: UserDefaults
    let suite = testDefaultsSuite()
    var now = Date()

    init() throws {
        root = try TempDir()
        home = try root.dir("home")
        support = try root.dir("support")
        apps = try root.dir("Applications")
        commands = try root.dir("bin")
        defaults = UserDefaults(suiteName: suite)!
    }

    deinit { defaults.removePersistentDomain(forName: suite) }

    func environment(budget: TimeInterval = 10) -> ToolEnvironment {
        let now = self.now
        return ToolEnvironment(home: home, supportDirectory: support, appFolders: [apps], commandFolders: [commands],
                               preferences: PreferencesStore(defaults: defaults), timeBudget: budget,
                               now: { now }, disk: { DiskStats(total: 1_000_000_000_000, available: 250_000_000_000) })
    }

    func tools(budget: TimeInterval = 10) -> MCPTools { MCPTools(environment: environment(budget: budget)) }

    func call(_ name: String, _ args: JSONValue = [:], budget: TimeInterval = 10) -> MCPTools.Outcome {
        tools(budget: budget).call(name, arguments: args)!
    }

    @discardableResult
    func file(_ relative: String, bytes: Int = 4096, modified: Date? = nil) throws -> URL {
        try root.file("home/" + relative, bytes: bytes, modified: modified)
    }

    @discardableResult
    func dir(_ relative: String, modified: Date? = nil) throws -> URL {
        let url = try root.dir("home/" + relative)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    func touch(_ relative: String, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: home.appendingPathComponent(relative).path)
    }

    func keep(_ relative: String) throws {
        var store = KeepListStore(directory: support)
        store.list.add(home.appendingPathComponent(relative))
        try store.save()
    }

    /// What the app would have recorded of the user turning things down, saved where it keeps it.
    func decide(_ change: (inout Decisions) -> Void) throws {
        var store = DecisionsStore(directory: support, now: now)
        change(&store.decisions)
        try store.save()
    }

    func resolved(_ relative: String) -> String { home.appendingPathComponent(relative).path }

    /// A fake .app with an Info.plist.
    func app(_ name: String, bundleID: String, in folder: URL? = nil) throws {
        let contents = (folder ?? apps).appendingPathComponent("\(name).app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleName": name, "CFBundleExecutable": name]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }

    /// Every path under home with its size, for "nothing changed" checks.
    func snapshot() -> [String: Int64] {
        var out: [String: Int64] = [:]
        let e = FileManager.default.enumerator(atPath: home.path)
        while let sub = e?.nextObject() as? String {
            let attrs = try? FileManager.default.attributesOfItem(atPath: home.appendingPathComponent(sub).path)
            out[sub] = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
        }
        return out
    }
}

extension MCPTools.Outcome {
    var items: [JSONValue] { result["items"]?.array ?? [] }
    func item(named name: String) -> JSONValue? { items.first { $0["name"]?.string == name } }
    func item(path: String) -> JSONValue? { items.first { $0["path"]?.string == path } }
}

@Suite struct MCPToolsTests {
    let mac: FakeMac
    let old = Date().addingTimeInterval(-400 * 86_400)

    init() throws { mac = try FakeMac() }

    // MARK: list_folder

    @Test func listsChildrenBiggestFirstWithKindsSizesAndDates() throws {
        try mac.file("Downloads/big.dmg", bytes: 300_000, modified: old)
        try mac.file("Downloads/Folder/a", bytes: 100_000)
        try mac.file("Downloads/Folder/b", bytes: 100_000)
        try mac.file("Downloads/small.txt", bytes: 10)
        try mac.dir("Downloads/Thing.app/Contents")
        let out = mac.call("list_folder", ["path": "~/Downloads"])
        #expect(!out.isError)
        #expect(out.result["path"] == "~/Downloads")
        #expect(out.items.compactMap { $0["name"]?.string } == ["big.dmg", "Folder", "small.txt", "Thing.app"])
        let big = try #require(out.item(named: "big.dmg"))
        #expect(big["kind"] == "file")
        #expect((big["bytes"]?.int ?? 0) >= 300_000)
        #expect(big["size"]?.string?.contains("KB") == true)
        #expect(big["modified"] == "1 years ago" || big["modified"]?.string?.hasSuffix("ago") == true)
        #expect(big["modified_iso"]?.string?.hasSuffix("Z") == true)
        #expect(out.item(named: "Folder")?["kind"] == "folder")
        #expect((out.item(named: "Folder")?["bytes"]?.int ?? 0) >= 200_000)
        #expect(out.item(named: "Thing.app")?["kind"] == "app")
        #expect(out.result["truncated"] == false)
        #expect(out.result["headline"] == "Had a look in ~/Downloads · 4 items")
    }

    @Test func acceptsTildeRelativeAndAbsolutePaths() throws {
        try mac.file("Documents/x")
        for path in ["~/Documents", "Documents", mac.home.appendingPathComponent("Documents").path, "  ~/Documents/  "] {
            #expect(mac.call("list_folder", ["path": .string(path)]).result["path"] == "~/Documents", "\(path)")
        }
        #expect(mac.call("list_folder", ["path": "~"]).result["path"] == "~")
    }

    @Test func limitTruncatesAndSaysSo() throws {
        for i in 0..<12 { try mac.file("Many/f\(i)", bytes: 4096 * (i + 1)) }
        let out = mac.call("list_folder", ["path": "~/Many", "limit": 5])
        #expect(out.items.count == 5)
        #expect(out.items.first?["name"] == "f11")
        #expect(out.result["truncated"] == true)
        #expect(out.result["total_items"] == 12)
        #expect(out.result["note_truncated"] != nil)
        // Limits are clamped, not refused; numbers as strings are fine.
        #expect(mac.call("list_folder", ["path": "~/Many", "limit": "3"]).items.count == 3)
        #expect(mac.call("list_folder", ["path": "~/Many", "limit": 0]).items.count == 1)
    }

    @Test func keptAndPrivateChildrenAreMarkedAndPrivateOnesNotMeasured() throws {
        try mac.file("Library/Caches/Kept/blob", bytes: 50_000)
        try mac.file("Library/Caches/Other/blob")
        try mac.file(".ssh/id_ed25519")
        try mac.keep("Library/Caches/Kept")
        let caches = mac.call("list_folder", ["path": "~/Library/Caches"])
        #expect(caches.item(named: "Kept")?["kept"] == true)
        #expect(caches.item(named: "Other")?["kept"] == nil)
        let home = mac.call("list_folder", ["path": "~"])
        let ssh = try #require(home.item(named: ".ssh"))
        #expect(ssh["off_limits"] == true)
        #expect(ssh["bytes"] == nil)
    }

    @Test func refusalsSayWhatHappenedAndNoMore() throws {
        try mac.file(".ssh/id_ed25519")
        let ssh = mac.call("list_folder", ["path": "~/.ssh"])
        #expect(ssh.isError)
        #expect(ssh.result["error"] == "~/.ssh: That's SSH keys. Bin Man keeps out.")
        #expect(ssh.result["headline"] == "Wasn't allowed in ~/.ssh")
        #expect(ssh.result["items"] == nil)

        let outside = mac.call("list_folder", ["path": "/usr"])
        #expect(outside.isError)
        #expect(outside.result["error"]?.string?.contains("outside your home folder") == true)

        let missing = mac.call("list_folder", ["path": "~/Nope"])
        #expect(missing.isError)
        #expect(missing.result["headline"] == "Couldn't find ~/Nope")

        // ../ can't climb out.
        #expect(mac.call("list_folder", ["path": "~/../.."]).isError)
        #expect(mac.call("list_folder", [:]).isError)
    }

    @Test func symlinksAreReportedNeverFollowed() throws {
        let outside = try mac.root.dir("elsewhere")
        try mac.root.file("elsewhere/huge", bytes: 2_000_000)
        try mac.root.link("home/Stuff/link-out", to: outside)
        try mac.file("Stuff/real", bytes: 4096)
        let out = mac.call("list_folder", ["path": "~/Stuff"])
        let link = try #require(out.item(named: "link-out"))
        #expect(link["kind"] == "symlink")
        #expect(link["bytes"] == 0)
        // And a link passed as the path resolves to where it points, which is outside home: refused.
        #expect(mac.call("list_folder", ["path": "~/Stuff/link-out"]).isError)
    }

    @Test func runningOutOfTimeLeavesSizesUnknownAndSaysSo() throws {
        try mac.file("Slow/A/blob")
        try mac.file("Slow/B/blob")
        let out = mac.call("list_folder", ["path": "~/Slow"], budget: 0)
        #expect(out.items.allSatisfy { $0["bytes"] == .null })
        #expect(out.result["note"]?.string?.contains("Ran out of time") == true)
    }

    @Test func aFileIsNotAFolder() throws {
        try mac.file("notes.txt")
        let out = mac.call("list_folder", ["path": "~/notes.txt"])
        #expect(out.isError)
        #expect(out.result["error"]?.string?.contains("Use measure") == true)
    }

    // MARK: measure

    @Test func measureCountsAndSaysWhetherItCouldBeProposed() throws {
        try mac.file("Library/Caches/App/a", bytes: 10_000)
        try mac.file("Library/Caches/App/sub/b", bytes: 10_000)
        let app = mac.call("measure", ["path": "~/Library/Caches/App"])
        #expect(!app.isError)
        #expect(app.result["files"] == 2)
        #expect(app.result["folders"] == 1)
        #expect((app.result["bytes"]?.int ?? 0) >= 20_000)
        #expect(app.result["complete"] == true)
        #expect(app.result["proposable"] == true)
        #expect(app.result["headline"]?.string?.hasPrefix("Measured ~/Library/Caches/App · ") == true)

        let library = mac.call("measure", ["path": "~/Library/Caches"])
        #expect(library.result["proposable"] == false)
        #expect(library.result["not_proposable_because"]?.string?.contains("Library folders") == true)

        try mac.keep("Library/Caches/App")
        let kept = mac.call("measure", ["path": "~/Library/Caches/App"])
        #expect(kept.result["kept"] == true)
        #expect(kept.result["proposable"] == false)
    }

    // MARK: largest_items

    @Test func largestItemsSplitsIntoPiecesThatAddUp() throws {
        try mac.file("Big/a/x/1", bytes: 400_000)
        try mac.file("Big/a/x/2", bytes: 100_000)
        try mac.file("Big/a/y/1", bytes: 200_000)
        try mac.file("Big/b/1", bytes: 50_000)
        try mac.file("Big/top.bin", bytes: 300_000)
        try mac.file("Big/Thing.app/Contents/MacOS/bin", bytes: 250_000)
        let out = mac.call("largest_items", ["path": "~/Big", "depth": 2])
        let paths = out.items.compactMap { $0["path"]?.string }
        #expect(paths == ["~/Big/a/x", "~/Big/top.bin", "~/Big/Thing.app", "~/Big/a/y", "~/Big/b/1"])
        #expect(out.item(path: "~/Big/Thing.app")?["kind"] == "app")   // a package is one piece
        let sum = out.items.reduce(Int64(0)) { $0 + ($1["bytes"]?.int ?? 0) }
        #expect(sum == out.result["total_bytes"]?.int)
        #expect(sum == mac.call("measure", ["path": "~/Big"]).result["bytes"]?.int)
        #expect(out.result["complete"] == true)

        let top2 = mac.call("largest_items", ["path": "~/Big", "depth": 1, "limit": 2])
        #expect(top2.items.compactMap { $0["path"]?.string } == ["~/Big/a", "~/Big/top.bin"])
        #expect(top2.result["truncated"] == true)
        #expect(top2.result["headline"]?.string?.contains("biggest is ~/Big/a") == true)
    }

    @Test func largestItemsSkipsPrivateFoldersAndDefaultsToHome() throws {
        try mac.file(".ssh/key", bytes: 100_000)
        try mac.file("Documents/doc", bytes: 10_000)
        let out = mac.call("largest_items", ["depth": 1])
        #expect(out.result["path"] == "~")
        #expect(out.item(path: "~/.ssh") == nil)
        #expect(out.result["off_limits_skipped"] == 1)
        #expect(out.item(path: "~/Documents") != nil)
    }

    @Test func largestItemsSaysWhatWasTooSmallToList() throws {
        // More files in one folder than the walk keeps by name.
        for i in 0..<1_005 { try mac.file("Heap/f\(i)") }
        let out = mac.call("largest_items", ["path": "~/Heap", "depth": 1, "limit": 100])
        #expect(out.result["pieces"] == 1_000)
        let smaller = try #require(out.result["smaller_items_bytes"]?.int)
        #expect(smaller > 0)
        // 1,000 equal files listed and 5 summed: together they're the total.
        #expect(smaller * 201 == out.result["total_bytes"]?.int)
        #expect(out.result["smaller_items_size"] != nil)

        try mac.file("Few/a")
        #expect(mac.call("largest_items", ["path": "~/Few"]).result["smaller_items_bytes"] == nil)
    }

    // MARK: find_dev_leftovers

    @Test func aProjectTooBigToJudgeIsNotCalledRecentlyActive() throws {
        try mac.file("Code/huge/package.json", modified: old)
        try mac.file("Code/huge/node_modules/lib/index.js", modified: old)
        // More of its own files than are looked at before giving up on an answer.
        for i in 0...ProjectFinder.Limits().maxProjectEntries { try mac.file("Code/huge/src/f\(i)", bytes: 0, modified: old) }

        let out = mac.call("find_dev_leftovers", ["root": "~/Code", "stale_days": 90], budget: 60)
        #expect(out.items.isEmpty)
        #expect(out.result["skipped_recently_active"] == 0)
        #expect(out.result["skipped_could_not_judge"] == 1)
        #expect(out.result["note_could_not_judge"] != nil)
    }

    @Test func devLeftoversNeedTheirMarkerAndAQuietProject() throws {
        // Stale project with its marker: found.
        try mac.file("Code/old/package.json", modified: old)
        try mac.file("Code/old/node_modules/lib/index.js", bytes: 80_000, modified: old)
        try mac.file("Code/old/src/app.js", modified: old)
        try mac.touch("Code/old/src", old); try mac.touch("Code/old/node_modules", old); try mac.touch("Code/old", old)
        // node_modules without package.json: not proof, not reported.
        try mac.file("Code/odd/node_modules/x", bytes: 80_000, modified: old)
        try mac.touch("Code/odd", old)
        // Recently active project: skipped and counted.
        try mac.file("Code/fresh/Package.swift")
        try mac.file("Code/fresh/.build/debug/thing", bytes: 80_000)
        // A virtualenv proves itself from inside, beside a Python manifest.
        try mac.file("Code/py/requirements.txt", modified: old)
        try mac.file("Code/py/.venv/pyvenv.cfg", modified: old)
        try mac.file("Code/py/.venv/lib/site.py", bytes: 40_000, modified: old)
        try mac.touch("Code/py/.venv", old); try mac.touch("Code/py", old)
        // ~/Library is never searched.
        try mac.file("Library/Thing/package.json", modified: old)
        try mac.file("Library/Thing/node_modules/x", modified: old)

        let out = mac.call("find_dev_leftovers", ["stale_days": 90])
        let paths = Set(out.items.compactMap { $0["path"]?.string })
        #expect(paths == ["~/Code/old/node_modules", "~/Code/py/.venv"])
        let nm = try #require(out.item(path: "~/Code/old/node_modules"))
        #expect(nm["evidence"] == "next to package.json")
        #expect(nm["project"] == "~/Code/old")
        #expect(nm["project_last_activity"]?.string?.hasSuffix("ago") == true)
        #expect(out.item(path: "~/Code/py/.venv")?["evidence"] == "next to requirements.txt")
        #expect(out.result["skipped_recently_active"] == 1)
        #expect(out.result["complete"] == true)

        // With no staleness required, the fresh one counts too.
        let all = mac.call("find_dev_leftovers", ["root": "~/Code", "stale_days": 0])
        #expect(all.item(path: "~/Code/fresh/.build")?["evidence"] == "next to Package.swift")

        try mac.keep("Code/old/node_modules")
        // Kept things aren't reported at all (the bin and the tool share one rule), only counted.
        let afterKeep = mac.call("find_dev_leftovers", [:])
        #expect(afterKeep.item(path: "~/Code/old/node_modules") == nil)
        #expect(afterKeep.result["kept_skipped"] == 1)
    }

    // MARK: find_app_leftovers

    @Test func appLeftoversAreConservativeAndCarryEvidence() throws {
        let ancient = Date().addingTimeInterval(-500 * 86_400)
        try mac.app("Installed", bundleID: "com.acme.Installed")
        try mac.app("Vendor Thing", bundleID: "com.bigco.thing", in: try mac.root.dir("Applications/Bigco Suite"))
        FileManager.default.createFile(atPath: mac.commands.appendingPathComponent("sometool").path, contents: Data())

        let support = "Library/Application Support/"
        try mac.file(support + "com.acme.Installed/data", modified: ancient)          // installed: no
        try mac.file(support + "com.acme.Installed.helper/data", modified: ancient)   // its helper: no
        try mac.file(support + "Installed/data", modified: ancient)                   // by name: no
        try mac.file(support + "Vendor Thing/data", modified: ancient)                // app in a vendor folder: no
        try mac.file(support + "SomeTool/data", modified: ancient)                    // a command: no
        try mac.file(support + "com.apple.something/data", modified: ancient)         // Apple's: no
        try mac.file(support + "com.gone.OldApp/data", bytes: 20_000, modified: ancient)  // gone: yes
        try mac.file(support + "com.gone.Recent/data", modified: Date())              // gone but busy: no
        try mac.file(support + "Mystery Program/data", modified: ancient)             // plain name: yes, low
        try mac.file("Library/Preferences/com.gone.OldApp.plist", modified: ancient)  // gone: yes
        try mac.file("Library/Containers/com.gone.Sandboxed/Data/Library/Caches/c", modified: ancient)
        try mac.file("Library/Containers/com.gone.Sandboxed/Data/Documents/d", modified: ancient)
        for path in ["com.acme.Installed", "com.acme.Installed.helper", "Installed", "Vendor Thing", "SomeTool",
                     "com.apple.something", "com.gone.OldApp", "Mystery Program"] {
            try mac.touch(support + path, ancient)
        }

        let out = mac.call("find_app_leftovers")
        let paths = Set(out.items.compactMap { $0["path"]?.string })
        #expect(paths == [
            "~/Library/Application Support/com.gone.OldApp",
            "~/Library/Application Support/Mystery Program",
            "~/Library/Preferences/com.gone.OldApp.plist",
            "~/Library/Containers/com.gone.Sandboxed/Data/Library/Caches/c",   // only inside its caches, never the data
        ])
        let gone = try #require(out.item(path: "~/Library/Application Support/com.gone.OldApp"))
        #expect(gone["confidence"] == "high")
        #expect(gone["owner"] == "com.gone.OldApp")
        let evidence = gone["evidence"]?.array?.compactMap(\.string) ?? []
        #expect(evidence.contains("no installed app has the bundle id com.gone.OldApp"))
        #expect(evidence.contains("no installed app from com.gone either"))
        #expect(out.item(path: "~/Library/Application Support/Mystery Program")?["confidence"] == "low")
        #expect(out.result["skipped_recently_modified"] == 1)
        // Every reported path would get past the policy if proposed.
        let policy = PathPolicy(home: mac.home)
        for path in paths {
            #expect(policy.mayBin(URL(fileURLWithPath: ToolFormat(home: mac.home, now: Date()).expand(path))).isAllowed, "\(path)")
        }
    }

    @Test func bundleIDMatchingRules() {
        var installed = AppLeftovers.Installed()
        installed.bundleIDs = ["com.microsoft.vscode", "com.spotify.client"]
        installed.names = ["visualstudiocode", "spotify", "zoomus"]
        installed.commands = ["node", "gh"]
        #expect(AppLeftovers.match("com.microsoft.VSCode", installed: installed) != nil)
        #expect(AppLeftovers.match("com.microsoft.VSCode.ShipIt", installed: installed) != nil)
        #expect(AppLeftovers.match("com.spotify", installed: installed) != nil)         // shorter id
        #expect(AppLeftovers.match("ABCDE12345.com.spotify.client", installed: installed) != nil)
        #expect(AppLeftovers.match("com.someone.Spotify", installed: installed) != nil) // last part is a name
        #expect(AppLeftovers.match("Spotify", installed: installed) != nil)
        #expect(AppLeftovers.match("zoom.us", installed: installed) != nil)
        #expect(AppLeftovers.match("gh", installed: installed) != nil)
        #expect(AppLeftovers.match("com.gone.App", installed: installed) == nil)
        #expect(AppLeftovers.match("Gone App", installed: installed) == nil)
        #expect(AppLeftovers.owner(of: "com.foo.bar.plist", in: .preferences) == "com.foo.bar")
        #expect(AppLeftovers.owner(of: "ByHost", in: .preferences) == nil)
        #expect(AppLeftovers.owner(of: "com.foo.bar.savedState", in: .savedState) == "com.foo.bar")
    }

    // MARK: propose_cleanup

    @Test func proposalsAreCheckedAndMeasuredAndTouchNothing() throws {
        try mac.file("Library/Caches/Good/blob", bytes: 30_000)
        try mac.file("Library/Caches/Good/inner/blob", bytes: 1_000)
        try mac.file("Library/Caches/Kept/blob")
        try mac.file(".ssh/id_rsa")
        try mac.file(".Trash/old.zip")
        try mac.file("Documents/real", bytes: 4096)
        try mac.root.link("home/Desktop/shortcut", to: mac.home.appendingPathComponent("Documents/real"))
        try mac.keep("Library/Caches/Kept")
        let before = mac.snapshot()

        let out = mac.call("propose_cleanup", [
            "title": "Crumbs", "summary": "Old caches.", "confidence": "medium",
            "items": [
                ["path": "~/Library/Caches/Good", "reason": "cache"],
                ["path": "~/Library/Caches/Good/inner", "reason": "inside the first"],
                ["path": "~/Library/Caches/Good", "reason": "again"],
                ["path": "~/Library/Caches/Nope", "reason": "missing"],
                ["path": "~/Library/Caches", "reason": "too broad"],
                ["path": "~/Library/Caches/Kept", "reason": "kept"],
                ["path": "~/.ssh/id_rsa", "reason": "private"],
                ["path": "~/.Trash/old.zip", "reason": "already binned"],
                ["path": "~/Desktop/shortcut", "reason": "a link"],
                ["path": "/etc/hosts", "reason": "outside"],
                ["path": "", "reason": "nothing"],
            ],
        ])
        #expect(!out.isError)
        #expect(mac.snapshot() == before)   // nothing on disk changed

        func status(_ i: Int) -> (String?, String?) { (out.items[i]["status"]?.string, out.items[i]["why_rejected"]?.string) }
        #expect(status(0).0 == "accepted")
        #expect((out.items[0]["bytes"]?.int ?? 0) >= 31_000)   // measured by us
        #expect(out.items[0]["resolved_path"]?.string == mac.home.appendingPathComponent("Library/Caches/Good").path)
        #expect(status(1).1 == "Already covered by ~/Library/Caches/Good on this card.")
        #expect(status(2).1 == "Listed twice.")
        #expect(status(3).1 == "It isn't there.")
        #expect(status(4).1?.contains("Library folders") == true)
        #expect(status(5).1 == "You asked Bin Man to keep this.")
        #expect(status(6).1?.contains("SSH keys") == true)
        #expect(status(7).1?.contains("already in the Trash") == true)
        #expect(status(8).1?.contains("symlink") == true)
        #expect(status(9).1?.contains("outside your home") == true)
        #expect(status(10).1 == "No path given.")
        #expect(out.result["accepted"] == 1)
        #expect(out.result["rejected"] == 10)
        #expect(out.result["headline"]?.string?.hasSuffix("· 10 turned down") == true)

        // And the session's proposal comes from this result.
        let proposal = try #require(ClaudeStreamParser.proposal(id: "t1", result: out.result))
        #expect(proposal.title == "Crumbs")
        #expect(proposal.confidence == .medium)
        #expect(proposal.accepted.map(\.path) == [mac.home.appendingPathComponent("Library/Caches/Good").path])
        #expect(proposal.acceptedBytes == out.items[0]["bytes"]?.int)
        #expect(proposal.rejected.count == 10)
        #expect(proposal.items[3].rejection == "It isn't there.")
    }

    @Test func proposalLimitsAndEmptyProposals() throws {
        for i in 0..<52 { try mac.file("Library/Caches/c\(i)/x") }
        let items: [JSONValue] = (0..<52).map { ["path": .string("~/Library/Caches/c\($0)"), "reason": "cache"] }
        let out = mac.call("propose_cleanup", ["title": "Lots", "summary": "", "confidence": "high", "items": .array(items)])
        #expect(out.result["accepted"] == 50)
        #expect(out.items[51]["why_rejected"]?.string?.contains("Too many") == true)
        #expect(mac.call("propose_cleanup", ["title": "Nothing", "items": []]).isError)
    }

    @Test func proposalsNoteWhatsAlreadyOnTheKerb() throws {
        let url = try mac.file("Library/Caches/Out/blob")
        var kerb = KerbStore(directory: mac.support)
        let bins = [bin("caches", [CleanupSource(id: "c", name: "c", root: mac.home.appendingPathComponent("Library/Caches"))])]
        kerb.add(ScanItem(url: url.deletingLastPathComponent(), bytes: 1, modified: nil, sourceID: "c"), bin: bins[0],
                 policy: PathPolicy(home: mac.home))
        try kerb.save()
        let out = mac.call("propose_cleanup", ["title": "x", "summary": "", "confidence": "low",
                                               "items": [["path": "~/Library/Caches/Out", "reason": "r"]]])
        #expect(out.items[0]["already_on_kerb"] == true)
    }

    // MARK: disk_overview

    @Test func overviewReadsTheAppsRecordsWithoutChangingThem() throws {
        let cache = try mac.file("Library/Caches/Crumbs/blob", bytes: 50_000)
        let kept = try mac.file("Library/Caches/Kept/blob", bytes: 60_000)
        let bins = [bin("caches", [CleanupSource(id: "c", name: "c", root: mac.home.appendingPathComponent("Library/Caches"))])]
        let result = ScanResult(category: bins[0], items: [
            ScanItem(url: kept.deletingLastPathComponent(), bytes: 60_000, modified: nil, sourceID: "c"),
            ScanItem(url: cache.deletingLastPathComponent(), bytes: 50_000, modified: nil, sourceID: "c"),
        ])
        try LastScanStore(url: mac.support.appendingPathComponent("last-scan.json")).save(LastScanFile(results: [result]))
        try mac.keep("Library/Caches/Kept")
        var kerb = KerbStore(directory: mac.support)
        kerb.add(ScanItem(url: cache.deletingLastPathComponent(), bytes: 50_000, modified: nil, sourceID: "c"), bin: bins[0],
                 policy: PathPolicy(home: mac.home))
        try kerb.save()
        PreferencesStore(defaults: mac.defaults).binDay = BinDaySchedule(enabled: true, weekday: 5, hour: 9)
        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: mac.support.path).sorted()

        let out = mac.call("disk_overview")
        #expect(out.result["disk"]?["free"] == "250 GB")
        #expect(out.result["disk"]?["used_percent"] == 75)
        let caches = try #require(out.result["last_scan"]?["bins"]?[0])
        #expect(caches["items"] == 1)                     // the kept one is left out
        #expect(caches["bytes"] == 50_000)
        #expect(caches["biggest"]?[0]?["path"] == "~/Library/Caches/Crumbs")
        #expect(out.result["kerb"]?["items"] == 1)
        #expect(out.result["bin_day"]?.string?.contains("9:00") == true || out.result["bin_day"]?.string?.contains("9") == true)
        #expect(out.result["keep_list"] == 1)
        #expect(out.result["headline"] == "Checked the disk · 250 GB free")
        #expect(try FileManager.default.contentsOfDirectory(atPath: mac.support.path).sorted() == filesBefore)
    }

    @Test func overviewWithNothingSavedYet() {
        let out = mac.call("disk_overview")
        #expect(out.result["last_scan"]?.string?.contains("No scan") == true)
        #expect(out.result["bin_day"] == "not set")
        #expect(out.result["kerb"]?["items"] == 0)
    }

    @Test func anUnreadableKeepListIsLeftWhereItIs() throws {
        let keepFile = mac.support.appendingPathComponent("keep.json")
        try Data("{ not json".utf8).write(to: keepFile)
        _ = mac.call("list_folder", ["path": "~"])
        #expect(FileManager.default.fileExists(atPath: keepFile.path))   // the app deals with it, not us
    }

    // MARK: what_changed

    /// Two looks a week apart, saved where the app keeps them, and the clock set to the newer one.
    @discardableResult
    func twoLooks(old: [ScanSnapshot.Bin], new: [ScanSnapshot.Bin], oldFree: Int64? = 300_000_000_000,
                  newFree: Int64? = 250_000_000_000) throws -> (from: Date, to: Date) {
        let to = Date(timeIntervalSince1970: 1_796_461_200), from = to.addingTimeInterval(-7 * 86_400)
        let history = ScanHistory(snapshots: [ScanSnapshot(takenAt: from, freeBytes: oldFree, bins: old),
                                              ScanSnapshot(takenAt: to, freeBytes: newFree, bins: new)])
        var store = ScanHistoryStore(directory: mac.support)
        for s in history.snapshots { store.add(s) }
        try store.save()
        mac.now = to.addingTimeInterval(3_600)
        return (from, to)
    }

    func look(_ id: String, _ items: [(String, Int64)], count: Int? = nil) -> ScanSnapshot.Bin {
        ScanSnapshot.Bin(id: id, totalBytes: items.reduce(0) { $0 + $1.1 }, itemCount: count ?? items.count,
                         items: items.map { ScanSnapshot.Item(path: mac.home.appendingPathComponent($0.0).path, bytes: $0.1) })
    }

    @Test func whatChangedComparesTwoLooks() throws {
        try twoLooks(old: [look("caches", [("Library/Caches/Big", 1_000_000_000), ("Library/Caches/Gone", 20_000_000)]),
                           look("logs", [("Library/Logs/a", 1_000)])],
                     new: [look("caches", [("Library/Caches/Big", 4_000_000_000), ("Library/Caches/New", 50_000_000)]),
                           look("logs", [("Library/Logs/a", 2_000)])])
        let out = mac.call("what_changed")
        #expect(!out.isError)
        let r = out.result
        #expect(r["compared_days"] == 7 && r["asked_days"] == 7)
        #expect(r["from"] == "7 days ago" && r["to"] == "today")
        #expect(r["from_iso"]?.string?.hasPrefix("2026-11-28") == true)
        #expect(r["free_space_change_bytes"] == .int(-50_000_000_000))
        // Logs moved by a kilobyte: not listed.
        let bins = try #require(r["bins"]?.array)
        #expect(bins.count == 1)
        #expect(bins[0]["id"] == "caches" && bins[0]["change_bytes"] == .int(3_030_000_000))
        #expect(bins[0]["was_bytes"] == .int(1_020_000_000) && bins[0]["now_bytes"] == .int(4_050_000_000))
        let items = try #require(r["items"]?.array)
        #expect(items.map { $0["path"]?.string } == ["~/Library/Caches/Big", "~/Library/Caches/New", "~/Library/Caches/Gone", "~/Library/Logs/a"])
        #expect(items.map { $0["status"]?.string } == ["grown", "new", "gone", "grown"])
        #expect(r["collected_between"]?["bytes"] == 0)
        #expect(r["note_reach"] == nil)
        #expect(r["headline"]?.string?.contains("7 days") == true)
        #expect(r["headline"]?.string?.contains("caches +3") == true)
        // Asked further back than there is: it says so.
        let far = mac.call("what_changed", ["since_days": 30]).result
        #expect(far["compared_days"] == 7 && far["asked_days"] == 30)
        #expect(far["note_reach"]?.string?.contains("not the 30 days asked for") == true)
        // Out of range is clamped, not refused.
        #expect(mac.call("what_changed", ["since_days": 9_999]).result["asked_days"] == 180)
    }

    @Test func whatChangedWithOneLookOrNone() throws {
        let none = mac.call("what_changed")
        #expect(!none.isError)
        #expect(none.result["looks_saved"] == 0)
        #expect(none.result["headline"] == "No looks round saved yet")

        var store = ScanHistoryStore(directory: mac.support)
        store.add(ScanSnapshot(takenAt: mac.now.addingTimeInterval(-2 * 86_400), freeBytes: 1, bins: []))
        try store.save()
        let one = mac.call("what_changed")
        #expect(!one.isError)
        #expect(one.result["looks_saved"] == 1)
        #expect(one.result["only_look"] == "2 days ago")
        #expect(one.result["headline"] == "Only one look round so far (2 days ago)")
    }

    @Test func whatChangedNamesNothingKeptOrPrivate() throws {
        try mac.dir("Library/Caches/Kept")
        try mac.keep("Library/Caches/Kept")
        try twoLooks(old: [look("caches", [("Library/Caches/Kept", 10_000_000), ("Library/Caches/Open", 10_000_000)]),
                           look("big", [(".ssh/huge", 10_000_000)])],
                     new: [look("caches", [("Library/Caches/Kept", 90_000_000), ("Library/Caches/Open", 30_000_000)]),
                           look("big", [(".ssh/huge", 70_000_000)])],
                     oldFree: nil)
        let r = mac.call("what_changed").result
        let text = r.compactString
        #expect(!text.contains("Kept") && !text.contains(".ssh"))
        #expect(r["items"]?.array?.map { $0["path"]?.string } == ["~/Library/Caches/Open"])
        #expect(r["left_out_kept"] == 1 && r["left_out_private"] == 1)
        #expect(r["free_space_change"] == nil)   // not known then
    }

    @Test func whatChangedCountsWhatWasCollectedBetween() throws {
        let (from, to) = try twoLooks(old: [look("caches", [("Library/Caches/A", 3_000_000_000)])],
                                      new: [look("caches", [("Library/Caches/A", 1_000_000_000)])])
        var history = HaulHistory(directory: mac.support)
        let path = mac.home.appendingPathComponent("Library/Caches/A/x").path
        func item(_ bytes: Int64, restored: Bool = false) -> Haul.Item {
            Haul.Item(originalPath: path, bytes: bytes, trashPath: nil, binID: "caches", restored: restored)
        }
        history.record(Haul(date: from.addingTimeInterval(-60), trigger: .manual, items: [item(5)]))         // before: not counted
        history.record(Haul(date: from.addingTimeInterval(86_400), trigger: .manual, items: [item(1_500_000_000), item(400_000_000, restored: true)]))
        history.record(Haul(date: to.addingTimeInterval(-60), trigger: .binDay, items: [item(500_000_000)]))
        history.record(Haul(date: to.addingTimeInterval(60), trigger: .manual, items: [item(7)]))           // after: not counted
        try history.save()
        let r = mac.call("what_changed").result
        #expect(r["collected_between"]?["bytes"] == .int(2_000_000_000))
        #expect(r["collected_between"]?["items"] == 2)
        #expect(r["bins"]?.array?.first?["collected_between_bytes"] == .int(2_000_000_000))
        #expect(r["bins"]?.array?.first?["change_bytes"] == .int(-2_000_000_000))
    }

    // MARK: Turned down

    /// One of each tool's subjects on disk, and something turned down in each.
    func turnedDownMac() throws {
        try mac.file("Library/Caches/Turned/blob", bytes: 20_000)
        try mac.file("Library/Caches/Fine/blob", bytes: 10_000)
        try mac.file("Code/old/package.json", modified: old)
        try mac.file("Code/old/node_modules/lib/index.js", bytes: 40_000, modified: old)
        try mac.touch("Code/old/node_modules", old); try mac.touch("Code/old", old)
        try mac.file("Library/Application Support/com.gone.OldApp/data", modified: old)
        try mac.touch("Library/Application Support/com.gone.OldApp", old)
        try mac.file("Library/Caches/Lapsed/blob")
        let now = mac.now, day: TimeInterval = 86_400
        // Written as the app would have, plus one from long ago that has lapsed but is still in the
        // file (the app drops it next time it saves).
        let entries = [
            Decisions.Entry(path: mac.resolved("Library/Caches/Lapsed"), what: .unticked, at: now.addingTimeInterval(-200 * day)),
            Decisions.Entry(path: mac.resolved("Library/Caches/Turned"), what: .dismissed, at: now.addingTimeInterval(-21 * day)),
            Decisions.Entry(path: mac.resolved("Code/old/node_modules"), what: .later, at: now.addingTimeInterval(-2 * day),
                            until: now.addingTimeInterval(88 * day)),
            Decisions.Entry(path: mac.resolved("Library/Application Support/com.gone.OldApp"), what: .putBack, at: now),
        ]
        try VersionedJSON.write(DecisionsStore.File(schemaVersion: 1, entries: entries),
                                to: mac.support.appendingPathComponent(DecisionsStore.fileName))
    }

    @Test func everyLookingToolMarksWhatWasTurnedDown() throws {
        try turnedDownMac()
        let file = mac.support.appendingPathComponent(DecisionsStore.fileName)
        let before = try Data(contentsOf: file)

        let list = mac.call("list_folder", ["path": "~/Library/Caches"])
        #expect(list.item(named: "Turned")?["turned_down"] == "3 weeks ago")
        #expect(list.item(named: "Turned")?["ask_again_after"] == nil)
        #expect(list.item(named: "Fine")?["turned_down"] == nil)
        #expect(list.item(named: "Lapsed")?["turned_down"] == nil)   // lapsed: says nothing

        let measured = mac.call("measure", ["path": "~/Library/Caches/Turned"]).result
        #expect(measured["turned_down"] == "3 weeks ago")
        #expect(measured["proposable"] == true)                      // memory, not a refusal
        // A no to a folder covers what's inside it.
        #expect(mac.call("measure", ["path": "~/Library/Caches/Turned/blob"]).result["turned_down"] == "3 weeks ago")
        #expect(mac.call("measure", ["path": "~/Library/Caches"]).result["turned_down"] == nil)

        let largest = mac.call("largest_items", ["path": "~/Library/Caches", "depth": 1])
        #expect(largest.item(path: "~/Library/Caches/Turned")?["turned_down"] == "3 weeks ago")
        #expect(largest.item(path: "~/Library/Caches/Fine")?["turned_down"] == nil)

        let dev = mac.call("find_dev_leftovers", ["root": "~/Code", "stale_days": 90])
        let modules = try #require(dev.item(path: "~/Code/old/node_modules"))
        #expect(modules["turned_down"] == "2 days ago")
        let after = try #require(modules["ask_again_after"]?.string)
        #expect(after == ToolFormat.iso.string(from: mac.now.addingTimeInterval(88 * 86_400)))

        let apps = mac.call("find_app_leftovers")
        #expect(apps.item(path: "~/Library/Application Support/com.gone.OldApp")?["turned_down"] == "today")

        // Read, never written: the file is exactly as the app left it, lapsed entry and all.
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func proposingSomethingTurnedDownStillWorksAndSaysSo() throws {
        try turnedDownMac()
        let out = mac.call("propose_cleanup", ["title": "Again", "summary": "", "confidence": "medium",
                                               "items": [["path": "~/Library/Caches/Turned", "reason": "cache"],
                                                         ["path": "~/Library/Caches/Fine", "reason": "cache"],
                                                         ["path": "~/Library/Caches/Lapsed", "reason": "cache"]]])
        #expect(out.result["accepted"] == 3 && out.result["rejected"] == 0)
        #expect(out.items[0]["status"] == "accepted")
        #expect(out.items[0]["turned_down_before"] == "3 weeks ago")
        #expect(out.items[0]["turned_down"] == nil)
        #expect(out.items[1]["turned_down_before"] == nil)
        #expect(out.items[2]["turned_down_before"] == nil)
        // And the card still has all three.
        let proposal = try #require(ClaudeStreamParser.proposal(id: "t1", result: out.result))
        #expect(proposal.accepted.count == 3)
    }

    @Test func whatChangedMarksWhatWasTurnedDown() throws {
        try twoLooks(old: [look("caches", [("Library/Caches/Turned", 10_000_000), ("Library/Caches/Fine", 10_000_000)])],
                     new: [look("caches", [("Library/Caches/Turned", 90_000_000), ("Library/Caches/Fine", 30_000_000)])])
        let now = mac.now
        try mac.decide { $0.record(.takenIn, resolvedPath: mac.resolved("Library/Caches/Turned"), now: now.addingTimeInterval(-86_400)) }
        let r = mac.call("what_changed").result
        let items = try #require(r["items"]?.array)
        #expect(items.first { $0["path"] == "~/Library/Caches/Turned" }?["turned_down"] == "yesterday")
        #expect(items.first { $0["path"] == "~/Library/Caches/Fine" }?["turned_down"] == nil)
    }

    @Test func noRecordMeansNoMarks() throws {
        try mac.file("Library/Caches/Turned/blob")
        let out = mac.call("list_folder", ["path": "~/Library/Caches"])
        #expect(!out.result.compactString.contains("turned_down"))
        #expect(!FileManager.default.fileExists(atPath: mac.support.appendingPathComponent(DecisionsStore.fileName).path))
    }

    // MARK: offer_choices

    @Test func offerChoicesAcceptsTwoOrThree() throws {
        for choices: [JSONValue] in [["Mine", "A backup"], ["Mine", "A backup", "Not sure"]] {
            let out = mac.call("offer_choices", ["question": "Is ~/Archive/2019 yours?", "choices": .array(choices)])
            #expect(!out.isError)
            #expect(out.result["question"] == "Is ~/Archive/2019 yours?")
            #expect(out.result["choices"] == .array(choices))
            #expect(out.result["showing"] == true)
            #expect(out.result["answered"] == false)
            // Says nothing's been answered and to stop and wait; and that a second call replaces it.
            let note = try #require(out.result["note"]?.string)
            #expect(note.contains("Nothing has been answered yet"))
            #expect(note.contains("End your reply now and wait"))
            #expect(note.contains("replaces"))
            #expect(out.result["headline"]?.string?.contains("\(choices.count) answers") == true)
        }
    }

    @Test func offerChoicesRefusesTheWrongCount() {
        for choices: [JSONValue] in [[], ["Only one"], ["One", "Two", "Three", "Four"]] {
            let out = mac.call("offer_choices", ["question": "Which?", "choices": .array(choices)])
            #expect(out.isError)
            #expect(out.result["error"]?.string?.contains("Offer 2 or 3 choices, not \(choices.count)") == true)
            #expect(out.result["headline"] == "Couldn't put that question")
        }
        #expect(mac.call("offer_choices", ["question": "Which?"]).isError)
        #expect(mac.call("offer_choices", ["question": "Which?", "choices": "Yes, No"]).isError)
        #expect(mac.call("offer_choices", ["question": "Which?", "choices": ["Yes", 2]]).isError)
    }

    @Test func offerChoicesChecksLengths() {
        let label40 = String(repeating: "a", count: 40), label41 = String(repeating: "a", count: 41)
        let q140 = String(repeating: "q", count: 139) + "?", q141 = String(repeating: "q", count: 140) + "?"
        #expect(!mac.call("offer_choices", ["question": .string(q140), "choices": [.string(label40), "b"]]).isError)
        let longLabel = mac.call("offer_choices", ["question": "Which?", "choices": [.string(label41), "b"]])
        #expect(longLabel.isError)
        #expect(longLabel.result["error"]?.string?.contains("40 characters or fewer") == true)
        let longQuestion = mac.call("offer_choices", ["question": .string(q141), "choices": ["a", "b"]])
        #expect(longQuestion.isError)
        #expect(longQuestion.result["error"]?.string?.contains("141 characters") == true)
        #expect(mac.call("offer_choices", ["question": "   \n ", "choices": ["a", "b"]]).isError)
        #expect(mac.call("offer_choices", ["choices": ["a", "b"]]).isError)
        #expect(mac.call("offer_choices", ["question": "Which?", "choices": ["a", "  \n\t "]]).isError)
        // Counted after tidying: padding doesn't make a label too long.
        #expect(!mac.call("offer_choices", ["question": "Which?", "choices": [.string("   " + label40 + "\n\n"), "b"]]).isError)
    }

    @Test func offerChoicesRefusesDuplicates() {
        let same = mac.call("offer_choices", ["question": "Which?", "choices": ["Keep it", "keep  it"]])
        #expect(same.isError)
        #expect(same.result["error"]?.string?.contains("offered twice") == true)
        #expect(mac.call("offer_choices", ["question": "Which?", "choices": ["Keep it", "Bin it", "Keep it\n"]]).isError)
    }

    @Test func offerChoicesTidiesWhitespaceAndNewlines() {
        let out = mac.call("offer_choices", ["question": "  Is this\nyours,\r\n  or a   backup?  ",
                                             "choices": ["  Mine,\nkeep it ", "\tA backup\t"]])
        #expect(!out.isError)
        #expect(out.result["question"] == "Is this yours, or a backup?")
        #expect(out.result["choices"] == ["Mine, keep it", "A backup"])
    }

    @Test func offerChoicesChangesNothing() throws {
        try mac.file("Archive/2019/photo.jpg")
        let before = try FileManager.default.subpathsOfDirectory(atPath: mac.root.url.path).sorted()
        _ = mac.call("offer_choices", ["question": "Is ~/Archive/2019 yours?", "choices": ["Mine", "A backup"]])
        _ = mac.call("offer_choices", ["question": "", "choices": ["Mine"]])
        #expect(try FileManager.default.subpathsOfDirectory(atPath: mac.root.url.path).sorted() == before)
    }

    // MARK: Definitions

    @Test func everyToolHasAnObjectSchemaAndADescription() {
        #expect(MCPTools.definitions.map(\.name) == ["disk_overview", "list_folder", "measure", "largest_items",
                                                    "find_dev_leftovers", "find_app_leftovers", "preview_uninstall", "memory_overview",
                                                    "propose_cleanup", "what_changed", "offer_choices"])
        for d in MCPTools.definitions {
            #expect(d.inputSchema["type"] == "object", "\(d.name)")
            #expect(d.description.count > 80, "\(d.name)")
        }
        #expect(MCPTools.allowedToolNames.first == "mcp__binman__disk_overview")
        #expect(mac.tools().call("rm_rf", arguments: [:]) == nil)
    }
}
