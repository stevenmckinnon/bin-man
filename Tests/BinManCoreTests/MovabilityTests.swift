import Foundation
import Testing
@testable import BinManCore

/// Never offer what this user can't move; and when something stays, say why, truly.
@Suite struct MovabilityTests {
    let home: TempDir
    init() throws { home = try TempDir() }

    func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
    }

    /// The container guard on, for a stand-in home, without touching the real one.
    func guarded(fullDiskAccess: Bool = false) -> PathPolicy {
        PathPolicy(home: home.url, moveFacts: SystemMoveFacts(realHome: home.url, fullDiskAccess: fullDiskAccess))
    }

    // MARK: Who can move what

    @Test func aFolderTheUserCantWriteToBelongsToTheSystem() throws {
        // As ~/Library/Logs/Logitech: root-owned, 755. Not writable by us stands in for not ours.
        let logitech = try home.dir("Library/Logs/Logitech")
        try home.file("Library/Logs/Logitech/LogiOptionsPlus/x.log")
        chmod(logitech.path, 0o555)
        defer { chmod(logitech.path, 0o755) }
        #expect(SystemMoveFacts.systemHold(logitech.path))
        #expect(PathPolicy(home: home.url).hold(logitech) == .system)
        // A file in it can't go either (its folder isn't writable).
        #expect(PathPolicy(home: home.url).hold(home.path("Library/Logs/Logitech/LogiOptionsPlus")) == .system)
    }

    @Test func lockedOrDeniedThingsCantMoveEither() throws {
        let locked = try home.file("Library/Caches/locked.bin")
        try run("/usr/bin/chflags", ["uchg", locked.path])
        defer { try? run("/usr/bin/chflags", ["nouchg", locked.path]) }
        #expect(SystemMoveFacts.systemHold(locked.path))
        let denied = try home.dir("Library/Caches/denied")
        try run("/bin/chmod", ["+a", "everyone deny delete", denied.path])
        defer { try? run("/bin/chmod", ["-N", denied.path]) }
        #expect(SystemMoveFacts.systemHold(denied.path))
        let fine = try home.file("Library/Caches/fine.bin")
        #expect(!SystemMoveFacts.systemHold(fine.path))
    }

    @Test func containersNeedFullDiskAccessInTheRealHomeOnly() throws {
        let container = try home.dir("Library/Containers/email.dove")
        let group = try home.dir("Library/Group Containers/group.email.dove.shared")
        let cache = try home.dir("Library/Caches/email.dove")
        #expect(guarded().hold(container) == .needsFullDiskAccess)
        #expect(guarded().hold(group) == .needsFullDiskAccess)
        #expect(guarded().hold(cache) == nil)
        #expect(guarded(fullDiskAccess: true).hold(container) == nil)
        // A stand-in home's containers aren't the real guarded ones.
        let elsewhere = PathPolicy(home: home.url, moveFacts: SystemMoveFacts(realHome: URL(fileURLWithPath: "/Users/nobody-here"), fullDiskAccess: false))
        #expect(elsewhere.hold(container) == nil)
    }

    // MARK: Never offered

    @Test func theScannerCountsWhatItCantMoveInsteadOfOfferingIt() async throws {
        try home.file("Library/Logs/Mine/a.log")
        let theirs = try home.dir("Library/Logs/Logitech")
        try home.file("Library/Logs/Logitech/b.log")
        chmod(theirs.path, 0o555)
        defer { chmod(theirs.path, 0o755) }
        let logs = CleanupCategory.catalog(home: home.url).filter { $0.id == "logs" }
        let result = try #require(await collect(DiskScanner(bins: logs, policy: PathPolicy(home: home.url)))["logs"])
        #expect(result.items.map(\.name) == ["Mine"])
        #expect(result.held.map(\.name) == ["Logitech"] && result.held.first?.hold == .system)
        #expect(result.heldBytes > 0)
    }

    @Test func theKerbRefusesItAndDropsItIfItWasAlreadyOut() throws {
        let theirs = try home.dir("Library/Logs/Logitech")
        try home.file("Library/Logs/Logitech/b.log")
        let logs = try #require(CleanupCategory.catalog(home: home.url).first { $0.id == "logs" })
        let item = ScanItem(url: theirs, bytes: 1, modified: nil, sourceID: "logs.library")
        var kerb = KerbStore(directory: nil)
        #expect(kerb.add(item, bin: logs, policy: PathPolicy(home: home.url)) == .added) // movable today
        chmod(theirs.path, 0o555)
        defer { chmod(theirs.path, 0o755) }
        var fresh = KerbStore(directory: nil)
        #expect(fresh.add(item, bin: logs, policy: PathPolicy(home: home.url)) == .refused(HoldReason.system.explanation))
        let drops = kerb.validate(bins: [logs], policy: PathPolicy(home: home.url))
        #expect(drops.map(\.reason) == [.refused(HoldReason.system.explanation)])
        #expect(kerb.isEmpty)
    }

    @Test func headOfficeCantProposeIt() throws {
        let theirs = try home.dir("Library/Caches/RootOwned")
        chmod(theirs.path, 0o555)
        defer { chmod(theirs.path, 0o755) }
        let tools = MCPTools(environment: ToolEnvironment(home: home.url, supportDirectory: nil, appFolders: []))
        let out = try #require(tools.call("propose_cleanup", arguments: [
            "title": "t", "summary": "s", "confidence": "high", "items": [["path": .string(theirs.path), "reason": "r"]],
        ]))
        #expect(out.result["items"]?.array?.first?["why_rejected"]?.string == HoldReason.system.explanation)
    }

    @Test func theUninstallCardShowsAGuardedContainerButNeverTicksIt() throws {
        let mac = try UninstallMac()
        try mac.app("Dove.app", id: "email.dove", name: "Dove")
        try mac.libraryDir("Containers/email.dove")
        try mac.libraryDir("Caches/email.dove")
        let info = try mac.appPolicy().check(mac.root.appendingPathComponent("Dove.app")).get()
        let policy = PathPolicy(home: mac.home.url, moveFacts: SystemMoveFacts(realHome: mac.home.url, fullDiskAccess: false))
        let plan = UninstallPlanner(policy: policy, appFolders: [mac.root], signing: mac.signing).plan(for: info)
        let container = try #require(plan.items.first { $0.kind == .containers })
        #expect(container.hold == .needsFullDiskAccess)
        #expect(!plan.defaultTicks(appStays: false).contains(container.path))
        var kerb = KerbStore(directory: nil)
        _ = kerb.putOutUninstall(app: ApprovedApp(info), name: "Dove", appBytes: 1, leftovers: plan.items, owners: plan.owners,
                                 apps: mac.appPolicy(), policy: policy)
        #expect(!kerb.contains(path: container.path)) // even if the caller passes it
        #expect(kerb.contains(path: plan.items.first { $0.kind == .caches }!.path))
    }

    // MARK: Why it stayed

    static let guardError = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                                    userInfo: [NSLocalizedDescriptionKey: "“email.dove” couldn’t be moved to the trash because you don’t have permission to access it.",
                                               NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -5000)])

    @Test func errorsAreClassifiedWithTheirRawDetails() throws {
        let facts = SystemMoveFacts(realHome: home.url, fullDiskAccess: false)
        let inContainers = home.path("Library/Containers/email.dove").path
        let p = CollectProblem.from(error: Self.guardError, path: inContainers, facts: facts)
        #expect(p.code == .needsFullDiskAccess)
        #expect(p.errorDomain == NSCocoaErrorDomain && p.errorCode == 513 && p.underlyingDomain == NSOSStatusErrorDomain && p.underlyingCode == -5000)
        #expect(p.technical.contains("code needsFullDiskAccess") && p.technical.contains("NSCocoaErrorDomain 513"))
        #expect(CollectProblem.from(error: Self.guardError, path: home.path("Library/Caches/x").path, facts: facts).code == .noPermission)
        #expect(CollectProblem.from(error: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)), path: inContainers, facts: facts).code == .needsFullDiskAccess)
        #expect(CollectProblem.from(error: NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError), path: "/x", facts: facts).code == .gone)
        #expect(CollectProblem.from(error: NSError(domain: "Other", code: 9), path: "/x", facts: facts).code == .trashFailed)
    }

    struct GuardedTrasher: Trasher {
        func trash(_ url: URL) throws -> URL? { throw MovabilityTests.guardError }
    }

    @Test func aGuardedFailureIsKeptOnTheKerbAndInTheHaul() throws {
        // Full Disk Access "on" up front (so it's offered), but the move is refused the way macOS refuses it.
        let mac = try UninstallMac()
        try mac.app("Dove.app", id: "email.dove", name: "Dove")
        try mac.libraryDir("Containers/email.dove")
        try mac.libraryDir("Caches/email.dove")
        let policy = PathPolicy(home: mac.home.url, moveFacts: SystemMoveFacts(realHome: mac.home.url, fullDiskAccess: true))
        let info = try mac.appPolicy().check(mac.root.appendingPathComponent("Dove.app")).get()
        let plan = UninstallPlanner(policy: policy, appFolders: [mac.root], signing: mac.signing).plan(for: info)
        var kerb = KerbStore(directory: nil)
        let container = try #require(plan.items.first { $0.kind == .containers })
        chmod(info.path, 0o555)
        defer { chmod(info.path, 0o755) }
        _ = kerb.putOutLeftovers(app: info, leftovers: [container], owners: plan.owners, apps: mac.appPolicy(), policy: policy)
        #expect(kerb.count == 1)
        var history = HaulHistory(directory: nil)
        let lorry = Lorry(collector: Collector(policy: policy, trasher: GuardedTrasher(), apps: mac.appPolicy(), running: NothingRunning()),
                          bins: CleanupCategory.kerbBins(home: mac.home.url))
        let summary = lorry.collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.collected.isEmpty && summary.failed.first?.problem.code == .needsFullDiskAccess)
        #expect(kerb.items.first?.lastProblem?.underlyingCode == -5000)
        #expect(Voice.collectionOutcome(moved: 0, bytes: 0, stuck: summary.failed.map(\.problem.code)).contains("Full Disk Access"))
        #expect(history.hauls.isEmpty) // nothing went: no haul, the reason lives on the kerb item
        // Kept across a save and load.
        let dir = try TempDir()
        var saved = KerbStore(directory: dir.url)
        _ = saved.putOutLeftovers(app: info, leftovers: [container], owners: plan.owners, apps: mac.appPolicy(), policy: policy)
        saved.setProblem(kerb.items.first?.lastProblem, path: container.path)
        try saved.save()
        #expect(KerbStore(directory: dir.url).items.first?.lastProblem?.code == .needsFullDiskAccess)
    }

    // MARK: His lines are true

    @Test(arguments: [
        (0, [CollectProblem.Code.needsFullDiskAccess, .needsFullDiskAccess, .needsFullDiskAccess, .system]),
        (0, [CollectProblem.Code.system]),
        (2, [CollectProblem.Code.running]),
        (5, [CollectProblem.Code.noPermission, .system, .system]),
    ] as [(Int, [CollectProblem.Code])])
    func collectionLines(moved: Int, stuck: [CollectProblem.Code]) {
        let lines = Lines.capturing { _ = Voice.collectionOutcome(moved: moved, bytes: 123_000_000, stuck: stuck) }.flatMap(\.options)
        for line in lines {
            #expect(!line.contains("Mostly"), "\(line)")
            if moved == 0 {
                #expect(line.contains("Nothing") || line.contains("empty") || line.contains("Not a thing"), "\(line)")
                #expect(!line.contains("went (") && !line.contains("Took"), "\(line)")
            } else {
                #expect(line.contains("\(stuck.count) stayed"), "\(line)")
                #expect(line.contains("\(moved)") || line.contains("123"), "\(line)")
            }
            #expect(line.count <= Voice.bubbleLimit, "\(line)")
        }
        #expect(Voice.stuckReasons([.needsFullDiskAccess, .needsFullDiskAccess, .needsFullDiskAccess, .system]) == "3 need Full Disk Access, 1 belongs to the system")
        #expect(Voice.commonestReason([.system]) == "1 belongs to the system")
        #expect(Voice.commonestReason([.system, .system, .running]) == "2 belong to the system and more")
    }
}
