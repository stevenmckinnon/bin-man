import BinManCore
import Foundation

/// Read-only looks at the real Mac for 0.13's features. They print and change nothing: no record
/// is written, no file moved, the keep list is read without ever being set aside.
/// - `--projects-probe`: the project folders found, then every old project with its candidate
///   folders, sizes and "last worked on", with timings.
/// - `--survey-probe`: a whole weigh-in of home, with the time, the memory and the biggest rows
///   (`--threads N`; `--names` prints names, otherwise only sizes and counts; `--store`
///   runs it through the screen's store and times the main thread).
/// - `--leftovers-probe [--why]`: what the "Moved out" bin would list, from the real index of what's
///   installed; `--why` adds every id left alone and the reason.
/// - `--names-probe [--names]`: how many rows of App caches and Logs would show an app's name, and how
///   long that takes; `--names` lists them.
/// - `--models-probe`: the AI models the Big files bin would list.
/// - `--aitools-probe`: what the AI tools bin would list, and each Claude Code build it leaves and why.
/// - `--uninstall-probe <path to .app>`: what the uninstall card would list for that app, with
///   the match evidence, what's left alone and why, or why it would be refused.
@MainActor
enum Probes {
    static func handle(_ args: [String]) -> Bool {
        if let i = args.firstIndex(of: "--projects-probe") {
            // Extra folders to search, as if added in Settings (nothing is saved).
            let days = args.firstIndex(of: "--days").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil }
            projects(extra: Array(args.dropFirst(i + 1).prefix { !$0.hasPrefix("--") }), days: days)
            return true
        }
        if args.contains("--survey-probe") { SurveyProbe.run(args); return true }
        if args.contains("--collect-preview") { collectPreview(); return true }
        if args.contains("--scan-probe") { scanProbe(); return true }
        if args.contains("--leftovers-probe") { leftovers(verbose: args.contains("--why")); return true }
        if args.contains("--names-probe") { appNames(list: args.contains("--names")); return true }
        if args.contains("--models-probe") { models(); return true }
        if args.contains("--aitools-probe") { aiTools(); return true }
        if let i = args.firstIndex(of: "--uninstall-probe") {
            let paths = args.dropFirst(i + 1).prefix { !$0.hasPrefix("--") }
            for path in paths { uninstall(path) }
            if paths.isEmpty { print("usage: BinMan --uninstall-probe /Applications/Some.app [more.app…]") }
            return true
        }
        return false
    }

    private static var keep: KeepList { KeepListStore(directory: SupportFiles.defaultDirectory, readOnly: true).list }

    private static func display(_ path: String) -> String {
        let home = AppPaths.home.path
        return path.hasPrefix(home + "/") ? "~/" + path.dropFirst(home.count + 1) : path
    }

    static func projects(extra: [String] = [], days override: Int? = nil) {
        let home = AppPaths.home
        let scan = PreferencesStore(defaults: AppPaths.defaults).scan
        let policy = PathPolicy(home: home, keep: keep)
        let started = Date()
        let roots = ProjectFinder.roots(home: home, extra: scan.projectFolders + extra, policy: policy)
        print("Project folders (\(roots.count)):")
        for root in roots { print("  \(display(root.path))") }
        if roots.isEmpty { print("  none: the bin would show \"Add a project folder…\"") }
        let finder = ProjectFinder(policy: policy)
        var total: Int64 = 0
        var all = ProjectSearch()
        for root in roots {
            let t = Date()
            let search = finder.search(roots: [root], olderThanDays: override ?? scan.projectsAgeDays, now: Date())
            all.merge(search)
            print("\n\(display(root.path)): \(search.projects.count) old, \(search.active) active, \(search.tooBig) too big to judge, \(search.kept) kept · searched in \(String(format: "%.2f", Date().timeIntervalSince(t))) s")
            for project in search.projects.sorted(by: { $0.lastWorked < $1.lastWorked }) {
                print("  \(display(project.path))  last worked on \(ProjectActivity.ago(project.lastWorked)) (\(ISO8601DateFormatter().string(from: project.lastWorked)))")
                for candidate in project.candidates {
                    let bytes = ItemSize.onDisk(URL(fileURLWithPath: candidate.path), policy: policy) ?? 0
                    total += bytes
                    print("    \(candidate.relative)  \(bytes.bytesString)  [\(candidate.evidence)]  \(candidate.rule.reason)")
                }
            }
        }
        print("\nOld projects: \(all.projects.count), \(total.bytesString) in all, at \(ScanSettings.ageWords(override ?? scan.projectsAgeDays)). Whole run \(String(format: "%.2f", Date().timeIntervalSince(started))) s (sizes included).")
    }

    /// What a collection would do to each thing on the kerb right now, without doing it: the kerb
    /// is read without being validated or saved, nothing is moved, and nothing is logged as a failure.
    static func collectPreview() {
        let kerb = KerbStore(directory: SupportFiles.defaultDirectory, readOnly: true)
        let keep = keep
        let policy = PathPolicy(home: AppPaths.home, keep: keep)
        let apps = AppBundlePolicy.live(keep: keep)
        let bins = CleanupCategory.kerbBins(home: AppPaths.home, scan: PreferencesStore(defaults: AppPaths.defaults).scan)
        let collector = Collector(policy: policy, apps: apps, movedOut: MovedOutGuard(world: .live()))
        print("Full Disk Access: \(policy.moveFacts.hasFullDiskAccess ? "on" : "off") · \(kerb.count) thing\(kerb.count == 1 ? "" : "s") on the kerb")
        for item in kerb.items {
            let verdict: String
            if !somethingExists(atPath: item.path) {
                verdict = "WOULD DROP OFF: it isn't there any more [gone]"
            } else if let hold = policy.hold(item.url) {
                verdict = "REFUSED [\(hold == .system ? "system" : "needsFullDiskAccess")]: \(hold.explanation) (validation takes it off the kerb)"
            } else if let tag = item.uninstall {
                switch tag.role {
                case .app:
                    switch tag.approved.map(apps.revalidate) {
                    case .some(.success(let info)):
                        verdict = collector.running.processes(inside: info.path).isEmpty ? "WOULD MOVE (the app)" : "REFUSED [running]: it's open"
                    case .some(.failure(let refusal)): verdict = "REFUSED: \(refusal.reason)"
                    case .none: verdict = "REFUSED: no approval recorded"
                    }
                case .leftover:
                    switch LeftoverPolicy.mayBin(item.url, owners: tag.owners, policy: policy) {
                    case .denied(let why): verdict = "REFUSED [refused]: \(why)"
                    case .allowed:
                        if tag.isLeftoversOnly, let app = tag.appPath, !collector.running.processes(inside: app).isEmpty {
                            verdict = "REFUSED [running]: \(tag.app) is open"
                        } else {
                            verdict = "WOULD MOVE (\(tag.title))"
                        }
                    }
                }
            } else if let bin = bins.first(where: { $0.id == item.binID }) {
                let target = Collector.Target(item: ScanItem(url: item.url, bytes: item.bytes, modified: nil, sourceID: item.sourceID), bin: bin)
                switch collector.check(target) {
                case .denied(let why): verdict = "REFUSED [refused]: \(why)"
                case .allowed: verdict = collector.movedOutProblem(target).map { "WOULD STAY [\($0.code.rawValue)]: \($0.message)" } ?? "WOULD MOVE"
                }
            } else {
                verdict = "WOULD DROP OFF: it doesn't belong to any bin now [noBin]"
            }
            print("\n\(display(item.path))  \(item.bytes.sizeLabel)  (\(item.binID))")
            print("  \(verdict)")
            if let last = item.lastProblem { print("  last time: \(last.message) · \(last.technical)") }
        }
    }

    /// A real scan, read-only, counting what each bin finds that this user can't actually move.
    static func scanProbe() {
        let started = Date()
        let policy = PathPolicy(home: AppPaths.home, keep: keep)
        let bins = CleanupCategory.street(home: AppPaths.home, scan: PreferencesStore(defaults: AppPaths.defaults).scan)
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var results: [ScanResult] = []
        Task.detached {
            for await event in DiskScanner(bins: bins, policy: policy, installed: .live()).scan() {
                if case .finished(let r) = event { results.append(r) }
            }
            done.signal()
        }
        while done.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        print("Full Disk Access: \(policy.moveFacts.hasFullDiskAccess ? "on" : "off")")
        var totalHeld = 0, totalItems = 0
        for r in results.sorted(by: { $0.category.name < $1.category.name }) {
            totalHeld += r.held.count; totalItems += r.items.count
            print("\(r.category.name): \(r.items.count) offered (\(r.totalBytes.bytesString)), \(r.held.count) can't be moved (\(r.heldBytes.bytesString))")
            for h in r.held.prefix(5) { print("    \(h.hold?.rawValue ?? "?")  \(display(h.url.path))  \(h.bytes.bytesString)") }
        }
        print("In all: \(totalItems) offered, \(totalHeld) found but not movable by this user. \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    }

    static func leftovers(verbose: Bool) {
        let started = Date()
        let policy = PathPolicy(home: AppPaths.home, keep: keep)
        let world = InstalledWorld.live()
        let installed = world.index()
        print("Index: \(installed.summary) · \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        let searching = Date()
        let search = MovedOutFinder(policy: policy, world: world).search(installed: installed)
        print("Full Disk Access: \(policy.moveFacts.hasFullDiskAccess ? "on" : "off") · searched in \(String(format: "%.2f", Date().timeIntervalSince(searching))) s")
        if let problem = search.problem { print("Lists nothing: \(problem.reason)"); return }
        var total: Int64 = 0
        for app in search.apps {
            print("\n\(app.name)  (\(app.id))")
            for item in app.items {
                let bytes = item.hold == .needsFullDiskAccess ? 0 : ItemSize.onDisk(URL(fileURLWithPath: item.path), policy: policy) ?? 0
                if item.hold == nil { total += bytes }
                let what = item.hold.map { "HELD (\($0.rawValue))" } ?? (item.rebuildable ? "rebuildable" : "its data")
                print("  \(display(item.path))  \(bytes.sizeLabel)  \(what)  changed \(item.lastChanged.map { ProjectActivity.ago($0) } ?? "unknown")")
            }
        }
        print("\n\(search.apps.count) apps, \(search.apps.flatMap(\.items).count) things, \(total.bytesString). Left alone: \(search.claimed) ids claimed, \(search.recent) with signs of life, \(search.kept) kept.")
        if verbose { for (id, why) in search.leftAlone.sorted(by: { $0.key < $1.key }) { print("  \(id): \(why)") } }
    }

    static func appNames(list: Bool) {
        let namer = AppNamer.live(.live())
        for bin in CleanupCategory.catalog(home: AppPaths.home) where AppNameBook.binIDs.contains(bin.id) {
            let policy = PathPolicy(home: AppPaths.home, keep: keep)
            let children = bin.sources.flatMap { source in
                ((try? FileManager.default.contentsOfDirectory(atPath: source.root.path)) ?? [])
                    .filter { !$0.hasPrefix(".") && policy.mayBin(source.root.appendingPathComponent($0)).isAllowed }
            }.sorted()
            let started = Date()
            let found = namer.names(for: children)
            let took = Date().timeIntervalSince(started)
            let described = children.filter { found[$0.lowercased()] == nil && AppNamer.plainly($0, inBin: bin.id) != nil }
            print("\(bin.name): \(children.count) rows, \(found.count) named, \(described.count) described, \(children.count - found.count - described.count) as they are · \(String(format: "%.0f", took * 1000)) ms")
            guard list else { continue }
            for child in children {
                if let app = found[child.lowercased()] { print("  \(child)  →  \(app.title)  [\(app.appPath)]") }
                else { print("  \(child)\(AppNamer.plainly(child, inBin: bin.id).map { "  (\($0))" } ?? "")") }
            }
        }
    }

    static func models() {
        let policy = PathPolicy(home: AppPaths.home, keep: keep)
        let bins = CleanupCategory.street(home: AppPaths.home, scan: PreferencesStore(defaults: AppPaths.defaults).scan).filter { $0.id == "bigfiles" }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var results: [ScanResult] = []
        Task.detached {
            for bin in bins { results.append(await DiskScanner(bins: bins, policy: policy).scan(bin)) }
            done.signal()
        }
        while done.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        for item in results.flatMap(\.items) where item.sourceID.contains("models") || item.modelName != nil {
            print("\(item.name)  \(item.bytes.bytesString)  \(display(item.url.path))")
        }
        print("\(results.flatMap(\.items).filter { $0.modelName != nil }.count) models")
    }

    static func aiTools() {
        let home = AppPaths.home
        let policy = PathPolicy(home: home, keep: keep)
        let bins = CleanupCategory.catalog(home: home).filter { $0.id == AITools.binID }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var results: [ScanResult] = []
        Task.detached {
            for bin in bins { results.append(await DiskScanner(bins: bins, policy: policy).scan(bin)) }
            done.signal()
        }
        while done.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        for result in results {
            for section in result.sections {
                print("\(section.source.name)  \(section.totalBytes.bytesString)")
                for item in section.items { print("  \(item.name)  \(item.bytes.bytesString)  \(display(item.url.path))") }
            }
            for item in result.held { print("held (\(item.hold.map { "\($0)" } ?? "?")): \(display(item.url.path))") }
            print("\(result.items.count) things, \(result.totalBytes.bytesString)")
        }
        // The builds that stay, and why: the part worth reading before trusting the list above.
        for source in bins.flatMap(\.sources) {
            guard case .aiTools(.claudeBuilds) = source.strategy, let root = PathPolicy.realPath(source.root.path) else { continue }
            for path in AITools.found(in: source.root, kind: .claudeBuilds) {
                if let problem = AITools.problem(path, root: root, kind: .claudeBuilds, running: ProcessTableProbe()) {
                    print("left: \(display(path))  (\(problem.message))")
                }
            }
        }
    }

    static func uninstall(_ raw: String) {
        let started = Date()
        let apps = AppBundlePolicy(roots: AppBundlePolicy.liveRoots, keep: keep)
        print("\n== \(raw)")
        switch apps.inspect(URL(fileURLWithPath: raw)) {
        case .failure(let refusal):
            print("Refused: \(refusal.reason)")
            print("He'd say: \(refusal.line)")
        case .success(let (info, movable)):
            if !movable { print("Needs an administrator to move: LEFTOVERS-ONLY tidy (the app stays; never on the kerb)") }
            print("\(info.name) \(info.version ?? "") · \(info.bundleID) · team \(info.teamID ?? "none") · groups \(info.signing.appGroups)")
            print("Inner bundle ids: \(info.innerBundleIDs)")
            let planner = UninstallPlanner(policy: PathPolicy(home: AppPaths.home, keep: keep),
                                           appFolders: UninstallPlanner.appFolders(roots: AppBundlePolicy.liveRoots),
                                           world: AppPaths.isIsolated ? nil : .live())
            let plan = planner.plan(for: info)
            let ticks = plan.defaultTicks(appStays: !movable)
            print("App: \(plan.appBytes.bytesString) · last opened \(plan.lastOpened.map { ProjectActivity.ago($0) } ?? "unknown")")
            for kind in LeftoverKind.allCases {
                let items = plan.items.filter { $0.kind == kind }
                guard !items.isEmpty else { continue }
                print("  \(kind.title):")
                for item in items {
                    print("    [\(ticks.contains(item.path) ? "x" : " ")] \(display(item.path))  \(item.bytes.sizeLabel)  — \(item.confidence.rawValue): \(item.evidence)\(item.kind.isData ? "  (its data)" : "")")
                }
            }
            if plan.items.isEmpty { print("  Nothing besides the app.") }
            for left in plan.leftAlone { print("  left alone: \(display(left.path)) — \(left.why)") }
            print("Owners recorded for containers: \(plan.owners)")
        }
        print("(\(String(format: "%.2f", Date().timeIntervalSince(started))) s)")
    }
}
