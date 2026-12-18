import Foundation
import Testing
@testable import BinManCore

@Suite struct AIToolsTests {
    let home: TempDir
    init() throws { home = try TempDir() }

    /// Says something is running from whatever paths it's given.
    final class Running: RunningAppProbe, @unchecked Sendable {
        var paths: Set<String> = []
        func processes(inside bundlePath: String) -> [Int32] { paths.contains(bundlePath) ? [4242] : [] }
        func processes(runningFrom path: String) -> [Int32] { paths.contains(path) ? [4242] : [] }
    }

    static let versions = ".local/share/claude/versions/"
    var policy: PathPolicy { PathPolicy(home: home.url, moveFacts: AlwaysMovable()) }
    var bin: CleanupCategory { CleanupCategory.catalog(home: home.url).first { $0.id == AITools.binID }! }
    func items(running: any RunningAppProbe = NothingRunning()) async -> [ScanItem] {
        let bin = bin
        return await DiskScanner(bins: [bin], policy: policy, running: running).scan(bin).items
    }

    /// A build the way Claude Code 2.1.347 and later keeps one: a folder in `bundles` and a link beside it.
    func bundle(_ version: String, id: String = "abc123.1") throws {
        let program = "bundles/\(version)@\(id)/claude.app/Contents/MacOS/claude"
        try home.file(Self.versions + program, bytes: 2_000_000)
        try home.link(Self.versions + version, to: home.path(Self.versions + program))
    }

    /// One old single-file build, one old bundle, the bundle in use, and things that aren't builds.
    func builds(launcher: String? = "2.1.353") throws {
        try home.file(Self.versions + "2.1.300", bytes: 2_000_000)
        try bundle("2.1.340")
        try bundle("2.1.353", id: "def456.2")
        try home.file(Self.versions + "notes.txt", bytes: 2_000_000)
        try home.file(Self.versions + "bundles/staging/x", bytes: 2_000_000)
        try home.file(Self.versions + "2.1.999@loose", bytes: 2_000_000)
        if let launcher { try home.link(".local/bin/claude", to: home.path(Self.versions + launcher)) }
    }

    func editors() throws {
        let cursor = "Library/Application Support/Cursor/"
        try home.file(cursor + "Cache/Cache_Data/a", bytes: 2_000_000)
        try home.file(cursor + "CachedData/abc/x.code", bytes: 2_000_000)
        try home.file(cursor + "GPUCache/data_0", bytes: 2_000_000)
        try home.dir(cursor + "Code Cache")
        try home.file(cursor + "User/settings.json", bytes: 2_000_000)
        try home.file(cursor + "User/globalStorage/state.vscdb", bytes: 2_000_000)
        try home.file(cursor + "Cookies", bytes: 2_000_000)
        try home.file(cursor + "Local Storage/leveldb/a", bytes: 2_000_000)
        try home.file(cursor + "logs/main.log", bytes: 2_000_000)
        try home.file("Library/Application Support/Claude/Cache.noindex/a", bytes: 2_000_000)
        try home.file("Library/Application Support/Claude/vm_bundles/claudevm.bundle/disk", bytes: 2_000_000)
        try home.file("Library/Application Support/Slack/Cache/a", bytes: 2_000_000)
    }

    @Test func theBinIsGreenAndAfterPackages() {
        let all = CleanupCategory.catalog(home: home.url)
        #expect(all.firstIndex { $0.id == AITools.binID } == all.firstIndex { $0.id == "packages" }.map { $0 + 1 })
        #expect(bin.safety == .safe)
        #expect(Set(bin.sources.map(\.id)).count == bin.sources.count)
    }

    @Test func oldBuildsButNeverTheOneInUse() async throws {
        try builds()
        let found = await items()
        #expect(Set(found.map(\.name)) == ["Claude Code 2.1.300", "Claude Code 2.1.340"])
        #expect(Set(found.map(\.url.lastPathComponent)) == ["2.1.300", "2.1.340@abc123.1"], "the bundle's folder, never the link beside it")
        #expect(found.allSatisfy { $0.sourceID == AITools.buildsSourceID })
    }

    @Test func withoutTheCommandNothingIsOffered() async throws {
        try builds(launcher: nil)
        #expect(await items().isEmpty)
        // Nor when `claude` is somebody else's: an npm install, say.
        try home.file("elsewhere/claude", bytes: 10)
        try home.link(".local/bin/claude", to: home.path("elsewhere/claude"))
        #expect(await items().isEmpty)
        let root = home.path(Self.versions).path
        #expect(AITools.problem(root + "/2.1.300", root: root, kind: .claudeBuilds, running: NothingRunning()) == .cantTell)
    }

