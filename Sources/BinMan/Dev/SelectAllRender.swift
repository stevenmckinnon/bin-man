import AppKit
import BinManCore
import SwiftUI

/// "Select all" offscreen, from made-up contents (nothing on disk is read or touched but the PNGs):
/// - `--render-select out.png`: none, some, all, capped and focused in a one-source bin; sections;
///   projects; Moved out; the review; a proposal card. Also `out-dark.png`, `out-contrast.png`, and
///   `out-contrast-dark.png`.
/// - `--bench-select`: what it costs in a bin of 50,000.
@MainActor
enum SelectAllRender {
    static func handle(_ args: [String]) -> Bool {
        if let i = args.firstIndex(of: "--render-select"), i + 1 < args.count {
            write(to: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if let i = args.firstIndex(of: "--render-names"), i + 1 < args.count {
            names(to: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if args.contains("--bench-select") { bench(); return true }
        return false
    }

    private static func bin(_ id: String) -> CleanupCategory { CleanupCategory.catalog(home: AppPaths.home).first { $0.id == id }! }

    private static func caches(_ count: Int) -> ScanResult {
        let bin = bin("caches"), root = bin.sources[0].root
        return ScanResult(category: CleanupCategory(id: bin.id, name: bin.name, shortName: bin.shortName, detail: bin.detail, quip: bin.quip,
                                                    symbol: bin.symbol, safety: bin.safety, sources: [bin.sources[0]]),
                          items: (0..<count).map {
                              ScanItem(url: root.appendingPathComponent("com.example.app-\($0)"), bytes: Int64(160_000_000 / ($0 + 1)) + 4_096,
                                       modified: Date().addingTimeInterval(-86_400 * Double($0 + 1)), sourceID: bin.sources[0].id)
                          })
    }

    private static func out(_ items: some Sequence<ScanItem>, _ bin: CleanupCategory) -> [KerbItem] {
        items.map { KerbItem(path: $0.url.path, bytes: $0.bytes, binID: bin.id, sourceID: $0.sourceID, added: Date(), origin: .scan) }
    }

    private static func detail(_ result: ScanResult, out kerb: [KerbItem], width: Double, height: Double = 360,
                               picked: ClosedRange<Int>? = nil) -> some View {
        let app = AppModel(persist: false)
        app.model.skipLaunch()
        app.model.results = [result]
        app.model.selectedCategoryID = result.id
        app.model.kerb.loadSample(kerb: KerbStore(items: kerb), hauls: [], restorable: [])
        if let picked {
            let rows = result.listedRows(limit: DetailView.rowLimit)
            for _ in 0...picked.lowerBound { app.model.listKeys.move(by: 1, extending: false, in: rows) }
            for _ in picked.dropFirst() { app.model.listKeys.move(by: 1, extending: true, in: rows) }
            app.model.listKeys.showFocusedForRender()
        }
        return DetailView(confirmEmptyTrash: .constant(false))
            .environment(app.model).environment(app).environment(app.chat)
            .frame(width: width, height: height)
            .border(Color(nsColor: .separatorColor))
    }

    /// `--render-names out.png`: rows that say their app's name, with made-up apps (in the temporary folder).
    static func names(to url: URL) {
        let fm = FileManager.default
        let apps = fm.temporaryDirectory.appendingPathComponent("binman-render-apps-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: apps) }
        func made(_ name: String, _ color: NSColor) -> AppName {
            let app = apps.appendingPathComponent(name + ".app")
            try? fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            NSWorkspace.shared.setIcon(NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
                color.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 10, dy: 10), xRadius: 28, yRadius: 28).fill()
                return true
            }, forFile: app.path)
            return AppName(title: name, appPath: app.path)
        }
        let paintbox = made("Paintbox", .systemPink), radio = made("Wireless & Radio: Ünïcode Edition", .systemTeal)
        let found = ["com.example.paintbox": paintbox, "com.example.paintbox.shipit": AppName(title: "Paintbox (updater)", appPath: paintbox.appPath),
                     "com.example.paintbox.agent": paintbox, "org.example.a-very-long-maker-name.wireless-and-radio": radio]
        func result(_ id: String, _ folders: [String]) -> ScanResult {
            let category = bin(id), source = category.sources[0]
            return ScanResult(category: CleanupCategory(id: category.id, name: category.name, shortName: category.shortName, detail: category.detail,
                                                        quip: category.quip, symbol: category.symbol, safety: category.safety, sources: [source]),
                              items: folders.enumerated().map {
                                  ScanItem(url: source.root.appendingPathComponent($1), bytes: Int64(900_000_000 / ($0 + 1)),
                                           modified: Date().addingTimeInterval(-7_200 * Double($0 + 1)), sourceID: source.id)
                              })
        }
        let caches = result("caches", ["com.example.Paintbox", "com.example.Paintbox.ShipIt", "com.example.Paintbox.agent",
                                       "org.example.a-very-long-maker-name.wireless-and-radio", "net.example.Uninstalled", "GeoServices", "node-gyp"])
        let logs = result("logs", ["DiagnosticReports", "com.example.Paintbox", "old-crash.log"])
        func app() -> AppModel {
            let app = AppModel(persist: false)
            app.model.skipLaunch()
            app.model.names.set(found, for: caches.category)
            app.model.names.set(found, for: logs.category)
            return app
        }
        func list(_ result: ScanResult, width: Double, height: Double) -> some View {
            let app = app()
            app.model.results = [result]
            app.model.selectedCategoryID = result.id
            app.model.kerb.loadSample(kerb: KerbStore(items: out(result.items.prefix(1), result.category)), hauls: [], restorable: [])
            // A look a week ago with the first thing a good deal smaller: the header's "Up … in 7 days".
            let now = ScanSnapshot(results: [result], disk: nil)
            let was = ScanSnapshot(takenAt: now.takenAt.addingTimeInterval(-7 * 86_400), freeBytes: nil, bins: now.bins.map { bin in
                ScanSnapshot.Bin(id: bin.id, totalBytes: bin.totalBytes - 600_000_000, itemCount: bin.itemCount,
                                 items: bin.items.enumerated().map { ScanSnapshot.Item(path: $1.path, bytes: $0 == 0 ? max(0, $1.bytes - 600_000_000) : $1.bytes) })
            })
            app.model.loadSample(changes: ScanChanges(from: was, to: now, askedDays: 7, comparedDays: 7))
            return DetailView(confirmEmptyTrash: .constant(false)).environment(app.model).environment(app).environment(app.chat)
                .frame(width: width, height: height)
        }
        let review = app()
        review.model.kerb.loadSample(kerb: KerbStore(items: out(caches.items, caches.category)), hauls: [], restorable: [])
        let cards = app()
        let proposal = Proposal(id: "names", title: "Big caches", summary: "Two apps' caches and one from something long gone.", confidence: .high, items: [0, 1, 4].map {
            .init(path: caches.items[$0].path, reason: "It makes this again when it needs it.", bytes: caches.items[$0].bytes, status: .accepted)
        })
        let card = ProposalCard(block: ChatStore.ProposalBlock(proposal: proposal, ticked: [caches.items[0].path]))
        for (suffix, look, scheme) in [("", NSAppearance.Name.aqua, ColorScheme.light), ("-dark", .darkAqua, .dark)] {
            let sheet = HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) { list(caches, width: 560, height: 480); list(logs, width: 560, height: 320) }
                VStack(spacing: 16) {
                    KerbReview().environment(review.model)
                    card.environment(cards.chat).environment(cards.model).frame(width: 400)
                }
                list(caches, width: 900, height: 480)
            }
            .padding(16)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            Snapshot.write(sheet, to: URL(fileURLWithPath: url.deletingPathExtension().path + suffix + ".png"), appearance: look)
        }
    }

