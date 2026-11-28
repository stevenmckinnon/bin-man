import BinManCore
import Foundation

/// Read-only looks at the real Mac for 0.13's features. They print and change nothing: no record
/// is written, no file moved, the keep list is read without ever being set aside.
/// - `--projects-probe`: the project folders found, then every old project with its candidate
///   folders, sizes and "last worked on", with timings.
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
                    let bytes = ItemSize.onDisk(URL(fileURLWithPath: candidate.path)) ?? 0
                    total += bytes
                    print("    \(candidate.relative)  \(bytes.bytesString)  [\(candidate.evidence)]  \(candidate.rule.reason)")
                }
            }
        }
        print("\nOld projects: \(all.projects.count), \(total.bytesString) in all, at \(ScanSettings.ageWords(override ?? scan.projectsAgeDays)). Whole run \(String(format: "%.2f", Date().timeIntervalSince(started))) s (sizes included).")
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
                                           appFolders: UninstallPlanner.appFolders(roots: AppBundlePolicy.liveRoots))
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
