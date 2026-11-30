import BinManCore
import SwiftUI

/// Offscreen renders for 0.13's screens, from made-up contents (nothing on disk is read or touched
/// except the PNGs written):
/// - `--render-uninstall out.png`: the uninstall card in each state, light and dark.
/// - `--render-projects out.png`: the "Old projects" bin's grouped list and its empty state, at
///   the narrowest detail column and a wide one.
/// - `--render-moved-out out.png`: the "Moved out" bin's list, its two empty states, and Big files
///   with models in it, light and dark.
@MainActor
enum UninstallRender {
    static func handle(_ args: [String]) -> Bool {
        func path(_ flag: String) -> URL? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return URL(fileURLWithPath: args[i + 1])
        }
        if let url = path("--render-uninstall") { card(to: url); return true }
        if let url = path("--render-projects") { projects(to: url); return true }
        if let url = path("--render-moved-out") { movedOut(to: url); return true }
        return false
    }

    static func samplePlan(items: Bool = true, name: String = "Figma") -> UninstallPlan {
        let home = AppPaths.home.path
        let app = AppBundleInfo(path: "/Applications/\(name).app", bundleID: "com.figma.Desktop", name: name, version: "125.4.9",
                                executable: "Figma", signing: AppSigning(teamID: "T8RA8NE3B7"), device: 1, inode: 1,
                                innerBundleIDs: [], names: ["Figma"])
        func l(_ p: String, _ k: LeftoverKind, _ c: Leftover.Confidence, _ e: String, _ b: Int64) -> Leftover {
            Leftover(path: home + "/Library/" + p, kind: k, confidence: c, evidence: e, bytes: b)
        }
        let list: [Leftover] = items ? [
            l("Application Support/Figma", .applicationSupport, .possible, "it has the app's name", 1_200_000_000),
            l("Application Support/com.figma.Desktop", .applicationSupport, .confident, "named after its bundle id (com.figma.Desktop)", 84_000_000),
            l("Containers/com.figma.Desktop", .containers, .confident, "named after its bundle id (com.figma.Desktop)", 5_500_000_000),
            l("Caches/com.figma.Desktop", .caches, .confident, "named after its bundle id (com.figma.Desktop)", 210_000_000),
            l("Caches/com.figma.Desktop.ShipIt", .caches, .confident, "named after its bundle id (com.figma.Desktop)", 96_000_000),
            l("Preferences/com.figma.Desktop.plist", .preferences, .confident, "named after its bundle id (com.figma.Desktop)", 8_192),
            l("Saved Application State/com.figma.Desktop.savedState", .savedState, .confident, "named after its bundle id (com.figma.Desktop)", 40_960),
            l("HTTPStorages/com.figma.Desktop", .webData, .confident, "named after its bundle id (com.figma.Desktop)", 1_100_000),
            l("Logs/DiagnosticReports/Figma-2026-10-02-101010.ips", .crashReports, .confident, "a crash report filed under Figma, the app's program", 52_000),
        ] : []
        let left: [LeftAlone] = items ? [
            LeftAlone(path: home + "/Library/Group Containers/T8RA8NE3B7.com.figma.shared", kind: .groupContainers,
                      why: "Shared with FigJam.", shared: true),
        ] : []
        return UninstallPlan(app: app, appBytes: 480_000_000, lastOpened: Date().addingTimeInterval(-86_400 * 40),
                             items: list, leftAlone: left)
    }

    static func card(to url: URL) {
        let model = BinManModel(persist: false)
        func ready() -> UninstallSession {
            let s = UninstallSession(url: URL(fileURLWithPath: "/Applications/Figma.app"))
            s.show(samplePlan())
            return s
        }
        let found = ready()
        let kept = ready(); kept.setRemovesData(true)
        let stays = UninstallSession(url: URL(fileURLWithPath: "/Applications/Keka.app")); stays.show(samplePlan(name: "Keka"), appStays: true)
        let running = ready(); running.setRunning([501]); running.setQuitting(.asking)
        let open = ready(); open.setRunning([501])
        let only = UninstallSession(url: URL(fileURLWithPath: "/Applications/Calculator Pro.app")); only.show(samplePlan(items: false))
        let looking = UninstallSession(url: URL(fileURLWithPath: "/Applications/Figma.app")); looking.line = "Right, let's see what's yours…"
        func refused(_ name: String, _ r: UninstallRefusal) -> UninstallSession {
            let s = UninstallSession(url: URL(fileURLWithPath: "/Applications/\(name).app")); s.refuse(r); return s
        }
        let refusals: [UninstallSession] = [
            refused("Safari", .apple), refused("Bin Man", .binMan), refused("Kept", .kept("Kept")),
            refused("Folder", .notABundle), refused("Installer", .otherVolume), refused("Disk Image", .readOnly),
            refused("Link", .link("/Users/me/Apps/Real.app")), refused("Simulator", .nested("Xcode")),
            refused("Elsewhere", .notInApplications), refused("Gone", .gone),
        ]
        func card(_ s: UninstallSession) -> some View { UninstallCard(session: s).environment(model).fixedSize() }
        for (suffix, scheme) in [("", ColorScheme.light), ("-dark", ColorScheme.dark)] {
            let sheet = HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 16) { card(found); card(kept); card(stays) }
                VStack(alignment: .leading, spacing: 16) { card(open); card(running); card(only); card(looking) }
                VStack(alignment: .leading, spacing: 16) { ForEach(refusals.prefix(5)) { card($0) } }
                VStack(alignment: .leading, spacing: 16) { ForEach(refusals.dropFirst(5)) { card($0) } }
            }
            .padding(16)
            .background(Color(nsColor: .underPageBackgroundColor))
            .environment(\.colorScheme, scheme)
            let target = suffix.isEmpty ? url : URL(fileURLWithPath: url.deletingPathExtension().path + suffix + ".png")
            Snapshot.write(sheet.preferredColorScheme(scheme), to: target, appearance: scheme == .dark ? .darkAqua : .aqua)
        }
    }

    static func sampleMovedOut() -> ScanResult {
        let home = AppPaths.home
        let bin = CleanupCategory.catalog(home: home).first { $0.id == CleanupCategory.movedOutID }!
        func item(_ app: String, _ name: String, _ place: AppLeftovers.Place, _ file: String, _ bytes: Int64, _ months: Double, hold: HoldReason? = nil) -> ScanItem {
            let source = bin.sources.first { $0.name == place.rawValue }!
            let kinds: [AppLeftovers.Place: LeftoverKind] = [.caches: .caches, .savedState: .savedState, .applicationSupport: .applicationSupport,
                                                             .preferences: .preferences, .containers: .containers, .logs: .logs, .webKit: .webData]
            return ScanItem(url: source.root.appendingPathComponent(file), bytes: bytes, modified: Date().addingTimeInterval(-months * 30 * 86_400),
                            sourceID: source.id,
                            leftover: .init(app: app, appName: name, kind: kinds[place]!, rebuildable: MovedOutRules.isRebuildable(place, name: file)), hold: hold)
        }
        let a = "com.example.SketchPad", b = "org.example.a-very-long-maker.VideoStitcher", c = "net.example.Radio"
        let items = [
            item(a, "SketchPad", .caches, a, 640_000_000, 14), item(a, "SketchPad", .logs, a, 12_000_000, 14),
            item(a, "SketchPad", .savedState, a + ".savedState", 40_960, 15),
            item(a, "SketchPad", .applicationSupport, a, 1_200_000_000, 14), item(a, "SketchPad", .preferences, a + ".plist", 8_192, 14),
            item(b, "VideoStitcher", .caches, b, 88_000_000, 30), item(b, "VideoStitcher", .webKit, b, 3_000_000, 30),
        ].sorted { $0.bytes > $1.bytes }
        let held = [item(a, "SketchPad", .containers, a, 0, 14, hold: .needsFullDiskAccess), item(c, "Radio", .containers, c, 0, 7, hold: .needsFullDiskAccess)]
        return ScanResult(category: bin, items: items, held: held)
    }

    static func movedOut(to url: URL) {
        let home = AppPaths.home
        let full = sampleMovedOut(), bin = full.category
        let big = CleanupCategory.catalog(home: home).first { $0.id == "bigfiles" }!
        let hub = big.sources.first { $0.id == "bigfiles.huggingface" }!.root, lm = big.sources.first { $0.id == "bigfiles.lmstudio" }!.root
        let models = [
            ScanItem(url: hub.appendingPathComponent("models--acme--big-words-70b"), bytes: 141_000_000_000, modified: Date().addingTimeInterval(-86_400 * 12), sourceID: "bigfiles.huggingface"),
            ScanItem(url: lm.appendingPathComponent("acme/small-words-8b-GGUF"), bytes: 4_900_000_000, modified: Date().addingTimeInterval(-86_400 * 90), sourceID: "bigfiles.lmstudio"),
            ScanItem(url: home.appendingPathComponent(".ollama/models"), bytes: 22_000_000_000, modified: Date().addingTimeInterval(-86_400 * 40), sourceID: "bigfiles.ollama"),
            ScanItem(url: home.appendingPathComponent("Movies/Screen Recording.mov"), bytes: 2_000_000_000, modified: Date().addingTimeInterval(-86_400 * 500), sourceID: "bigfiles.movies"),
        ]
        func detail(_ result: ScanResult, width: Double, height: Double = 560) -> some View {
            let app = AppModel(persist: false)
            app.model.skipLaunch()
            app.model.results = [result]
            app.model.selectedCategoryID = result.id
            return DetailView(confirmEmptyTrash: .constant(false))
                .environment(app.model).environment(app).environment(app.chat)
                .frame(width: width, height: height)
        }
        let empty = ScanResult(category: bin, items: [], note: Voice.MovedOut.nothing)
        let blind = ScanResult(category: bin, items: [], note: Voice.MovedOut.cantTell(.tooFewApps(2)))
        for (suffix, scheme) in [("", ColorScheme.light), ("-dark", ColorScheme.dark)] {
            let sheet = VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) { detail(full, width: 560, height: 700); detail(full, width: 900, height: 700) }
                HStack(alignment: .top, spacing: 16) { detail(empty, width: 560, height: 380); detail(blind, width: 560, height: 380) }
                detail(ScanResult(category: big, items: models), width: 900, height: 460)
            }
            .padding(16)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            let target = suffix.isEmpty ? url : URL(fileURLWithPath: url.deletingPathExtension().path + suffix + ".png")
            Snapshot.write(sheet.preferredColorScheme(scheme), to: target, appearance: scheme == .dark ? .darkAqua : .aqua)
        }
    }

    static func sampleProjects() -> ScanResult {
        let home = AppPaths.home
        let scan = ScanSettings()
        var bin = CleanupCategory.catalog(home: home, scan: scan).first { $0.id == CleanupCategory.projectsID }!
        let root = home.appendingPathComponent("Developer")
        let source = CleanupSource(id: "projects:" + root.path, name: "~/Developer", root: root, strategy: .oldProjects(olderThanDays: 90))
        bin = CleanupCategory(id: bin.id, name: bin.name, shortName: bin.shortName, detail: bin.detail, quip: bin.quip,
                              symbol: bin.symbol, safety: bin.safety, sources: [source])
        func item(_ project: String, _ relative: String, _ bytes: Int64, _ months: Double, _ rule: Int) -> ScanItem {
            let p = root.appendingPathComponent(project).path
            let r = ProjectRules.all[rule]
            return ScanItem(url: URL(fileURLWithPath: p + "/" + relative), bytes: bytes, modified: nil, sourceID: source.id,
                            project: .init(project: p, lastWorked: Date().addingTimeInterval(-months * 30 * 86_400),
                                           relative: relative, reason: r.reason))
        }
        let items = [
            item("shop-frontend", "node_modules", 1_840_000_000, 7, 0),
            item("shop-frontend", ".next", 420_000_000, 7, 6),
            item("shop-frontend", "packages/admin/node_modules", 610_000_000, 7, 0),
            item("RustToy", "target", 2_900_000_000, 14, 2),
            item("OldiOSApp", "Pods", 380_000_000, 26, 3),
            item("OldiOSApp", "DerivedData", 1_100_000_000, 26, 4),
            item("ml-notebook", ".venv", 2_200_000_000, 4, 15),
        ]
        return ScanResult(category: bin, items: items.sorted { $0.bytes > $1.bytes })
    }

    static func projects(to url: URL) {
        let full = sampleProjects(), bin = full.category
        func detail(_ result: ScanResult, width: Double) -> some View {
            let app = AppModel(persist: false)
            app.model.skipLaunch()
            app.model.results = [result]
            app.model.selectedCategoryID = CleanupCategory.projectsID
            return DetailView(confirmEmptyTrash: .constant(false))
                .environment(app.model).environment(app).environment(app.chat)
                .frame(width: width, height: 520)
        }
        let noFolders = ScanResult(category: CleanupCategory(id: bin.id, name: bin.name, shortName: bin.shortName, detail: bin.detail,
                                                             quip: bin.quip, symbol: bin.symbol, safety: bin.safety, sources: []),
                                   items: [], note: Voice.Projects.noFolders)
        let sheet = VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                detail(full, width: 560)
                detail(full, width: 900)
            }
            detail(noFolders, width: 560)
        }
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor))
        Snapshot.write(sheet, to: url)
    }
}