    @Test func rolledBackTheNewestStaysToo() async throws {
        try builds(launcher: "2.1.300")
        #expect(await items().map(\.name) == ["Claude Code 2.1.340"])
        let root = home.path(Self.versions).path
        #expect(AITools.problem(root + "/2.1.300", root: root, kind: .claudeBuilds, running: NothingRunning()) == .inUse)
        #expect(AITools.problem(root + "/bundles/2.1.353@def456.2", root: root, kind: .claudeBuilds, running: NothingRunning()) == .newest)
    }

    @Test func aBuildWithASessionOnItStays() async throws {
        try builds()
        let running = Running()
        running.paths = [home.path(Self.versions + "bundles/2.1.340@abc123.1").path]
        #expect(await items(running: running).map(\.name) == ["Claude Code 2.1.300"])
        // And if the session starts after it was ticked, the lorry leaves it.
        let trasher = RecordingTrasher()
        let collector = Collector(policy: policy, trasher: trasher, running: running)
        let item = ScanItem(url: home.path(Self.versions + "bundles/2.1.340@abc123.1"), bytes: 1, modified: nil, sourceID: AITools.buildsSourceID)
        let report = collector.moveToTrash([.init(item: item, bin: bin)])[0]
        #expect(!report.outcome.succeeded && report.problem?.code == .running)
        #expect(trasher.paths.isEmpty)
    }

    @Test func theRealProcessTableSeesAProgramAndWhatsInsideAFolder() {
        struct Table: ProcessTable {
            func processes() -> [ProcessRecord] {
                [ProcessRecord(pid: 7, ppid: 1, uid: 501, path: "/Users/x/.local/share/claude/versions/2.1.300", footprint: 0, started: nil),
                 ProcessRecord(pid: 8, ppid: 1, uid: 501, path: "/Users/x/.local/share/claude/versions/bundles/2.1.340@a.1/claude.app/Contents/MacOS/claude", footprint: 0, started: nil)]
            }
        }
        let probe = ProcessTableProbe(table: Table())
        let versions = "/Users/x/.local/share/claude/versions"
        #expect(probe.processes(runningFrom: versions + "/2.1.300") == [7])
        #expect(probe.processes(runningFrom: versions + "/bundles/2.1.340@a.1") == [8])
        #expect(probe.processes(runningFrom: versions + "/2.1.30").isEmpty, "a longer name isn't inside a shorter one")
    }

    @Test func theCollectorTakesOnlyOldBuilds() throws {
        try builds()
        let trasher = RecordingTrasher()
        let bin = bin
        let collector = Collector(policy: policy, trasher: trasher, running: NothingRunning())
        func run(_ path: String) -> Bool {
            let item = ScanItem(url: home.path(Self.versions + path), bytes: 1, modified: nil, sourceID: AITools.buildsSourceID)
            return collector.moveToTrash([.init(item: item, bin: bin)])[0].outcome.succeeded
        }
        for path in ["bundles/2.1.353@def456.2", "bundles", "notes.txt", "bundles/staging", "2.1.999@loose", "2.1.340", "2.1.353",
                     "bundles/2.1.340@abc123.1/claude.app"] {
            #expect(!run(path), "\(path)")
        }
        #expect(trasher.paths.isEmpty)
        #expect(run("2.1.300"))
        #expect(run("bundles/2.1.340@abc123.1"))
    }