    static func write(to url: URL) {
        let few = caches(22), many = caches(50_000)
        let xcode = bin("xcode")
        let sectioned = ScanResult(category: xcode, items: xcode.sources.prefix(3).enumerated().flatMap { n, source in
            (0..<(3 - n)).map { ScanItem(url: source.root.appendingPathComponent("Thing-\(n)-\($0)"), bytes: Int64(900_000_000 / ($0 + n + 1)), modified: Date(), sourceID: source.id) }
        })
        let projects = UninstallRender.sampleProjects(), moved = UninstallRender.sampleMovedOut()
        let crumbs = moved.putAllItems
        let data = moved.items.filter { $0.leftover?.rebuildable != true }
        let elsewhere = KerbItem(path: few.items[0].url.path, bytes: 1, binID: KerbStore.uninstallBinID, sourceID: KerbStore.uninstallLeftoverSource,
                                 added: Date(), origin: .scan)
        func card(_ ticked: Int) -> some View {
            let app = AppModel(persist: false)
            app.model.skipLaunch()
            var block = ChatStore.ProposalBlock(proposal: ChatSamples.proposal, ticked: [])
            block.ticked = Set(ChatSamples.proposal.accepted.prefix(ticked).map(\.path))
            return ProposalCard(block: block).environment(app.chat).environment(app.model).frame(width: 400)
        }
        let review = AppModel(persist: false)
        review.model.kerb.loadSample(kerb: KerbRender.sampleKerb().0, hauls: [], restorable: [])

        for (suffix, look, scheme) in [("", NSAppearance.Name.aqua, ColorScheme.light), ("-dark", .darkAqua, .dark),
                                       ("-contrast", .accessibilityHighContrastAqua, .light),
                                       ("-contrast-dark", .accessibilityHighContrastDarkAqua, .dark)] {
            let sheet = HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) {
                    detail(few, out: [], width: 560)
                    detail(few, out: out(few.items.prefix(5), few.category), width: 560)
                    detail(few, out: out(few.items, few.category), width: 560)
                    detail(few, out: [elsewhere] + out(few.items.dropFirst(), few.category), width: 560)
                }
                VStack(spacing: 16) {
                    detail(sectioned, out: out(sectioned.sections[0].items.prefix(1), xcode) + out(sectioned.sections[1].items, xcode), width: 560, height: 460)
                    detail(many, out: out(many.items.prefix(49_999), many.category), width: 560, height: 300)
                    detail(projects, out: out(projects.projectGroups[0].items, projects.category) + out(projects.projectGroups[1].items.prefix(1), projects.category),
                           width: 560, height: 520)
                }
                VStack(spacing: 16) {
                    detail(moved, out: out(crumbs, moved.category) + out(data.prefix(1), moved.category), width: 560, height: 640)
                    detail(moved, out: out(data, moved.category), width: 900, height: 300)
                    detail(moved, out: out(crumbs.prefix(1), moved.category), width: 560, height: 330)
                    detail(few, out: out(few.items.prefix(2), few.category), width: 900, picked: 1...2)
                }
                VStack(spacing: 16) {
                    card(4); card(2); card(0)
                    KerbReview().environment(review.model)
                }
            }
            .padding(16)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            Snapshot.write(sheet, to: URL(fileURLWithPath: url.deletingPathExtension().path + suffix + ".png"), appearance: look)
        }
    }

    // MARK: Cost

    private static func bench() {
        func time(_ what: String, _ runs: Int = 5, _ body: () -> Void) {
            var best = Double.infinity
            for _ in 0..<runs {
                let t = CACurrentMediaTime()
                body()
                best = min(best, CACurrentMediaTime() - t)
            }
            print(String(format: "%@: %.1f ms", what, best * 1000))
        }
        let many = caches(50_000)
        let empty = KerbStore(items: []), full = KerbStore(items: out(many.items, many.category))
        time("tally, none of 50,000 out") { _ = TickTally(many.items, binID: many.id, kerb: empty) }
        time("tally, all 50,000 out") { _ = TickTally(many.items, binID: many.id, kerb: full) }
        time("unlisted") { _ = many.unlisted(limit: DetailView.rowLimit) }
        time("arrow keys' rows") { _ = many.listedRows(limit: DetailView.rowLimit) }
        time("what Deselect all takes in") { _ = full.outOf(many.items, binID: many.id) }
        // In memory: no kerb.json is written. Things that aren't there are refused, so for the real cost give it a
        // stand-in home (`--data-dir`, `--home`) with com.example.app-0 to -49999 in its Library/Caches.
        for (name, start) in [("select all 50,000 (kerb rules included)", true), ("deselect all 50,000", false)] {
            time(name, 2) {
                let app = AppModel(persist: false)
                app.model.skipLaunch()
                app.model.results = [many]
                if !start { app.model.kerb.loadSample(kerb: full, hauls: [], restorable: []) }
                let t = CACurrentMediaTime()
                app.model.setAll(start, items: many.items, in: many.category)
                var last = CACurrentMediaTime(), worst = last - t
                while app.model.isPuttingOut {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.001))
                    worst = max(worst, CACurrentMediaTime() - last)
                    last = CACurrentMediaTime()
                }
                print(String(format: "  longest the main thread was held: %.1f ms", worst * 1000))
                print(String(format: "  %@: %.1f ms, %d out", name, (CACurrentMediaTime() - t) * 1000, app.model.kerb.kerb.count))
                if start, app.model.kerb.kerb.isEmpty { print("  refused: \(app.model.speech)") }
            }
        }
        // A real list in an off-screen window: the redraw one tick causes, and (to compare) in a bin of 22.
        for result in [many, caches(22)] {
            let app = AppModel(persist: false)
            app.model.skipLaunch()
            app.model.results = [result]
            app.model.selectedCategoryID = result.id
            app.model.kerb.loadSample(kerb: KerbStore(items: out(result.items, result.category)), hauls: [], restorable: [])
            let host = NSHostingView(rootView: DetailView(confirmEmptyTrash: .constant(false))
                .environment(app.model).environment(app).environment(app.chat).frame(width: 700, height: 600))
            let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.orderBack(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            for n in 0..<4 {
                let t = CACurrentMediaTime()
                app.model.kerb.takeIn([result.items[n].path])
                let took = CACurrentMediaTime()
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                print(String(format: "untick one of %d out: kerb %.1f ms, redraw %.1f ms", result.items.count, (took - t) * 1000, (CACurrentMediaTime() - took) * 1000))
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            window.orderOut(nil)
        }
    }
}
