import BinManCore
import SwiftUI

/// Started by `Launcher` once it's sure this isn't a command-line run (`--mcp`, `--chat-probe`).
struct BinManApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app: AppModel

    init() {
        // The developer's renders, checks and probes: not compiled into a released copy, which
        // refuses their flags anyway (`ReleaseFlags`). `build-app.sh --release` draws the icon with a
        // development build for this reason.
        #if !BINMAN_RELEASED
        // `BinMan --render-icon out.png` writes the app icon, used by scripts/build-app.sh.
        let args = CommandLine.arguments
        AlmanacOverride.apply(args)
        if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
            // `--small` gives the tightly framed version for the 16 and 32 px slots; `--dev` the
            // development build's (hazard stripes and a DEV sign).
            let dev = args.contains("--dev")
            let image = args.contains("--small") ? (dev ? CrabIcon.devSmall : CrabIcon.small) : (dev ? CrabIcon.devDock : CrabIcon.dock)
            if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: args[i + 1]))
            }
            exit(0)
        }
        // `BinMan --render-street out.png` writes the street at four times of day, with sample bins.
        if let i = args.firstIndex(of: "--render-street"), i + 1 < args.count {
            // The real street's shape (eleven bins: caches, logs, xcode, packages, AI tools, projects, moved out, downloads,
            // big files, backups, trash) at the narrowest street (a 940 pt window with the chat
            // open), the narrowest window without it, and a wide one.
            let safeties = CleanupCategory.all.map(\.safety)
            let levels = [4, 2, 3, 1, 2, 3, 2, 3, 0, 2, 1]
            // Bags on the kerb: a lot of caches, a little in logs, some Xcode rubble, old projects, a removed app's crumbs, a backup.
            let kerbBags = [3, 1, 2, 0, 1, 2, 1, 2, 0, 1, 0]
            func scene(width: Double, hour: Int, selected: Int, mood: CrabMood, speech: String, lorry: Double?,
                       bags: [Int] = kerbBags, awaiting: [Int] = [], crate: Int = 1, crateAwaiting: Int = 0,
                       extras: Int = 2, extrasAwaiting: Int = 0) -> some View {
                let layout = StreetLayout(width: width, binCount: safeties.count)
                let stand = layout.stand(forBin: selected)
                let bins = levels.indices.map {
                    StreetScene.Bin(safety: safeties[$0], level: levels[$0], open: $0 == selected,
                                    selected: $0 == selected, bags: bags[$0],
                                    bagsAwaitingLorry: $0 < awaiting.count ? awaiting[$0] : 0,
                                    crabSide: $0 == selected ? stand.side : 0)
                }
                let s = StreetScene(layout: layout, t: 12.3, frozen: false, hour: hour, life: false, bins: bins,
                                    crabX: stand.x, crabMood: mood, crabWalking: false, crabSide: stand.side,
                                    speech: speech, typed: 999, lorryElapsed: lorry, crate: crate, crateAwaitingLorry: crateAwaiting,
                                    extras: extras, extrasAwaitingLorry: extrasAwaiting)
                return VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(width)) pt").font(.system(size: 9, design: .monospaced)).foregroundStyle(.white)
                    Canvas { ctx, _ in s.draw(&ctx) }.frame(width: width, height: StreetView.sceneHeight)
                }
            }
            func live(_ width: Double) -> some View {
                // Five build folders from head office's card, in no bin on the street: they're the extras.
                let model = BinManModel(persist: false)
                model.kerb.loadSample(kerb: KerbStore(items: ["dd", "dd-phase0", "dd-uitest", "dd-sim", "dd-uitest-tv"].map {
                    KerbItem(path: "/Users/me/Development/Marquee/build/\($0)", bytes: 3_902_000_000,
                             binID: CleanupCategory.droppedID, sourceID: CleanupCategory.droppedSourceID, added: Date(),
                             origin: .proposal(title: "Marquee builder's rubble"))
                }), hauls: [], restorable: [])
                model.speech = Voice.proposalOnKerb(count: 5, bytes: model.kerb.kerb.totalBytes)
                return StreetView().environment(model).frame(width: width)
            }
            let sheet = HStack(alignment: .top, spacing: 12) {
                ForEach([560.0, 940.0, 1400.0], id: \.self) { width in
                    VStack(alignment: .leading, spacing: 8) {
                        scene(width: width, hour: 11, selected: 0, mood: .idle, speech: "Morning! Bins out? Let's have a rummage.", lorry: nil)
                        scene(width: width, hour: 14, selected: 5, mood: .idle, speech: "Old projects, 3.1 GB. All of it comes back with one command.", lorry: nil, crate: 2, extras: 5)
                        scene(width: width, hour: 6, selected: 5, mood: .onRadio, speech: "Checking with head office…", lorry: nil)
                        // Collection under way: the crate goes first, then the bins in order.
                        scene(width: width, hour: 18, selected: 5, mood: .happy, speech: "Lovely. 4.2 GB hauled off.",
                              lorry: 0.3, bags: Array(repeating: 0, count: 11), awaiting: kerbBags, crate: 0, crateAwaiting: 1)
                        scene(width: width, hour: 18, selected: 5, mood: .happy, speech: "Lovely. 4.2 GB hauled off.",
                              lorry: 1.6, bags: Array(repeating: 0, count: 11), awaiting: kerbBags, crate: 0, crateAwaiting: 1,
                              extras: 0, extrasAwaiting: 5)
                        scene(width: width, hour: 23, selected: 10, mood: .sleeping, speech: "Zzz… (poke me if you need something)", lorry: nil)
                        // The live view, labels and all (no scan results, so every bin is empty).
                        live(width)
                    }
                }
            }
            .padding(8)
            .background(Color.black)
            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: args[i + 1]))
            }
            exit(0)
        }
        // `BinMan --render-kerb out.png` writes the kerb bar, the review and the hauls list with
        // sample contents (in memory only), for checking the kerb UI without a screen.
        if let i = args.firstIndex(of: "--render-kerb"), i + 1 < args.count {
            KerbRender.write(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `BinMan --render-settings out.png` and `--render-menubar out.png`: the Settings tabs and
        // the menu bar glance, with sample contents in memory.
        // `BinMan --render-chat out.png`: the chat pane from sample transcripts (several sheets).
        if let i = args.firstIndex(of: "--render-chat"), i + 1 < args.count {
            ChatRender.write(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `BinMan --stream-check`: plays a fast scripted turn through the store and an offscreen
        // pane, and reports coalescing and scroll pinning.
        if args.contains("--stream-check") {
            exit(StreamCheck.run())
        }
        if let i = args.firstIndex(of: "--render-settings"), i + 1 < args.count {
            DevRender.settings(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `BinMan --render-memory out.png`: the Memory panel in each pressure state, light and dark,
        // at the narrowest window, plus the glance's line and the toolbar gauge (a pretend Mac).
        if let i = args.firstIndex(of: "--render-memory"), i + 1 < args.count {
            MemoryRender.write(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `BinMan --render-updates out.png`: the menu bar icon with and without the update dot, and
        // What's New with sample notes, light and dark.
        if let i = args.firstIndex(of: "--render-updates"), i + 1 < args.count {
            DevRender.updates(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        if let i = args.firstIndex(of: "--render-menubar"), i + 1 < args.count {
            DevRender.menuBar(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `BinMan --render-moods out.png` writes a sprite sheet of every mood and prop.
        if let i = args.firstIndex(of: "--render-moods"), i + 1 < args.count {
            CharacterRender.moods(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // `BinMan --render-dmg-background out.png` writes the installer window's background (and
        // out@2x.png); `--render-dmg-preview out.png` shows it with stand-in icons and labels.
        if let i = args.firstIndex(of: "--render-dmg-background"), i + 1 < args.count {
            DMGBackground.write(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        if let i = args.firstIndex(of: "--render-dmg-preview"), i + 1 < args.count {
            DMGBackground.preview(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        // The character renders: staging, seasons, the lorry, onboarding, finds, the shelf, About.
        if CharacterRender.handle(args) { exit(0) }
        // 0.13: the uninstall card and the "Old projects" list (see `UninstallRender`).
        if UninstallRender.handle(args) { exit(0) }
        // "Select all" in every list, and what it costs at 50,000 (see `SelectAllRender`).
        if SelectAllRender.handle(args) { exit(0) }
        // `--render-survey out.png`: the weigh-in in every state, three sizes, light, dark and contrast.
        if let i = args.firstIndex(of: "--render-survey"), i + 1 < args.count {
            SurveyRender.write(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        if Probes.handle(args) { exit(0) }
        #endif
        // One Bin Man per data folder: a second copy brings the first forward and leaves.
        SingleInstance.claim()
        // `--ui-smoke`: the pretend home is built before any store looks at it.
        UISmoke.prepare()
        let app = AppModel()
        AppModel.shared = app
        _app = State(initialValue: app)
    }

    var body: some Scene {
        Window("Bin Man", id: "main") {
            ContentView()
                .environment(app)
                .environment(app.model)
                .environment(app.settings)
                .environment(app.chat)
                .environment(app.notifier)
                .environment(app.memory)
                .environment(app.survey)
                .environment(\.wornHat, app.model.hat)
                .frame(minWidth: 940, minHeight: 660)
                .defaultAppStorage(AppPaths.defaults)
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands { BinManCommands() }

        Window("About Bin Man", id: "about") {
            AboutView()
                .environment(app.model)
                .environment(\.wornHat, app.model.hat)
                .defaultAppStorage(AppPaths.defaults)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        Window("What's New", id: "whatsNew") {
            WhatsNewView()
                .environment(\.wornHat, app.model.hat)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Settings {
            SettingsView()
                .environment(app)
                .environment(app.model)
                .environment(app.settings)
                .environment(app.notifier)
                .environment(app.loginItem)
                .defaultAppStorage(AppPaths.defaults)
        }

        MenuBarExtra(isInserted: Binding(get: { app.showsMenuBarIcon },
                                         set: { on in
                                             // SwiftUI calls this on every scene update; writing the same value
                                             // would still notify observers and start the whole loop again.
                                             if app.settings.general.showMenuBarIcon != on { app.settings.general.showMenuBarIcon = on }
                                         })) {
            MenuBarView()
                .environment(app)
                .environment(app.model)
                .environment(app.memory)
                .environment(\.wornHat, app.model.hat)
        } label: {
            MenuBarLabel()
                .environment(app)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Running straight from `swift run` there's no bundle, so make sure we get a Dock icon and menu bar.
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = CrabIcon.forThisApp
        NSApp.activate()
        // Bin day runs whether or not the window is ever shown.
        MainActor.assumeIsolated {
            if AppPaths.isIsolated { Self.keepWindowStateOutOfTheRealPreferences() }
            AppModel.shared?.start()
            // Sparkle, only in the released app (see `UpdatePolicy`); a no-op everywhere else.
            Updater.shared.start()
            UISmoke.startIfRequested()
        }
    }

    /// A test instance (`--data-dir`) of the real app bundle shares the real app's defaults domain,
    /// where AppKit saves window frames. Nothing of a test run may land there, so its windows
    /// neither autosave their frames nor take part in window restoration.
    private static func keepWindowStateOutOfTheRealPreferences() {
        func scrub(_ window: NSWindow) {
            if !window.frameAutosaveName.isEmpty { window.setFrameAutosaveName("") }
            window.isRestorable = false
        }
        NSApp.windows.forEach(scrub)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.didUpdateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { if let window = note.object as? NSWindow { scrub(window) } }
            }
        }
    }

    /// A head-office run in progress is stopped, with its CLI and relay, and the endpoint's socket
    /// removed, before we go.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared?.chat.shutdown() }
    }

    /// Bin Man stays in the menu bar after its window closes while it has a job to do there.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated { !(AppModel.shared?.keepsRunningWithoutWindow ?? false) }
    }

    /// Clicking the Dock icon with no window open brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { AppModel.shared?.showMainWindow() } }
        return true
    }
}

/// Renders the crab into images for the Dock and menu bar.
@MainActor
enum CrabIcon {
    static let dock: NSImage = render(platePadding: 100, crabPadding: 150, kerb: true)

    /// 16–64 px: the tile nearly full-bleed and the crab filling it, so he still reads as a crab
    /// in a Finder list.
    static let small: NSImage = render(platePadding: 24, crabPadding: 52, kerb: false)

    /// The development build's ("Bin Man Dev", `BundleIdentity.isDevelopment`): the same crab with
    /// the road done in hazard stripes and a yellow DEV sign above him (the small one has the
    /// stripes only), so it can't be mistaken for the installed app in the Dock, Launchpad or
    /// Spotlight.
    static let devDock: NSImage = render(platePadding: 100, crabPadding: 150, kerb: true, dev: true)
    static let devSmall: NSImage = render(platePadding: 24, crabPadding: 52, kerb: false, dev: true)

    /// What this copy shows in the Dock: the development build's own when it is one, so it matches
    /// its bundle's icon (build-app.sh draws that with `--render-icon … --dev`).
    static var forThisApp: NSImage {
        BundleIdentity.isDevelopment(Bundle.main.bundleIdentifier) ? devDock : dock
    }

    private static func render(platePadding: Double, crabPadding: Double, kerb: Bool, dev: Bool = false) -> NSImage {
        let corner = 230 * (1024 - platePadding * 2) / 824
        let view = ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.15, blue: 0.24), Color(red: 0.09, green: 0.08, blue: 0.13)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottom) {
                    if kerb {
                        // A strip of kerb and road for him to stand on.
                        VStack(spacing: 0) {
                            Rectangle().fill(Color(red: 0.55, green: 0.57, blue: 0.62)).frame(height: 18)
                            Rectangle().fill(Color(red: 0.25, green: 0.26, blue: 0.31)).frame(height: 120)
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    if dev { DevMarks.hazard(height: kerb ? 120 : 192, cell: kerb ? 30 : 64) }
                }
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .padding(platePadding)
            CrabView(mood: .idle, still: true, roomForProps: false)
                .padding(crabPadding)
                .offset(y: kerb ? 40 : 0)
            // The sign only where there's room above his eyes; at 16 and 32 px the stripes say it.
            if dev && kerb {
                DevMarks.sign(cell: 24)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 124)
            }
        }
        .frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.nsImage ?? NSImage()
    }

    /// The icon at a small size, the way `sips` would make it: resampled from 1024. Small
    /// sizes get their own tighter drawing (see `small`).
    static func scaled(_ size: Double) -> NSImage {
        let source = size <= 64 ? small : dock
        let out = NSImage(size: NSSize(width: size, height: size))
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        out.unlockFocus()
        return out
    }

    static let menuBar: NSImage = menuBarImage(hat: nil)
    /// At Christmas.
    static let menuBarHat: NSImage = menuBar(wearing: LostProperty.santa)

    private static var dressed: [Kit: NSImage] = [:]
    private static var dotted: [Kit?: NSImage] = [:]

    /// Him in the menu bar with that on his head (drawn once each).
    static func menuBar(wearing kit: Kit?) -> NSImage {
        guard let kit else { return menuBar }
        if let made = dressed[kit] { return made }
        let made = menuBarImage(hat: kit)
        dressed[kit] = made
        return made
    }

    /// The same, with a dot in the top corner: a new version is waiting.
    static func menuBar(wearing kit: Kit?, dot: Bool) -> NSImage {
        let plain = menuBar(wearing: kit)
        guard dot else { return plain }
        if let made = dotted[kit] { return made }
        let made = withDot(plain)
        dotted[kit] = made
        return made
    }

    /// A pixel dot (5 × 5 pt, corners off) at the top right, with a 1 pt gap cut out of him round
    /// it so it reads against the crab in light and dark menu bars.
    private static func withDot(_ base: NSImage) -> NSImage {
        let size = base.size
        let out = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            guard let context = NSGraphicsContext.current?.cgContext else { return true }
            func shape(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat) -> CGPath {
                // A square with its corner points knocked off, on whole points.
                let path = CGMutablePath()
                path.addRect(CGRect(x: x + 1, y: y, width: side - 2, height: side))
                path.addRect(CGRect(x: x, y: y + 1, width: side, height: side - 2))
                return path
            }
            let side: CGFloat = 5
            let x = size.width - side - 1, y = size.height - side
            context.setBlendMode(.clear)
            context.addPath(shape(x - 1, y - 1, side + 2))
            context.fillPath()
            context.setBlendMode(.normal)
            context.setFillColor(NSColor.systemRed.cgColor)
            context.addPath(shape(x, y, side))
            context.fillPath()
            return true
        }
        return out
    }

    private static func menuBarImage(hat: Kit?) -> NSImage {
        // 24 × 16 pt keeps one grid cell per point, so the pixels stay crisp.
        let renderer = ImageRenderer(content: CrabView(mood: .idle, still: true, roomForProps: false)
            .environment(\.wornHat, hat).frame(width: 24, height: 16))
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(systemSymbolName: "trash", accessibilityDescription: "Bin Man") ?? NSImage()
        image.size = NSSize(width: 24, height: 16)
        return image
    }
}