    @Test func claudeCodeItselfIsRefusedWhoeverAsks() throws {
        try builds()
        for path in [".local/share/claude", ".local/share/claude/versions", Self.versions + "bundles", Self.versions + "notes.txt",
                     Self.versions + "bundles/2.1.353@def456.2", Self.versions + "bundles/2.1.340@abc123.1/claude.app",
                     Self.versions + "bundles/staging"] {
            #expect(!policy.mayBin(home.path(path)).isAllowed, "\(path)")
        }
        for path in [Self.versions + "2.1.300", Self.versions + "bundles/2.1.340@abc123.1"] {
            #expect(policy.mayBin(home.path(path)).isAllowed, "\(path)")
        }
        // Head office runs on the build in use: it can't propose it, or the folder it's in.
        let env = ToolEnvironment(home: home.url, supportDirectory: nil, appFolders: [])
        let out = try #require(MCPTools(environment: env).call("propose_cleanup", arguments: [
            "title": "Claude", "summary": "x", "confidence": "high",
            "items": [["path": "~/.local/share/claude/versions", "reason": "big"],
                      ["path": "~/.local/share/claude/versions/bundles/2.1.353@def456.2", "reason": "big"],
                      ["path": "~/.local/share/claude/versions/2.1.300", "reason": "old"]],
        ]))
        #expect(out.result["accepted"] == 1)
    }

    @Test func editorsCachesAndNothingBesideThem() async throws {
        try editors()
        let found = await items()
        #expect(Set(found.map { $0.sourceID + "/" + $0.name }) == ["aitools.cache.cursor/Cache", "aitools.cache.cursor/CachedData",
                                                                   "aitools.cache.cursor/GPUCache", "aitools.cache.claude/Cache.noindex"])
        let trasher = RecordingTrasher()
        let bin = bin
        let collector = Collector(policy: policy, trasher: trasher, running: NothingRunning())
        func run(_ path: String, _ source: String = "aitools.cache.cursor") -> Bool {
            let item = ScanItem(url: home.path("Library/Application Support/" + path), bytes: 1, modified: nil, sourceID: source)
            return collector.moveToTrash([.init(item: item, bin: bin)])[0].outcome.succeeded
        }
        for path in ["Cursor", "Cursor/User", "Cursor/User/settings.json", "Cursor/Cookies", "Cursor/Local Storage", "Cursor/logs",
                     "Cursor/Cache/Cache_Data", "Slack/Cache"] {
            #expect(!run(path), "\(path)")
        }
        #expect(!run("Claude/vm_bundles", "aitools.cache.claude"))
        #expect(trasher.paths.isEmpty)
        #expect(run("Cursor/Cache"))
        #expect(run("Claude/Cache.noindex", "aitools.cache.claude"))
    }

    @Test func droppedThingsOnlyJoinWhenTheyreTheBinsOwn() throws {
        try builds()
        try editors()
        let bins = CleanupCategory.kerbBins(home: home.url)
        var kerb = KerbStore(directory: nil)
        #expect(kerb.drop(home.path("Library/Application Support/Cursor/Cache"), bytes: 1, bins: bins, policy: policy).binID == AITools.binID)
        #expect(kerb.drop(home.path("Library/Application Support/Cursor/logs"), bytes: 1, bins: bins, policy: policy).binID == CleanupCategory.droppedID)
        #expect(kerb.drop(home.path(Self.versions + "2.1.300"), bytes: 1, bins: bins, policy: policy).binID == AITools.binID)
        #expect(kerb.items.contains { $0.name == "Claude Code 2.1.300" })
        #expect(kerb.drop(home.path(Self.versions + "bundles/2.1.353@def456.2"), bytes: 1, bins: bins, policy: policy).binID == nil)
    }

    @Test func linksAndKeptThingsAreLeftAlone() async throws {
        let outside = try TempDir()
        try outside.file("Cursor/Cache/a", bytes: 2_000_000)
        try home.link("Library/Application Support/Cursor", to: outside.path("Cursor"))
        try home.file("Other/a", bytes: 2_000_000)
        try home.link("Library/Application Support/Code/Cache", to: home.path("Other"))
        #expect(await items().isEmpty)

        try home.file("Library/Application Support/Windsurf/Cache/a", bytes: 2_000_000)
        #expect(await items().count == 1)
        var kept = policy
        kept.keep = KeepList(entries: [KeepList.Entry(path: home.path("Library/Application Support/Windsurf/Cache").path, added: Date())])
        let bin = bin
        #expect(await DiskScanner(bins: [bin], policy: kept, running: NothingRunning()).scan(bin).items.isEmpty)
    }

    @Test func versionsAreOnlyNumbers() {
        #expect(AITools.version("2.1.337", bundle: false) == [2, 1, 337])
        #expect(AITools.version("2.1.347@868551ef31b5.30613955", bundle: true) == [2, 1, 347])
        for name in ["latest", "2", "2.", ".1", "2.x.1", "2.1.337.lock", "2.1.337@", "v2.1.337", "bundles", "２.１.３"] {
            #expect(AITools.version(name, bundle: false) == nil && AITools.version(name, bundle: true) == nil, "\(name)")
        }
        #expect(AITools.version("2.1.337", bundle: true) == nil && AITools.version("2.1.337@a", bundle: false) == nil)
        #expect([2, 1, 99].lexicographicallyPrecedes([2, 1, 100]))
        #expect(AITools.name(forPath: "/Users/x/Documents/2.1.337") == nil)
    }
}
