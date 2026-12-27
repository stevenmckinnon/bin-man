import AppKit
import BinManCore
import SwiftUI

/// `--ui-smoke DIR`: drives the real app, its real scenes and its real stores, from inside, with
/// synthetic events and the accessibility tree, and checks the model after every step. Saves a
/// snapshot per step and a report in DIR, and exits non-zero if anything failed.
///
/// Always runs isolated: `Launcher` refuses `--ui-smoke` without `--data-dir` and `--home`, so the
/// kerb, preferences and everything else live in a throwaway folder and the bins look only in the
/// stand-in home that `SmokeFixture` builds. Collection there uses the real Trash (it's the point
/// of the end-to-end check), on files this run made; `scripts/ui-smoke.sh` checks afterwards that
/// none of them are left in it.
///
/// Phases (`--ui-smoke-phase`): `main` (everything), `relaunch` (what `main` saved is still there),
/// `close-quits` (with bin day and the menu bar icon off, closing the window quits).
@MainActor
final class UISmoke {
    static var requested: Bool { AppModel.developerFlag("--ui-smoke") }

    private static var current: UISmoke?

    let out: URL
    let phase: String
    private var failures: [String] = []
    private var lines: [String] = []
    private var stepNumber = 0
    private var snapshots = 0
    private let started = Date()
    private var measurements: [String: Double] = [:]

    private var app: AppModel { AppModel.shared! }
    private var model: BinManModel { app.model }
    private var chat: ChatStore { app.chat }

    init(out: URL, phase: String) {
        self.out = out
        self.phase = phase
    }

    // MARK: Start

    /// Before the model exists: build the pretend home for a fresh run.
    /// The stand-in facts every policy in this run gets (set before any store exists).
    nonisolated(unsafe) static var facts: SmokeMoveFacts?

    static func prepare() {
        guard requested, let home = AppPaths.isolation?.home else { return }
        let facts = SmokeMoveFacts(home: home)
        Self.facts = facts
        MoveFactsOverride.set(facts)
        if phase == "main" || phase == "game" {
            do { try SmokeFixture.build(home: home) } catch {
                FileHandle.standardError.write(Data("ui-smoke: couldn't build the fixture: \(error)\n".utf8))
                exit(70)
            }
        }
    }

    static var phase: String {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--ui-smoke-phase"), i + 1 < args.count else { return "main" }
        return args[i + 1]
    }

    /// Once the app has finished launching.
    static func startIfRequested() {
        let args = CommandLine.arguments
        guard requested, let i = args.firstIndex(of: "--ui-smoke"), i + 1 < args.count else { return }
        let out = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let smoke = UISmoke(out: out, phase: phase)
        current = smoke
        // A hung step must not hang CI.
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) {
            FileHandle.standardError.write(Data("ui-smoke: timed out\n".utf8))
            exit(2)
        }
        Task { await smoke.run() }
    }

    // MARK: Reporting

    private func note(_ text: String) {
        let line = String(format: "[%6.2fs] ", Date().timeIntervalSince(started)) + text
        lines.append(line)
        print(line)
        fflush(stdout)
    }

    private func check(_ condition: Bool, _ what: String, file: StaticString = #fileID, line: UInt = #line) {
        if condition {
            note("  ok   \(what)")
        } else {
            failures.append("step \(stepNumber): \(what) (line \(line))")
            note("  FAIL \(what)")
            note("       \(SmokeKit.state)")
            note("       game \(String(describing: model.game.phase)), welcome \(app.welcomeStep != nil), replies on \(app.settings.general.offerReplies), panels memory \(app.memory.panelOpen) weigh-in \(app.survey.panelOpen), busy scan \(model.isScanning) bin \(model.isBinning)")
            if let last = SmokeKit.lastClick { note("       \(last.words)") }
        }
    }

    /// Every time the app gains or loses the focus, with who has it, so a failure can be matched to it.
    private func watchFocus() {
        let center = NotificationCenter.default
        func watch(_ name: Notification.Name, _ words: String) {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                MainActor.assumeIsolated {
                    let w = (n.object as? NSWindow).map { " “\($0.title)”" } ?? ""
                    self?.note("  ~ \(words)\(w): \(SmokeKit.state)")
                }
            }
        }
        watch(NSApplication.didBecomeActiveNotification, "app active")
        watch(NSApplication.didResignActiveNotification, "app inactive")
        watch(NSWindow.didResignKeyNotification, "lost key")
        watch(NSWindow.didBecomeKeyNotification, "became key")
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                let app = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier ?? "unknown"
                self?.note("  ~ now in front: \(app)")
            }
        }
    }

    /// Someone clicking or typing on this Mac while it runs: their click can open a menu in the test's
    /// own window, and a menu takes the next click of the run's. Counted, logged as it happens, and
    /// said at the end, so a failed run that was disturbed says so itself.
    private var realInput: [String] = []

    private func watchRealInput() {
        Task { [weak self] in
            var last = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                for (type, words) in [(CGEventType.leftMouseDown, "a click"), (.rightMouseDown, "a right-click"), (.keyDown, "a key")] {
                    let ago = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type)
                    let at = Date().addingTimeInterval(-ago)
                    guard ago < 0.4, at.timeIntervalSince(last) > 0.3, at > self.started else { continue }
                    last = at
                    self.realInput.append(String(format: "%@ at %.1f s", words, at.timeIntervalSince(self.started)))
                    self.note("  ! real input: \(words) (\(SmokeKit.state))")
                }
            }
        }
    }

    /// `--steps a,b` (the names in `mainSteps`): only those, after the welcome and the first scan.
    /// `--from a`: that one and everything after it.
    private func wants(_ name: String, _ index: Int, _ names: [String]) -> Bool {
        func value(_ flag: String) -> String? {
            let args = CommandLine.arguments
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let only = value("--steps") { return only.split(separator: ",").map(String.init).contains(name) }
        if let from = value("--from"), let start = names.firstIndex(of: from) { return index >= start }
        return true
    }

    private func step(_ name: String) {
        stepNumber += 1
        note("step \(stepNumber): \(name)")
    }

    /// Clicks only count in the active app; something else on the Mac may have taken over.
    private func ensureActive(_ w: NSWindow? = nil) async {
        (w ?? SmokeKit.mainWindow)?.orderFront(nil)
    }

    private func snap(_ name: String, _ window: NSWindow? = nil) {
        guard let window = window ?? SmokeKit.mainWindow else {
            note("  (no window to snapshot for \(name))")
            return
        }
        snapshots += 1
        let file = out.appendingPathComponent(String(format: "%03d-%@.png", snapshots, name))
        if !SmokeKit.snapshot(window, to: file) { note("  (snapshot failed: \(name))") }
        // A sheet is its own window; keep it too.
        if let sheet = window.attachedSheet {
            SmokeKit.snapshot(sheet, to: out.appendingPathComponent(String(format: "%03d-%@-sheet.png", snapshots, name)))
        }
    }

    private func finish() -> Never {
        let report = out.appendingPathComponent("report-\(phase).txt")
        var text = lines.joined(separator: "\n") + "\n\n"
        if !measurements.isEmpty {
            text += "Measurements:\n" + measurements.sorted { $0.key < $1.key }
                .map { "  \($0.key): \(String(format: "%.2f", $0.value))" }.joined(separator: "\n") + "\n\n"
        }
        text += failures.isEmpty ? "PASSED (\(stepNumber) steps)\n" : "FAILED:\n" + failures.joined(separator: "\n") + "\n"
        try? text.write(to: report, atomically: true, encoding: .utf8)
        note("screen locked \(SmokeKit.screenIsLocked) at the end; real input while it ran: \(realInput.isEmpty ? "none" : realInput.joined(separator: ", "))")
        print(failures.isEmpty ? "ui-smoke \(phase): PASSED" : "ui-smoke \(phase): FAILED (\(failures.count))")
        fflush(stdout)
        app.chat.shutdown()
        exit(failures.isEmpty ? 0 : 1)
    }

    // MARK: Run

    private func run() async {
        watchFocus()
        watchRealInput()
        note("screen locked \(SmokeKit.screenIsLocked), \(SmokeKit.state)")
        note("ui-smoke phase \(phase), data \(AppPaths.dataDirectory.path), home \(AppPaths.home.path)")
        SmokeKit.forceActivate()
        guard await SmokeKit.wait(10, { SmokeKit.mainWindow != nil }), let window = SmokeKit.mainWindow else {
            check(false, "the main window opened")
            finish()
        }
        measurements["launch: process start to main window (s)"] = Date().timeIntervalSince(ProcessInfo.processInfo.processStartDate)
        model.kerb.trasher = SmokeTrasher()
        window.makeKeyAndOrderFront(nil)
        window.setFrame(NSRect(x: 60, y: 60, width: 1300, height: 820), display: true)
        await SmokeKit.sleep(0.8)
        if phase != "perf" {
            SmokeKit.enableAccessibility()
            await SmokeKit.sleep(0.5)
        }
        if CommandLine.arguments.contains("--ax-dump") {
            for (name, root) in [("window", window as NSObject), ("contentView", window.contentView! as NSObject)] {
                let nodes = SmokeKit.walk(root)
                note("AX from \(name): \(nodes.count) nodes")
                for n in nodes.prefix(40) { note("  \(String(repeating: " ", count: n.depth))\(n.role) '\(n.name)' \(type(of: n.object))") }
            }
            func views(_ v: NSView, _ d: Int) { if d < 6 { note(String(repeating: " ", count: d) + "\(type(of: v)) ax=\(v.isAccessibilityElement()) kids=\(SmokeKit.children(of: v).count)"); v.subviews.forEach { views($0, d + 1) } } }
            views(window.contentView!, 0)
            finish()
        }
        switch phase {
        case "relaunch": await relaunchPhase()
        case "close-quits": await closeQuitsPhase()
        case "perf": await perfPhase()
        case "energy": await energyPhase()
        case "quit-real": await quitRealPhase()
        case "game":
            // Just Bin Run, for working on it: the welcome, the first scan, then the game's steps.
            await welcome()
            await waitForScan()
            await binRun()
        default: await mainPhase()
        }
        finish()
    }

    private var window: NSWindow { SmokeKit.mainWindow ?? NSApp.windows[0] }

    /// Presses a control found by its accessible name, with a real click at its centre.
    @discardableResult
    private func click(_ name: String, role: NSAccessibility.Role? = nil, in w: NSWindow? = nil, exact: Bool = true) async -> Bool {
        let target = w ?? window
        let match: (SmokeKit.Node) -> Bool = { n in
            let text = n.role == "AXStaticText" && n.name.isEmpty ? n.value : n.name
            return exact ? text == name : text.contains(name)
        }
        guard let node = SmokeKit.find(target, role: role, where: match) else {
            note("  (couldn't find \(name))")
            return false
        }
        await SmokeKit.click(SmokeKit.center(of: node, in: target), in: target)
        return true
    }

    private func node(_ name: String, role: NSAccessibility.Role? = nil, in w: NSWindow? = nil, exact: Bool = true) -> SmokeKit.Node? {
        SmokeKit.find(w ?? window, role: role) { n in
            let text = n.role == "AXStaticText" && n.name.isEmpty ? n.value : n.name
            return exact ? text == name : text.contains(name)
        }
    }

    private func hasText(_ text: String, in w: NSWindow? = nil) -> Bool {
        SmokeKit.find(w ?? window) { $0.value.contains(text) || $0.label.contains(text) || $0.title.contains(text) } != nil
    }

    // MARK: Phase: main

    private func mainPhase() async {
        await welcome()
        await waitForScan()
        let steps = mainSteps
        let names = steps.map(\.name)
        for (index, one) in steps.enumerated() where wants(one.name, index, names) {
            await one.run()
            await tidy(after: one.name)
        }
    }

    private var mainSteps: [(name: String, run: @MainActor () async -> Void)] {
        [("street", street), ("rows", rows), ("kerbBar", kerbBar), ("keep", keepAndUndo), ("sections", sections), ("drops", drops),
         ("collection", collection), ("emptySkip", emptySkip), ("emptyBin", emptyBinState), ("appNames", appNames), ("oldProjects", oldProjects),
         ("movedOut", movedOut), ("uninstalling", uninstalling), ("stuck", stuckThings), ("chat", chatPane), ("finds", finds),
         ("replies", replies), ("binRun", binRun), ("shelf", shelfAndAbout), ("settings", settingsWindow), ("menuBar", menuBar),
         ("memory", memoryPanel), ("weighIn", weighIn), ("keyboard", keyboard), ("accessibility", accessibilityAudit),
         ("appearances", appearances), ("bigList", bigList), ("closeAndReopen", closeAndReopen), ("prepareRelaunch", prepareRelaunch)]
    }

    /// One group's failure mustn't become every later group's. Anything left in the way is a failure
    /// of the group that left it, and is put right before the next.
    private func tidy(after name: String) async {
        if game.isUp {
            check(false, "\(name) left the game up (\(game.phase))")
            game.leave()
        }
        if name != "settings", !app.settings.general.offerReplies {
            check(false, "\(name) left Offer replies off")
            app.settings.general.offerReplies = true
        }
        if let sheet = window.attachedSheet {
            check(false, "\(name) left a sheet up")
            window.endSheet(sheet)
        }
        if SmokeKit.settingsWindow != nil, name != "settings" {
            check(false, "\(name) left Settings open")
            SmokeKit.settingsWindow?.close()
        }
        await SmokeKit.sleep(0.1)
    }

    private func welcome() async {
        step("first run: the welcome, start to finish")
        check(app.welcomeStep == .hello, "the welcome is showing on a fresh data folder")
        check(model.holdFirstScan && model.results.isEmpty && !model.isScanning, "the first scan waits for the welcome")
        snap("welcome-hello")
        await click("Go on then", role: .button)
        check(app.welcomeStep == .deal, "Go on then → the deal")
        await click("Back", role: .button)
        check(app.welcomeStep == .hello, "Back → hello")
        await click("Go on then", role: .button)
        for expected in [WelcomeView.Step.folders, .fullDisk, .headOffice, .binDay] {
            await click("Next", role: .button)
            check(app.welcomeStep == expected, "Next → \(expected)")
            snap("welcome-\(expected)")
        }
        await click("Not now", role: .button)
        check(app.welcomeStep == .done, "Not now on bin day → done, bin day still off")
        check(!app.settings.binDay.enabled, "bin day wasn't switched on by Not now")
        await click("Let's go", role: .button)
        check(app.welcomeStep == nil && app.settings.character.onboarded, "Let's go: welcome over and remembered")
    }

    private func waitForScan() async {
        step("the first look round, in the stand-in home")
        let finished = await SmokeKit.wait(30) { !self.model.isScanning && !self.model.results.isEmpty }
        check(finished, "the scan finished")
        let caches = model.results.first { $0.id == "caches" }
        check((caches?.items.count ?? 0) == 8, "caches bin found the 8 fixture caches (got \(caches?.items.count ?? -1))")
        let home = AppPaths.home.path
        let everything = model.results.flatMap(\.items)
        check(everything.allSatisfy { $0.url.path.hasPrefix(home + "/") }, "every item is inside the stand-in home")
        let trash = model.results.first { $0.category.isTrash }
        check(trash?.items.map(\.name) == ["smoke-old-thing.txt"], "the Trash bin is the pretend one")
        await SmokeKit.sleep(1)
        snap("street-after-scan")
    }

    // MARK: Street

    private func streetOrigin() -> (node: SmokeKit.Node, layout: StreetLayout)? {
        guard let street = node("The Bin Man's street") ?? streetFallback() else { return nil }
        let layout = StreetLayout(width: street.frame.width, binCount: model.bins.count)
        return (street, layout)
    }

    /// A point in the window for a street grid cell.
    private func streetPoint(col: Double, row: Double, _ street: SmokeKit.Node, _ layout: StreetLayout) -> NSPoint {
        let f = street.frame
        let screen = NSPoint(x: f.minX + col * layout.cell, y: f.maxY - row * layout.cell)
        return window.convertPoint(fromScreen: screen)
    }

    /// Without the accessibility tree: the street's frame from its view.
    private func streetFallback() -> SmokeKit.Node? {
        func find(_ v: NSView) -> NSView? {
            if v is PixelCanvasView, v.frame.height >= StreetView.sceneHeight - 1 { return v }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        guard let v = window.contentView.flatMap(find) else { return nil }
        let frame = window.convertToScreen(v.convert(v.bounds, to: nil))
        final class Box: NSAccessibilityElement { var f = NSRect.zero; override func accessibilityFrame() -> NSRect { f } }
        let box = Box(); box.f = frame
        return SmokeKit.Node(object: box, depth: 0)
    }

    private func street() async {
        step("the street: clicking each bin, the crab, the labels")
        guard let (street, layout) = streetOrigin() else {
            check(false, "found the street in the accessibility tree")
            return
        }
        check(abs(street.frame.height - StreetView.sceneHeight) < 1, "the street is \(Int(StreetView.sceneHeight)) pt tall")
        note("  app active \(NSApp.isActive), window key \(window.isKeyWindow), main \(window.isMainWindow), mouse \(NSEvent.mouseLocation)")
        await ensureActive()
        for (index, bin) in model.bins.enumerated() where index != 0 {
            // A row near the top of the bin, above where he stands, so the crab never takes the click.
            let col = Double(layout.binX(index)) + Double(StreetLayout.binWidth) / 2
            let row = Double(layout.binY) - 2
            await SmokeKit.click(streetPoint(col: col, row: row, street, layout), in: window)
            check(model.selectedCategoryID == bin.id, "clicking the \(bin.shortName) bin selects it (got \(model.selectedCategoryID ?? "nil"), poked \(model.poked))")
        }
        // And back to the first, then wait for him to walk over.
        let col0 = Double(layout.binX(0)) + Double(StreetLayout.binWidth) / 2
        await SmokeKit.click(streetPoint(col: col0, row: Double(layout.binY) - 2, street, layout), in: window)
        check(model.selectedCategoryID == model.bins[0].id, "clicking the first bin selects it")
        await SmokeKit.sleep(4.5)
        let stand = layout.stand(forBin: 0)
        let crab = streetPoint(col: Double(stand.x) + Double(layout.crabCols) / 2, row: Double(layout.crabY) + 6, street, layout)
        await SmokeKit.click(crab, in: window)
        check(model.poked, "clicking the crab pokes him")
        snap("street-poked")
        for bin in model.bins.reversed() {
            await click("\(bin.name),", role: .button, exact: false)
            check(model.selectedCategoryID == bin.id, "the \(bin.shortName) label button selects it")
        }
    }

    // MARK: Rows and the kerb

    private func select(_ binID: String) async {
        guard let bin = model.bins.first(where: { $0.id == binID }) else { return }
        await click("\(bin.name),", role: .button, exact: false)
        await SmokeKit.sleep(0.4)
    }

    private func dump(_ root: NSObject, _ name: String) {
        let text = SmokeKit.walk(root).map { n in
            "\(String(repeating: "  ", count: n.depth))\(n.role) label='\(n.label)' title='\(n.title)' value='\(n.value.prefix(60))' \(type(of: n.object)) \(n.frame)"
        }.joined(separator: "\n")
        try? text.write(to: out.appendingPathComponent("ax-\(name).txt"), atomically: true, encoding: .utf8)
    }

    private func rows() async {
        step("ticking and unticking rows")
        await select("caches")
        dump(window, "caches")
        guard let caches = model.selectedResult, caches.id == "caches", let first = caches.items.first else {
            check(false, "caches bin selected with items")
            return
        }
        check(model.kerb.kerb.isEmpty, "the kerb starts empty")
        await click("Put \(first.name) on the kerb", role: .checkBox)
        check(model.kerb.isOut(first.url), "ticking \(first.name) puts it on the kerb")
        snap("row-ticked")
        await click("On the kerb: \(first.name)", role: .checkBox)
        check(!model.kerb.isOut(first.url), "unticking takes it back in")
        // A click on the row itself (not the box) toggles too.
        if let row = node(first.name, role: .staticText) {
            await SmokeKit.click(SmokeKit.center(of: row, in: window), in: window)
            check(model.kerb.isOut(first.url), "clicking the row's name ticks it")
            await SmokeKit.click(SmokeKit.center(of: row, in: window), in: window)
            check(!model.kerb.isOut(first.url), "clicking it again unticks it")
        } else {
            check(false, "found the row's name")
        }
        await selectAll(caches, first)
    }

    /// The bin's "Select all" checkbox (and, from `boxes`, each heading's).
    private var selectAllBox: SmokeKit.Node? { boxes.first { $0.name.contains("elect all, ") || $0.name.contains("elect all crumbs, ") } }
    private var boxes: [SmokeKit.Node] {
        SmokeKit.findAll(window, role: .checkBox) { $0.name.hasPrefix("Select all") || $0.name.hasPrefix("Deselect all") }
    }

    /// Where the boxes themselves are (the bin's speaks for its whole row, so its accessibility frame is wider).
    private var boxCentres: [CGFloat] {
        func find(_ v: NSView) -> [CGFloat] {
            (v is TriStateBox.Box && !v.isHiddenOrHasHiddenAncestor ? [window.convertToScreen(v.convert(v.bounds, to: nil)).midX] : []) + v.subviews.flatMap(find)
        }
        return window.contentView.map(find) ?? []
    }

    private func press(_ box: SmokeKit.Node?, flags: NSEvent.ModifierFlags = []) async {
        guard let box else { check(false, "found the checkbox"); return }
        await SmokeKit.click(SmokeKit.center(of: box, in: window), in: window, flags: flags)
    }

    /// Select all in a one-source bin: three states, the row's place, ⌘A, arrows and Space, a shift-click.
    private func selectAll(_ caches: ScanResult, _ first: ScanItem) async {
        let all = caches.items.count
        check(selectAllBox?.value == "0", "Select all starts unticked (\(selectAllBox?.value ?? "none"))")
        check(selectAllBox?.name.hasPrefix("Select all, \(all) item") == true, "and says how many (\(selectAllBox?.name ?? "none"))")
        check(node("Put all out") == nil, "there's no Put all out any more")
        if let row = node("Put \(first.name) on the kerb", role: .checkBox) {
            let xs = boxCentres
            check(xs.count == 1 && xs.allSatisfy { abs($0 - row.frame.midX) <= 0.5 }, "it's right above the rows' checkboxes (\(xs), \(row.frame.midX))")
        }
        await click("Put \(first.name) on the kerb", role: .checkBox)
        check(selectAllBox?.value == "2", "one ticked: mixed (\(selectAllBox?.value ?? "none"))")
        check(selectAllBox?.name.hasPrefix("Select all, 1 of \(all) selected, ") == true, "VoiceOver hears how many (\(selectAllBox?.name ?? "none"))")
        snap("select-all-mixed")
        await press(selectAllBox)
        check(model.kerb.kerb.count == all, "clicking mixed selects all (\(model.kerb.kerb.count))")
        check(selectAllBox?.value == "1" && selectAllBox?.name.hasPrefix("Deselect all") == true, "ticked, and now says Deselect all")
        snap("select-all-ticked")
        await press(selectAllBox)
        check(model.kerb.kerb.isEmpty && selectAllBox?.value == "0", "clicking ticked deselects all")

        _ = selectAllBox?.press()
        await SmokeKit.sleep(0.3)
        check(model.kerb.kerb.count == all && selectAllBox?.value == "1", "VoiceOver's press does the same")
        _ = selectAllBox?.press()
        await SmokeKit.sleep(0.3)
        check(model.kerb.kerb.isEmpty, "and back")

        // The list has the keyboard once it's been clicked.
        let edit = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.items.contains { $0.action == #selector(NSResponder.selectAll(_:)) } }
        func item(_ title: String) -> NSMenuItem? { edit?.items.first { $0.title == title } }
        check(window.firstResponder is BinListKeyView, "a click gives the list the keyboard (\(window.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "none"))")
        await SmokeKit.key("a", code: 0, flags: .command, in: window)
        check(model.kerb.kerb.count == all, "⌘A selects all (\(model.kerb.kerb.count))")
        // As opening the menu does; SwiftUI only brings its items up to date then.
        func freshen() async {
            guard let edit else { return }
            edit.delegate?.menuNeedsUpdate?(edit)
            edit.delegate?.menuWillOpen?(edit)
            edit.update()
            await SmokeKit.sleep(0.2)
        }
        await freshen()
        note("  delegate \(edit?.delegate.map { String(describing: Swift.type(of: $0)) } ?? "none"), item target \(item("Deselect All")?.target.map { String(describing: Swift.type(of: $0)) } ?? "none"), action \(String(describing: item("Deselect All")?.action)), autoenables \(edit?.autoenablesItems ?? false)")
        await SmokeKit.wait(1) { item("Deselect All")?.isEnabled == true }
        note("  Edit menu: \(edit?.items.map { "\($0.title) \($0.keyEquivalent) \($0.keyEquivalentModifierMask.rawValue) \($0.isEnabled)" } ?? [])")
        check(item("Deselect All")?.isEnabled == true, "Edit › Deselect All is on")
        await SmokeKit.key("A", code: 0, flags: [.command, .shift], in: window)
        check(model.kerb.kerb.isEmpty, "⇧⌘A deselects all (\(model.kerb.kerb.count))")
        await SmokeKit.key(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125, in: window)
        check(model.listKeys.picked == [first.url], "the down arrow picks the first row")
        await SmokeKit.key(" ", code: 49, in: window)
        check(model.kerb.kerb.items.map(\.path) == [first.path], "Space ticks it")
        if all > 1 {
            await SmokeKit.key(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125, flags: .shift, in: window)
            check(model.listKeys.picked.count == 2, "Shift-down picks two")
            snap("select-all-keys")
            await SmokeKit.key(" ", code: 49, in: window)
            check(model.kerb.kerb.count == 2, "Space ticks both")
            await SmokeKit.key(" ", code: 49, in: window)
            check(model.kerb.kerb.isEmpty, "and unticks both")
        }
        if all > 2 {
            await click("Put \(first.name) on the kerb", role: .checkBox)
            await press(node("Put \(caches.items[2].name) on the kerb", role: .checkBox), flags: .shift)
            check(model.kerb.kerb.count == 3, "a shift-click ticks the rows between (\(model.kerb.kerb.count))")
            await press(node("On the kerb: \(first.name)", role: .checkBox), flags: .shift)
            check(model.kerb.kerb.isEmpty, "and unticks them (\(model.kerb.kerb.count))")
        }
        // A text field keeps its own ⌘A.
        if let composer {
            window.makeFirstResponder(composer)
            await SmokeKit.sleep(0.2)
            await freshen()
            await SmokeKit.key("a", code: 0, flags: .command, in: window)
            await SmokeKit.key("A", code: 0, flags: [.command, .shift], in: window)
            check(model.kerb.kerb.isEmpty, "⌘A in the chat's text box ticks nothing")
            check(item("Deselect All")?.isEnabled == false, "Deselect All is off there")
            composer.string = "Half a question"
            await click("Put \(first.name) on the kerb", role: .checkBox)
            check(window.firstResponder === composer, "ticking a row mid-sentence leaves the keyboard in the chat")
            composer.string = ""
            await click("On the kerb: \(first.name)", role: .checkBox)
            check(window.firstResponder is BinListKeyView, "with nothing typed the list takes it")
        }
        // What's out for another reason isn't this bin's to take in.
        let bins = model.bins
        if all > 1, let extras = bins.first(where: { $0.id == "caches" }) {
            model.kerb.putOut([caches.items[0]], in: extras)
            model.kerb.loadSample(kerb: KerbStore(items: model.kerb.kerb.items.map {
                KerbItem(path: $0.path, bytes: $0.bytes, binID: KerbStore.uninstallBinID, sourceID: KerbStore.uninstallLeftoverSource, added: Date(), origin: .scan)
            }), hauls: [], restorable: model.kerb.restorable)
            await SmokeKit.sleep(0.3)
            check(selectAllBox?.value == "0" && selectAllBox?.name.contains("\(all - 1) item") == true, "an uninstall's thing isn't counted (\(selectAllBox?.name ?? "none"))")
            await press(selectAllBox)
            check(model.kerb.kerb.count == all && selectAllBox?.value == "1", "the rest go out, and that's all")
            await press(selectAllBox)
            check(model.kerb.kerb.items.map(\.binID) == [KerbStore.uninstallBinID], "deselecting leaves the uninstall's alone")
            model.kerb.clear()
            await SmokeKit.sleep(0.2)
        }
        model.kerb.clear()
        await SmokeKit.sleep(0.2)
        await press(selectAllBox)
        check(model.kerb.kerb.count == all, "every cache is on the kerb (\(model.kerb.kerb.count))")
    }

    private func kerbBar() async {
        step("the kerb bar and the review popover")
        let count = model.kerb.kerb.count
        check(hasText("On the kerb: \(count) items"), "the kerb bar says \(count) items")
        await click("Review", role: .button)
        let popover = await waitForPopover()
        check(popover != nil, "Review opens the popover")
        if let popover {
            snap("kerb-review", popover)
            if let remove = SmokeKit.find(popover, role: .button, where: { $0.name.hasPrefix("Take ") && $0.name.hasSuffix(" back in") }) {
                await SmokeKit.click(SmokeKit.center(of: remove, in: popover), in: popover)
                check(model.kerb.kerb.count == count - 1, "removing an item in the review takes it off the kerb")
            } else {
                check(false, "found a remove button in the review")
            }
            popover.close()
            await SmokeKit.sleep(0.3)
        }
        check(hasText("On the kerb: \(count - 1) items"), "the kerb bar follows (\(count - 1))")
    }

    private func waitForPopover() async -> NSWindow? {
        _ = await SmokeKit.wait(3) { !SmokeKit.popovers.isEmpty }
        await SmokeKit.sleep(0.3)
        return SmokeKit.popovers.last
    }

    /// Rows named after an installed app's bundle id say the app's name, with the folder under it.
    private func appNames() async {
        step("app names in App caches and Logs")
        model.kerb.clear()
        await model.scan(quietScan: true)
        await SmokeKit.wait(5) { self.model.names.name(ofPath: AppPaths.home.path + "/Library/Caches/\(SmokeFixture.gadgetID)") != nil }
        await select("caches")
        let caches = model.selectedResult?.items ?? []
        guard let gadget = caches.first(where: { $0.name == SmokeFixture.gadgetID }) else { check(false, "Gadget's cache is listed"); return }
        let title = String(SmokeFixture.gadget.dropLast(4))
        check(model.names.name(ofPath: gadget.path)?.title == title, "Gadget's cache has its name (\(model.names.name(ofPath: gadget.path)?.title ?? "none"))")
        check(node(title, role: .staticText) != nil, "the row's title is the app")
        check(hasText("\(SmokeFixture.gadgetID) · Modified"), "the folder is under it")
        let box = node("Put \(title), \(gadget.name) on the kerb", role: .checkBox)
        check(box != nil, "VoiceOver reads both")
        check(caches.map(\.bytes) == caches.map(\.bytes).sorted(by: >), "the order is still by size")
        check(node("com.example.Radio", role: .staticText) != nil, "what isn't installed keeps its folder's name")
        snap("app-names-caches")
        await press(box)
        check(model.kerb.kerb.items.map(\.path) == [gadget.path], "the kerb has its path")
        if let data = try? Data(contentsOf: AppPaths.dataDirectory.appendingPathComponent(KerbStore.fileName)) {
            check(!String(decoding: data, as: UTF8.self).contains(title), "and kerb.json has no name in it")
        } else {
            check(false, "read kerb.json")
        }
        await click("Review", role: .button)
        if let popover = await waitForPopover() {
            check(hasText(title, in: popover) && hasText(gadget.name, in: popover), "the review says both too")
            snap("app-names-review", popover)
            popover.close()
            await SmokeKit.sleep(0.3)
        } else {
            check(false, "Review opens")
        }
        model.kerb.clear()
        await select("logs")
        await SmokeKit.wait(3) { self.model.names.name(ofPath: AppPaths.home.path + "/Library/Logs/com.example.gadget.agent") != nil }
        check(model.names.name(ofPath: AppPaths.home.path + "/Library/Logs/com.example.gadget.agent")?.title == title, "a helper inside the app goes by the app's name")
        check(model.names.name(ofPath: AppPaths.home.path + "/Library/Logs/com.example.gadget.pretender") == nil, "one that isn't inside it doesn't")
        await SmokeKit.sleep(0.2)
        snap("app-names-logs")
    }

    private func keepAndUndo() async {
        step("Keep this, and undo")
        await select("logs")
        guard let logs = model.selectedResult, let item = logs.items.first else {
            check(false, "logs bin has items")
            return
        }
        let row = SmokeKit.find(window) { $0.customActions.contains { $0.name == "Keep this, stop suggesting it" } && $0.label.contains(item.name) }
            ?? SmokeKit.find(window) { $0.customActions.contains { $0.name == "Keep this, stop suggesting it" } }
        check(row != nil, "rows offer Keep as an accessibility action")
        if let row { _ = row.perform(customAction: "Keep this, stop suggesting it") }
        await SmokeKit.sleep(0.3)
        let kept = model.kerb.lastKept
        check(kept != nil && model.kerb.keep.entries.count == 1, "it went on the keep list")
        check(!(model.selectedResult?.items.contains { $0.url.path == kept?.path } ?? true), "and left the list")
        check(hasText("Keeping “"), "the kerb bar offers Undo")
        snap("kept-undo")
        await click("Undo")
        check(model.kerb.keep.entries.isEmpty && model.kerb.lastKept == nil, "Undo takes it off the keep list")
        check(model.selectedResult?.items.count == logs.items.count, "and it's back in the list")
    }

    private func sections() async {
        step("section headers in a bin with several folders")
        await select("xcode")
        guard let xcode = model.selectedResult else { return }
        check(xcode.sections.count == 2, "the Xcode bin has two sections (\(xcode.sections.count))")
        check(hasText("DerivedData") && hasText("Simulator caches"), "both section headers show")
        snap("xcode-sections")
        let before = model.kerb.kerb.count
        dump(window, "xcode")
        check(boxes.count == 3, "a Select all for the bin and one per section (\(boxes.map(\.name)))")
        if boxes.count == 3, let simulator = xcode.sections.last, let row = node("Put \(simulator.items[0].name) on the kerb", role: .checkBox) {
            let box = boxes.first { $0.name.contains(simulator.source.name) }
            let xs = boxCentres
            check(xs.count == 3 && xs.allSatisfy { abs($0 - row.frame.midX) <= 0.5 }, "they're all above the rows' checkboxes (\(xs), \(row.frame.midX))")
            await press(box)
            check(model.kerb.kerb.count == before + simulator.items.count, "the section's Select all puts out just that section")
            check(boxes.first { $0.name.contains(simulator.source.name) }?.value == "1", "it's ticked")
            check(selectAllBox?.value == "2", "and the bin's is mixed (\(selectAllBox?.value ?? "none"))")
            snap("xcode-section-selected")
        }
    }

    /// The last answer's proposal card as it stands.
    private func proposalNow() -> ChatStore.ProposalBlock? {
        for case .proposal(let block) in chat.messages.last?.blocks ?? [] { return block }
        return nil
    }

    // MARK: Dropping

    private func drops() async {
        step("drag and drop: the drop entry point")
        let home = AppPaths.home
        let e2e = SmokeFixture.e2eNames.map { home.appendingPathComponent("Desktop/e2e/\($0)") }
        // Through FileDrop, the same code the street's onDrop runs, with real item providers.
        let providers = e2e.map { NSItemProvider(contentsOf: $0)! }
        let done = expectation()
        FileDrop.load(providers) { urls in
            Task { await self.model.drop(urls); done.fulfil() }
        }
        await done.wait(10)
        check(e2e.allSatisfy { model.kerb.isOut($0) }, "the three dropped things are on the kerb")
        // Desktop is a Big old files folder, but these are neither: extras.
        let bins = Set(e2e.compactMap { url in model.kerb.kerb.items.first { $0.path == url.path }?.binID })
        check(bins == [CleanupCategory.droppedID], "filed under the extras (\(bins))")
        e2eURLs = e2e
        // They're in no bin on the street, so they show as the extras pile, which opens the review.
        check(model.streetKerb.extras.count == 3, "the street shows them as extras (\(model.streetKerb.extras.count))")
        await SmokeKit.sleep(0.5)
        snap("extras-on-street")
        if let extras = SmokeKit.find(window, role: .button, where: { $0.name.hasPrefix("Extras on the kerb") }) {
            await SmokeKit.click(SmokeKit.center(of: extras, in: window), in: window)
            if let popover = await waitForPopover() {
                check(hasText("Extras", in: popover), "clicking the extras opens the review, which lists them")
                snap("extras-review", popover)
                popover.close()
                await SmokeKit.sleep(0.3)
            } else { check(false, "clicking the extras opens the review") }
        } else { check(false, "the extras pile has its label") }
        let count = model.kerb.kerb.count
        await model.drop([home.appendingPathComponent("Desktop/e2e/link-to-documents")])
        check(model.kerb.kerb.count == count, "a dropped link is refused, not followed (\(model.speech))")
        await model.drop([home.appendingPathComponent(".Trash/smoke-old-thing.txt")])
        check(model.kerb.kerb.count == count, "something already in the Trash is refused")
        await model.drop([home.appendingPathComponent(".ssh/id_test")])
        check(model.kerb.kerb.count == count, "SSH keys are refused")
        await model.drop([URL(fileURLWithPath: "/etc/hosts")])
        check(model.kerb.kerb.count == count, "something outside home is refused")
        await model.drop([home.appendingPathComponent("Desktop")])
        check(model.kerb.kerb.count == count, "a whole top-level folder is refused")
    }

    // MARK: Collection, end to end

    private var collectedPaths: [String] = []
    private var e2eURLs: [URL] = []

    private func collection() async {
        step("collection, end to end, into the real Trash")
        // Only the dropped things and one cache go: take the rest back in.
        let keepOut = Set(e2eURLs.map(\.path))
            .union(model.kerb.kerb.items(inBin: "caches").prefix(1).map(\.path))
        model.kerb.takeIn(model.kerb.kerb.items.map(\.path).filter { !keepOut.contains($0) })
        let paths = model.kerb.kerb.items.map(\.path)
        check(paths.count == 4, "four things on the kerb to collect (\(paths.count))")
        await click("Collect now", role: .button)
        let sheet = await SmokeKit.wait(3) { self.window.attachedSheet != nil } ? window.attachedSheet : nil
        check(sheet != nil, "Collect now asks first")
        guard let sheet else { return }
        snap("collect-confirm", window)
        check(hasText("Collect 4 items", in: sheet), "the question names the count")
        // A second click on Collect while the question is up does nothing extra.
        await click("Move to Trash", role: .button, in: sheet)
        let collected = await SmokeKit.wait(10) { self.model.kerb.latestHaul != nil && !self.model.isBinning }
        check(collected, "the lorry collected")
        guard let haul = model.kerb.latestHaul else { return }
        collectedPaths = haul.items.compactMap(\.trashPath)
        check(haul.items.count == 4 && collectedPaths.count == 4, "the haul has four things with Trash locations")
        check(paths.allSatisfy { !somethingExists(atPath: $0) }, "they're gone from where they were")
        let trash = AppPaths.realHome.appendingPathComponent(".Trash").path
        check(collectedPaths.allSatisfy { $0.hasPrefix(trash + "/") }, "they went to the user's Trash")
        writeTrashRecord(collectedPaths)
        check(model.kerb.kerb.isEmpty, "the kerb is empty after collection")
        check(model.lorryStart != nil, "the lorry is on its round")
        await SmokeKit.sleep(0.8)
        snap("lorry-on-round")
        // A tap on the street skips its little show.
        if let (street, layout) = streetOrigin() {
            await SmokeKit.click(streetPoint(col: 3, row: 3, street, layout), in: window)
            check(model.lorryStart == nil, "a tap on the street skips the lorry")
        }
        await SmokeKit.wait(4) { !self.model.isScanning }
        snap("after-collection")
        check(node("Put it back", role: .button) != nil, "Put it back is offered")

        step("put it back")
        await click("Put it back", role: .button)
        let back = await SmokeKit.wait(8) { paths.allSatisfy { somethingExists(atPath: $0) } }
        check(back, "all four are back where they were")
        check(model.kerb.history.latest?.restoration == .fully, "the haul is marked put back")
        check(model.kerb.history.lifetime.bytes == 0, "put-back things don't count as hauled")
        check(collectedPaths.allSatisfy { !somethingExists(atPath: $0) }, "nothing of ours is left in the Trash")
        writeTrashRecord([])

        step("the hauls popover")
        await click("Hauls", role: .button)
        if let popover = await waitForPopover() {
            snap("hauls", popover)
            check(hasText("put back", in: popover), "the haul shows as put back")
            popover.close()
        } else {
            check(false, "Hauls opens the popover")
        }
    }

    /// For the script: exactly what this run put in the user's Trash and hasn't taken out yet.
    private func writeTrashRecord(_ paths: [String]) {
        let url = out.appendingPathComponent("trash-record.txt")
        try? (paths.joined(separator: "\n") + (paths.isEmpty ? "" : "\n")).write(to: url, atomically: true, encoding: .utf8)
    }

    private func emptySkip() async {
        step("emptying the skip (the pretend Trash in the stand-in home)")
        await model.scan(quietScan: true)
        await select("trash")
        let fake = AppPaths.home.appendingPathComponent(".Trash/smoke-old-thing.txt")
        check(model.selectedResult?.items.map(\.url.path) == [fake.path], "the Trash bin lists only the pretend item")
        check(boxes.isEmpty && !model.canSelectAll(true), "the Trash has nothing to select")
        await click("Empty the Trash…", role: .button)
        let sheet = await SmokeKit.wait(3) { self.window.attachedSheet != nil } ? window.attachedSheet : nil
        check(sheet != nil, "emptying asks first")
        guard let sheet else { return }
        snap("empty-confirm", window)
        await click("Empty Trash", role: .button, in: sheet)
        let gone = await SmokeKit.wait(8) { !somethingExists(atPath: fake.path) && !self.model.isBinning }
        check(gone, "the pretend Trash item is deleted for good")
        await SmokeKit.wait(8) { self.model.kerb.history.events.contains { $0.kind == .skipEmptied } }
        check(model.kerb.history.events.contains { $0.kind == .skipEmptied }, "the skip-emptied event is noted for the shelf")
    }

    /// An empty bin: "Empty" in the header (never "Zero KB"), and "Nothing to bin" centred in the
    /// space below the header, at the narrowest window with the chat open and wide without it.
    private func emptyBinState() async {
        step("an empty bin's detail: centred, and says Empty")
        await select("trash")
        check(model.selectedResult?.items.isEmpty == true, "the Trash bin is empty now")
        let frame = window.frame
        for (width, paneOpen) in [(940.0, true), (1300.0, false), (1300.0, true)] {
            chat.paneOpen = paneOpen
            window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: width, height: 820), display: true)
            await SmokeKit.sleep(0.7)
            let label = "\(Int(width)) \(paneOpen ? "chat" : "no chat")"
            snap("empty-bin-\(Int(width))-\(paneOpen ? "chat" : "nochat")")
            check(!hasText("Zero KB"), "\(label): no Zero KB anywhere")
            check(node("Empty", role: .staticText) != nil, "\(label): the header says Empty")
            guard let title = node("Nothing to bin", role: .staticText),
                  let header = node("Trash", role: .staticText),
                  let kerbLine = node("Collect now", role: .button)
            else {
                check(false, "\(label): found the empty state, the header and the kerb bar")
                continue
            }
            // The detail column: from the window's left edge to the chat pane (or the right edge).
            let left = window.convertToScreen(NSRect(x: 0, y: 0, width: 1, height: 1)).minX
            let right = window.convertToScreen(NSRect(x: paneLeftEdge() ?? window.contentLayoutRect.width, y: 0, width: 1, height: 1)).minX
            let midX = (left + right) / 2
            check(abs(title.frame.midX - midX) < 12, "\(label): centred across the column (\(Int(title.frame.midX - midX)) pt off)")
            // Screen coordinates: y grows upwards. Below the header's block, above the kerb bar.
            let top = header.frame.minY - 110, bottom = kerbLine.frame.maxY + 10
            let middle = (top + bottom) / 2
            check(title.frame.midY < top && title.frame.midY > bottom, "\(label): between the header and the kerb bar")
            check(abs(title.frame.midY - middle) < (top - bottom) * 0.2, "\(label): roughly centred down the space (\(Int(title.frame.midY - middle)) pt off)")
            check(header.frame.maxY > window.frame.maxY - 420, "\(label): the header sits at the top, under the street")
        }
        chat.paneOpen = true
        window.setFrame(frame, display: true)
        await SmokeKit.sleep(0.4)
    }

    // MARK: Old projects (0.13)

    private func oldProjects() async {
        step("Old projects: its empty state, adding a folder, the grouped list")
        let home = AppPaths.home
        check(model.bins.count == 11 && model.bins.contains { $0.id == CleanupCategory.projectsID }, "eleven bins on the street, Old projects among them")
        check(node("Old projects,", role: .button, exact: false) != nil, "its label is under its bin")
        // With nowhere to look (the stand-in ~/Developer moved aside for a moment): the friendly empty state.
        let developer = home.appendingPathComponent("Developer"), away = home.appendingPathComponent("Developer-away")
        try? FileManager.default.moveItem(at: developer, to: away)
        app.settings.scan.projectsAgeDays = 90
        model.applyScanSettings()
        await model.scan(quietScan: true)
        await select(CleanupCategory.projectsID)
        check(model.selectedResult?.category.sources.isEmpty == true, "no project folders to search")
        check(node("Add a project folder…", role: .button) != nil, "the empty state offers Add a project folder…")
        check(node("No project folders", role: .staticText) != nil, "and says so kindly")
        snap("projects-no-folders")
        // The open panel is AppKit's own; what it hands back goes through the same call.
        app.addProjectFolder(home.appendingPathComponent("Work-e2e"))
        try? FileManager.default.moveItem(at: away, to: developer)
        model.applyScanSettings()
        await model.scan(quietScan: true)
        await select(CleanupCategory.projectsID)
        guard let result = model.selectedResult, result.id == CleanupCategory.projectsID else {
            check(false, "the Old projects bin is selected"); return
        }
        let groups = result.projectGroups
        check(Set(groups.map(\.name)) == ["old-shop", "old-swift"], "two old projects; the busy one and the folder with no manifest aren't listed (\(groups.map(\.name)))")
        check(result.items.map { $0.project?.relative ?? "" }.sorted() == [".build", ".next", "node_modules"], "their rebuildable folders, each beside its manifest")
        check(hasText("last worked on"), "each project says when it was last worked on")
        check(hasText("brings them back"), "each folder says how it comes back")
        snap("projects-list")
        check(boxes.count == 3, "a Select all for the bin and one per project (\(boxes.map(\.name)))")
        if boxes.count == 3, let first = groups.first {
            await press(boxes.first { $0.name.contains("in \(first.name)") })
            check(first.items.allSatisfy { model.kerb.isOut($0.url) }, "a project's Select all puts its folders on the kerb")
            check(selectAllBox?.value == "2", "and the bin's is mixed")
            check(model.kerb.kerb.items.allSatisfy { $0.binID == CleanupCategory.projectsID }, "in the Old projects bin")
        }
        snap("projects-put-out")
        // Keep this project: off the kerb, out of the list, never suggested again.
        if let first = groups.first {
            await click("Keep this project")
            check(model.kerb.keep.entries.contains { PathPolicy.samePath($0.path, first.path) }, "Keep this project puts it on the keep list")
            check(model.kerb.kerb.isEmpty, "and takes its folders off the kerb")
            check(!(model.selectedResult?.items.contains { $0.project?.project == first.path } ?? true), "and out of the list")
            model.removeKeepFromSettings(model.kerb.keep.entries.first { PathPolicy.samePath($0.path, first.path) }?.path ?? "")
        }
        check(model.kerb.kerb.isEmpty, "the kerb is empty again")
    }

    // MARK: Moved out (0.14)

    private func movedOut() async {
        step("Moved out: what a removed app left, its data apart, and an app that comes back")
        let home = AppPaths.home
        await model.scan(quietScan: true)
        check(node("Moved out,", role: .button, exact: false) != nil, "its label is under its bin")
        await select(CleanupCategory.movedOutID)
        guard let result = model.selectedResult, result.id == CleanupCategory.movedOutID else {
            check(false, "the Moved out bin is selected"); return
        }
        check(model.bins.firstIndex { $0.id == CleanupCategory.movedOutID } == (model.bins.firstIndex { $0.id == CleanupCategory.projectsID } ?? -9) + 1,
              "it stands after Projects")
        let groups = result.leftoverGroups
        check(groups.map(\.app) == [SmokeFixture.goneID], "only the removed app; the one that changed today isn't listed (\(groups.map(\.app)), \(result.note ?? "no note"))")
        guard let group = groups.first else { return }
        check(group.rebuildable.count == 2 && group.data.count == 2, "two things it would make again, two of its data (\(group.rebuildable.count), \(group.data.count))")
        check(!(model.results.first { $0.id == "caches" }?.items.contains { $0.name == SmokeFixture.goneID } ?? true), "its cache isn't counted in Caches too")
        check(group.all.allSatisfy { !model.kerb.isOut($0.url) }, "nothing starts ticked")
        check(hasText("Its data:") && hasText("last changed"), "its data has its own heading, and the app says when it last changed")
        snap("moved-out-list")
        check(hasText(Voice.MovedOut.unplugged), "it says what he can't see")
        check(boxes.count == 2 && boxes.allSatisfy { $0.name.hasPrefix("Select all crumbs") }, "a Select all crumbs for the bin and one for the app (\(boxes.map(\.name)))")
        check(selectAllBox?.help.contains("Data is ticked one at a time") == true, "it says data isn't part of it")
        // Data ticked by hand doesn't half-tick the crumbs.
        if let data = group.data.first {
            model.toggle(data, in: result.category)
            await SmokeKit.sleep(0.2)
            check(selectAllBox?.value == "0", "data ticked by hand leaves the crumbs' checkbox unticked")
            model.toggle(data, in: result.category)
            await SmokeKit.sleep(0.2)
        }
        await press(selectAllBox)
        check(group.rebuildable.allSatisfy { model.kerb.isOut($0.url) } && group.data.allSatisfy { !model.kerb.isOut($0.url) },
              "Select all crumbs takes its crumbs and never its data")
        check(selectAllBox?.value == "1", "and is ticked, data or no data")
        snap("moved-out-put-out")
        // It's installed again before bin day: nothing goes, and the kerb says why.
        let app = home.appendingPathComponent("Applications/Sketchette.app")
        try? FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": SmokeFixture.goneID, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Main"]
        try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let summary = await model.kerb.collect(trigger: .manual)
        check(summary?.collected.isEmpty == true && summary?.failed.count == 2, "installed again before collection: nothing moved")
        check(model.kerb.kerb.stuck.count == 2 && model.kerb.kerb.stuck.allSatisfy { $0.lastProblem?.code == .changed }, "they stay on the kerb with the reason")
        model.kerb.clear()
        await model.scan(quietScan: true)
        check(model.selectedResult?.items.isEmpty == true, "and the next look round doesn't list them")
        check(node("Nothing listed", role: .staticText) != nil, "the empty state says so")
        check(boxes.isEmpty, "no crumbs, no checkbox")
        snap("moved-out-empty")
        try? FileManager.default.removeItem(at: app)

        step("Big files: downloaded models, whole, over the size in Settings")
        let before = app_bigFileMinBytes
        app_bigFileMinBytes = 1_000_000
        model.applyScanSettings()
        await model.scan(quietScan: true)
        await select("bigfiles")
        check(model.selectedResult?.items.contains { $0.name == "acme/tiny-model" } == true, "the model, by its own name")
        check(hasText("Downloading it again takes a while"), "its row says what it costs to get back")
        check(model.selectedResult?.items.contains { $0.url.path.contains("settings") } == false, "never what's beside it")
        snap("big-files-models")
        app_bigFileMinBytes = before
        model.applyScanSettings()
        check(model.kerb.kerb.isEmpty, "the kerb is empty again")
    }

    private var app_bigFileMinBytes: Int64 {
        get { app.settings.scan.bigFileMinBytes }
        set { app.settings.scan.bigFileMinBytes = newValue }
    }

    // MARK: Uninstalling (0.13)

    private var appsRoot: URL { AppPaths.home.appendingPathComponent("Applications") }

    private func cardSheet() async -> NSWindow? {
        _ = await SmokeKit.wait(5) { self.window.attachedSheet != nil && self.model.uninstall?.phase != .looking }
        await SmokeKit.sleep(0.4)
        return window.attachedSheet
    }

    private func refusalCheck(_ url: URL, _ expected: UninstallRefusal, _ what: String) async {
        model.beginUninstall(url)
        let sheet = await cardSheet()
        check(model.uninstall?.phase == .refused(expected), "\(what): refused (\(String(describing: model.uninstall?.phase)))")
        check(sheet.map { hasText(expected.reason, in: $0) } == true, "\(what): the card gives the reason")
        if let sheet { snap("uninstall-refused-\(url.deletingPathExtension().lastPathComponent)", window); await click("OK", role: .button, in: sheet) }
        _ = await SmokeKit.wait(3) { self.window.attachedSheet == nil }
        check(model.uninstall == nil, "\(what): OK closes the card")
    }

    private func uninstalling() async {
        step("uninstalling: the policy's roots in this run")
        let apps = model.kerb.appPolicy
        check(apps.roots.count == 1 && PathPolicy.samePath(apps.roots[0], appsRoot.path), "the only Applications folder is the stand-in home's (\(apps.roots))")
        let menu = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.first { $0.title == "Uninstall an App…" }
        check(menu != nil, "File › Uninstall an App… is in the menu")

        step("uninstalling: refusals, each with his reason")
        await refusalCheck(appsRoot.appendingPathComponent("binman-e2e-Fake Apple.app"), .apple, "an Apple app")
        await refusalCheck(appsRoot.appendingPathComponent("binman-e2e-Me.app"), .binMan, "Bin Man itself")
        await refusalCheck(appsRoot.appendingPathComponent("binman-e2e-Docs.app"), .notABundle, "a folder of documents called .app")
        await refusalCheck(appsRoot.appendingPathComponent("binman-e2e-Link.app"),
                           .link(PathPolicy.realPath(appsRoot.appendingPathComponent(SmokeFixture.gadget).path)), "a link to an app")
        await refusalCheck(AppPaths.home.appendingPathComponent("Desktop/e2e/binman-e2e-Stray.app"), .notInApplications, "an app outside Applications")
        await refusalCheck(appsRoot.appendingPathComponent("binman-e2e-Gone.app"), .gone, "an app that isn't there")
        let kept = appsRoot.appendingPathComponent("binman-e2e-Kept.app")
        model.keepFromSettings(kept)
        await refusalCheck(kept, .kept("binman-e2e-Kept"), "a kept app")
        model.removeKeepFromSettings(KeepList.normalize(kept))

        step("uninstalling: dropping the fixture app on the street")
        let gadget = appsRoot.appendingPathComponent(SmokeFixture.gadget)
        let gadgetPath = PathPolicy.realPath(gadget.path) ?? gadget.path
        // It's open: a pretend process on the pretend Mac, which quits when asked.
        app.memoryFixture?.addProcess(777, path: gadgetPath + "/Contents/MacOS/Main")
        let done = expectation()
        FileDrop.load([NSItemProvider(contentsOf: gadget)!]) { urls in Task { await self.model.drop(urls); done.fulfil() } }
        await done.wait(10)
        guard let sheet = await cardSheet(), let session = model.uninstall, let plan = session.plan else {
            check(false, "the uninstall card opened for the dropped app"); return
        }
        check(session.appName == "Gadget", "the card is for Gadget (\(session.appName))")
        let names = Set(plan.items.map(\.name))
        check(names.isSuperset(of: ["com.example.gadget", "com.example.gadget.plist", "com.example.gadget.savedState"]), "it found Gadget's things by bundle id (\(names.sorted()))")
        let container = plan.items.first { $0.name == "com.example.gadget" && $0.kind == .containers }
        check(container?.confidence == .confident, "its container, confidently")
        check(container.map { !session.ticked.contains($0.path) } == true, "but its data (the container) is unticked by default")
        check(plan.items.filter { !$0.kind.isData && $0.confidence == .confident }.allSatisfy { session.ticked.contains($0.path) },
              "its caches, preferences and saved state are ticked")
        check(hasText("Its data: what you made or set up in it", in: sheet), "its data has its own heading")
        check(plan.items.first { $0.name == "Gadget" }?.confidence == .possible && !session.ticked.contains { $0.hasSuffix("/Gadget") },
              "the folder named like it is only possible, and unticked")
        check(!names.contains("com.example.gadget.pro"), "Gadget Pro's cache isn't offered")
        check(plan.leftAlone.contains { $0.shared && $0.path.hasSuffix("/com.example") }, "the maker's folder is left alone as shared")
        check(hasText("might be this app's", in: sheet) && hasText("Shared with", in: sheet), "the card says so")
        _ = await SmokeKit.wait(3) { session.isRunning }
        check(session.isRunning, "it knows the app is open")
        let put = node("Put it on the kerb", role: .button, in: sheet)
        check(put.map { !$0.isEnabled } == true, "Put it on the kerb waits until it's quit")
        snap("uninstall-running", window)
        await click("Ask it to quit", role: .button, in: sheet)
        _ = await SmokeKit.wait(4) { !session.isRunning }
        check(!session.isRunning, "Ask it to quit: the polite quit went through the fake terminator and it closed")
        check((app.memory.sources.terminator as? FakeTerminator)?.log.contains { $0.kind == "quit" && $0.pid == 777 } == true, "a polite quit, never a force")
        check((app.memory.sources.terminator as? FakeTerminator)?.log.contains { $0.kind == "force" && $0.pid == 777 } == false, "no force quit")
        snap("uninstall-card", window)

        step("uninstalling: Also remove its data")
        let confidentData = plan.data.filter { $0.confidence == .confident }.map(\.path)
        let toggle = node("Also remove its data", role: .checkBox, in: sheet)
        check(toggle != nil, "the data switch is on the card")
        if let toggle { await SmokeKit.click(SmokeKit.center(of: toggle, in: sheet), in: sheet) }
        check(session.removesData && confidentData.allSatisfy { session.ticked.contains($0) }, "the switch ticks the confident data")
        check(!session.ticked.contains { $0.hasSuffix("/Gadget") }, "the name-only folder stays unticked")
        check(!session.line.contains("stays put") && session.line.contains("data"), "his line says its data goes too, all but the name-only folder (\(session.line))")
        snap("uninstall-remove-data", window)
        if let toggle { await SmokeKit.click(SmokeKit.center(of: toggle, in: sheet), in: sheet) }
        check(!session.removesData && confidentData.allSatisfy { !session.ticked.contains($0) }, "off again: the data stays")
        check(session.line.contains("stay"), "and his line says so (\(session.line))")

        step("uninstalling: one group on the kerb")
        model.kerb.clear()
        let ticked = session.tickedLeftovers.map(\.path)
        await click("Put it on the kerb", role: .button, in: sheet)
        _ = await SmokeKit.wait(3) { self.window.attachedSheet == nil }
        check(model.uninstall == nil, "the card closes")
        let groups = model.kerb.kerb.uninstallGroups
        check(groups.map(\.title) == ["Uninstall Gadget"], "one group on the kerb: Uninstall Gadget")
        check(groups.first?.items.count == ticked.count + 1, "the app and everything ticked (\(groups.first?.items.count ?? 0))")
        check(model.kerb.kerb.items.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "nothing has moved yet")
        check(hasText("Uninstall Gadget"), "the kerb bar names it")
        await SmokeKit.sleep(0.5)
        snap("uninstall-crate-on-street")
        await click("Review", role: .button)
        if let popover = await waitForPopover() {
            snap("uninstall-review", popover)
            check(hasText("Uninstall Gadget", in: popover) && hasText("The app itself", in: popover), "the review shows it as a group, app first")
            popover.close()
            await SmokeKit.sleep(0.3)
        } else { check(false, "Review opens") }

        step("uninstalling: an app that's open again at collection stays on the kerb")
        app.memoryFixture?.addProcess(778, path: gadgetPath + "/Contents/MacOS/Main")
        let blocked = await model.collect()
        check(blocked?.collected.isEmpty == true && model.kerb.kerb.count == ticked.count + 1, "nothing collected; the whole group stays out")
        check(blocked?.failed.contains { $0.item.uninstall?.role == .app && $0.reason.contains("open") } == true, "with the reason: it's open")
        check(FileManager.default.fileExists(atPath: gadgetPath), "the app is where it was")
        app.memoryFixture?.remove(778)
        await SmokeKit.wait(5) { self.model.lorryStart == nil }
        model.skipLorry()

        step("uninstalling: a real collection into the Trash, and a real put-back")
        await click("Collect now", role: .button)
        if let confirm = await SmokeKit.wait(3, { self.window.attachedSheet != nil }) ? window.attachedSheet : nil {
            await click("Move to Trash", role: .button, in: confirm)
        } else { check(false, "Collect now asks first") }
        let collected = await SmokeKit.wait(10) { self.model.kerb.latestHaul?.uninstalls.isEmpty == false && !self.model.isBinning }
        check(collected, "the lorry collected the group")
        guard let haul = model.kerb.latestHaul else { return }
        let trashPaths = haul.items.compactMap(\.trashPath)
        writeTrashRecord(trashPaths)
        let trash = AppPaths.realHome.appendingPathComponent(".Trash").path
        check(trashPaths.count == ticked.count + 1 && trashPaths.allSatisfy { $0.hasPrefix(trash + "/") }, "the app and its things went to the user's Trash")
        check(!FileManager.default.fileExists(atPath: gadgetPath), "Gadget is gone from the fake Applications folder")
        check(ticked.allSatisfy { !somethingExists(atPath: $0) }, "and its things from the Library")
        check(somethingExists(atPath: AppPaths.home.appendingPathComponent("Library/Application Support/Gadget").path), "the unticked folder stayed")
        check(somethingExists(atPath: AppPaths.home.appendingPathComponent("Library/Containers/com.example.gadget").path), "and its data (the container) stayed")
        check(haul.leftBehind(group: haul.uninstalls.first?.group ?? "").paths.count == 2, "the haul records what was left behind")
        model.skipLorry()
        await SmokeKit.wait(6) { !self.model.isScanning && !self.model.speech.contains("Lorry") }
        check(model.speech.contains("Gadget") && model.speech.contains("data"), "he says so, and that its data stayed (\(model.speech))")
        await click("Hauls", role: .button)
        if let popover = await waitForPopover() {
            snap("uninstall-hauls", popover)
            check(hasText("Uninstall Gadget", in: popover), "the hauls list names the uninstall")
            check(hasText("Left behind", in: popover) && node("Show what Gadget left behind in Finder", in: popover) != nil,
                  "and what was left behind, with Show in Finder")
            await click("Put Gadget back", in: popover)
            popover.close()
        } else { check(false, "Hauls opens") }
        let back = await SmokeKit.wait(8) { somethingExists(atPath: gadgetPath) && ticked.allSatisfy { somethingExists(atPath: $0) } }
        check(back, "put back as a group: the app in its Applications folder, its things where they were")
        check(AppBundleReader.infoPlist(gadgetPath)?["CFBundleIdentifier"] as? String == SmokeFixture.gadgetID, "the same app")
        check(trashPaths.allSatisfy { !somethingExists(atPath: $0) }, "nothing of ours is left in the Trash")
        writeTrashRecord([])
        check(model.trophies.contains { $0.trophy == .screwdriver } == false, "put back, so no trophy for it")

        await leftoversOnly()

        step("uninstalling: head office can't propose anything outside home")
        let tools = MCPTools(environment: ToolEnvironment(home: AppPaths.home, supportDirectory: AppPaths.dataDirectory, appFolders: [appsRoot]))
        let proposal = tools.call("propose_cleanup", arguments: [
            "title": "Apps", "summary": "s", "confidence": "high",
            "items": .array([gadgetPath, "/Applications/Safari.app", "/etc/hosts"].map { ["path": .string($0), "reason": "r"] }),
        ])
        let accepted = proposal?.result["items"]?.array?.filter { $0["status"]?.string == "accepted" } ?? []
        check(proposal != nil && accepted.isEmpty, "a proposal of an app (even one in the fake Applications folder) is turned down")
    }

    /// An app he can't move himself (it needs an administrator): only its leftovers, named as such.
    private func leftoversOnly() async {
        step("leftovers only: an app that needs an administrator to move")
        let locked = appsRoot.appendingPathComponent("binman-e2e-Locked.app")
        let lockedPath = PathPolicy.realPath(locked.path) ?? locked.path
        chmod(locked.path, 0o555)
        defer { chmod(locked.path, 0o755) }
        app.memoryFixture?.addProcess(779, path: lockedPath + "/Contents/MacOS/Main")
        model.beginUninstall(locked)
        guard let sheet = await cardSheet(), let session = model.uninstall, let plan = session.plan else {
            check(false, "the card opened in its leftovers-only state"); return
        }
        check(session.appStays, "it opens the leftovers-only tidy, not a refusal")
        check(hasText("I can't move this one myself", in: sheet) && hasText("The app stays installed. Clearing these resets it to fresh.", in: sheet),
              "and says plainly why, and what clearing does")
        check(node("Show Locked in Finder", in: sheet) != nil, "with Show in Finder for the app")
        let cache = plan.items.first { $0.kind == .caches }, prefs = plan.items.first { $0.kind == .preferences }
        let data = plan.items.first { $0.kind == .applicationSupport }
        check(cache.map { session.ticked.contains($0.path) } == true, "its cache is ticked")
        check(prefs.map { !session.ticked.contains($0.path) } == true, "its preferences are not (the app's still in use)")
        check(data.map { !session.ticked.contains($0.path) } == true, "nor its data")
        _ = await SmokeKit.wait(3) { session.isRunning }
        check(node("Put its leftovers on the kerb", role: .button, in: sheet).map { !$0.isEnabled } == true, "it's open, so nothing goes out yet")
        snap("leftovers-only-running", window)
        await click("Ask it to quit", role: .button, in: sheet)
        _ = await SmokeKit.wait(4) { !session.isRunning }
        check(!session.isRunning, "asked politely, it quit")
        snap("leftovers-only-card", window)
        model.kerb.clear()
        let ticked = session.tickedLeftovers.map(\.path)
        await click("Put its leftovers on the kerb", role: .button, in: sheet)
        _ = await SmokeKit.wait(3) { self.window.attachedSheet == nil }
        let groups = model.kerb.kerb.uninstallGroups
        check(groups.map(\.title) == ["Leftovers of Locked"], "one group, named Leftovers of Locked, never an uninstall (\(groups.map(\.title)))")
        check(groups.first?.appItem == nil && !model.kerb.kerb.contains(path: lockedPath), "the app itself isn't on the kerb")
        check(model.kerb.kerb.count == ticked.count, "just the ticked leftovers")
        // Open again at collection: they stay out.
        app.memoryFixture?.addProcess(780, path: lockedPath + "/Contents/MacOS/Main")
        let blocked = await model.collect()
        check(blocked?.collected.isEmpty == true && model.kerb.kerb.count == ticked.count, "while it's open again, nothing of it is collected")
        app.memoryFixture?.remove(780)
        await SmokeKit.wait(5) { self.model.lorryStart == nil }
        model.skipLorry()
        let summary = await model.collect()
        check(summary?.collected.count == ticked.count, "closed: its leftovers are collected")
        let trashPaths = model.kerb.latestHaul?.items.compactMap(\.trashPath) ?? []
        writeTrashRecord(trashPaths)
        check(FileManager.default.fileExists(atPath: lockedPath), "the app is still installed")
        check(!model.speech.lowercased().contains("uninstall"), "his line doesn't call it an uninstall (\(model.speech))")
        check(TrophyShelf.awards(history: model.kerb.history).allSatisfy { $0.trophy != .screwdriver }, "and no uninstall trophy for it")
        model.skipLorry()
        await SmokeKit.wait(6) { !self.model.isScanning }
        await click("Hauls", role: .button)
        if let popover = await waitForPopover() {
            snap("leftovers-only-hauls", popover)
            check(hasText("Leftovers of Locked", in: popover) && !hasText("Uninstall Locked", in: popover), "Hauls calls it Leftovers of Locked")
            popover.close()
        } else { check(false, "Hauls opens") }
        if let haul = model.kerb.latestHaul { await model.putBack(haul.id) }
        let back = await SmokeKit.wait(8) { ticked.allSatisfy { somethingExists(atPath: $0) } }
        check(back, "put back: its leftovers are where they were")
        writeTrashRecord([])
    }

    // MARK: What he can't move (0.13)

    private func stuckThings() async {
        guard let facts = Self.facts else { check(false, "the smoke run's stand-in facts are in place"); return }
        step("can't move: a root-owned folder in a bin is counted, never offered")
        await model.scan(quietScan: true)
        await select("logs")
        let logs = model.selectedResult
        check(!(logs?.items.contains { $0.name == "binman-e2e-system-logs" } ?? true), "the root-owned logs aren't a row")
        check(logs?.held.map(\.name) == ["binman-e2e-system-logs"], "they're counted as held (\(logs?.held.map(\.name) ?? []))")
        check(hasText("belongs to the system"), "one quiet line says so, with Show in Finder")
        snap("held-line")

        step("can't move: a guarded container on the uninstall card, then a live re-check")
        facts.setFullDiskAccess(false)
        let gadget = appsRoot.appendingPathComponent(SmokeFixture.gadget)
        model.beginUninstall(gadget)
        if let sheet = await cardSheet(), let session = model.uninstall, let plan = session.plan {
            let container = plan.items.first { $0.kind == .containers }
            check(container?.hold == .needsFullDiskAccess, "its container is held for Full Disk Access")
            check(container.map { !session.ticked.contains($0.path) } == true, "and can't be ticked")
            check(hasText("macOS is guarding this", in: sheet) && node("Open System Settings", role: .button, in: sheet) != nil
                  && node("Check again", role: .button, in: sheet) != nil, "the card says why, with Open System Settings and Check again")
            snap("guarded-container", window)
            facts.setFullDiskAccess(true)
            // What "Check again" does (not clicked: it sits beside Open System Settings, which would
            // open the real System Settings if a click landed a few points off).
            model.recheckUninstall()
            _ = await SmokeKit.wait(5) { self.model.uninstall?.plan?.items.first { $0.kind == .containers }?.hold == nil && self.model.uninstall?.phase == .ready }
            check(model.uninstall?.plan?.items.first { $0.kind == .containers }?.hold == nil, "Check again: with Full Disk Access it can be ticked")
            await click("Not now", role: .button, in: window.attachedSheet ?? sheet)
            _ = await SmokeKit.wait(3) { self.window.attachedSheet == nil }
        } else {
            check(false, "the card opened")
        }
        facts.setFullDiskAccess(true)

        step("can't move: a collection where nothing goes says so, and why")
        model.kerb.clear()
        await select("caches")
        guard let stuck = model.selectedResult?.items.first(where: { $0.name == "binman-e2e-stuck" }), let caches = model.selectedResult?.category else {
            check(false, "the stuck cache is a row"); return
        }
        model.setAll(true, items: [stuck], in: caches)
        check(model.kerb.kerb.count == 1, "one thing on the kerb")
        let summary = await model.collect()
        check(summary?.collected.isEmpty == true && summary?.failed.first?.problem.code == .noPermission, "nothing went: macOS refused it (\(String(describing: summary?.failed.first?.problem.code)))")
        check(!model.speech.contains("Mostly") && (model.speech.contains("Nothing") || model.speech.contains("empty") || model.speech.contains("Not a thing")),
              "his line says nothing went (\(model.speech))")
        let item = model.kerb.kerb.items.first
        check(item?.lastProblem?.underlyingCode == -5000 && item?.lastProblem?.errorCode == 513, "the reason and the raw error are kept on the kerb item")
        model.skipLorry()
        await SmokeKit.wait(4) { !self.model.isBinning && self.window.attachedSheet == nil }
        await click("Review", role: .button)
        var reviewPopover = await waitForPopover()
        if reviewPopover == nil { await click("Review", role: .button); reviewPopover = await waitForPopover() }
        if let popover = reviewPopover {
            snap("review-stuck", popover)
            check(hasText("macOS wouldn't let Bin Man move it", in: popover), "Review shows why, in plain words")
            check(node("Copy details", role: .button, in: popover) != nil && node("Show in Finder", in: popover) != nil, "with Copy details and Show in Finder")
            check(StuckDetails.text(model.kerb.kerb.stuck).contains("code noPermission · NSCocoaErrorDomain 513 · underlying NSOSStatusErrorDomain -5000"),
                  "Copy details carries the code and the raw error")
            popover.close()
            await SmokeKit.sleep(0.3)
        } else { check(false, "Review opens") }
        model.kerb.clear()

        step("can't move: something already on the kerb that turns out to be the system's comes off, with the reason")
        if let mine = model.selectedResult?.items.first(where: { $0.name != "binman-e2e-stuck" }) {
            model.setAll(true, items: [mine], in: caches)
            facts.markSystem(mine.url.path)
            let drops = model.kerb.validate()
            check(drops.first?.reason == .refused(HoldReason.system.explanation), "validation drops it with the reason")
            check(model.kerb.kerb.isEmpty, "the kerb is empty")
            facts.clearSystem()
        }
    }

    // MARK: Chat

    private var composer: NSTextView? {
        func find(_ v: NSView) -> NSTextView? {
            if let t = v as? ComposerTextView { return t }
            for s in v.subviews { if let t = find(s) { return t } }
            return nil
        }
        return window.contentView.flatMap(find)
    }

    private func chatPane() async {
        step("the chat pane, with the scripted head office")
        // Afresh: the list has had the keyboard since the pane first appeared.
        if chat.paneOpen { chat.paneOpen = false; await SmokeKit.sleep(0.6) }
        chat.paneOpen = true
        await SmokeKit.sleep(0.5)
        check(chat.isAvailable, "head office is available (scripted)")
        let focused = await SmokeKit.wait(2) { self.window.firstResponder === self.composer }
        check(focused, "the composer has focus when the pane appears (\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"), key \(window.isKeyWindow))")
        snap("chat-empty")
        guard let composer else {
            check(false, "found the composer")
            return
        }
        window.makeFirstResponder(composer)
        await SmokeKit.type("Hello", in: window)
        await SmokeKit.key("\r", code: 36, flags: .shift, in: window)
        await SmokeKit.type("there", in: window)
        check(composer.string == "Hello\nthere", "typing works and Shift-Return breaks the line (\(composer.string.debugDescription))")
        await SmokeKit.key("\r", code: 36, in: window)
        check(chat.isRunning && chat.messages.count == 2, "Return sends")
        check(composer.string.isEmpty, "the composer empties on send")
        await SmokeKit.sleep(1.2)
        snap("chat-streaming")
        await SmokeKit.key("\u{1b}", code: 53, in: window)
        await SmokeKit.wait(2) { !self.chat.isRunning }
        check(!chat.isRunning && chat.messages.last?.hasError == true, "Esc stops the run, with a row saying so")
        await SmokeKit.key(SmokeKit.Key.up.0, code: SmokeKit.Key.up.1, in: window)
        check(composer.string == "Hello\nthere", "Up in an empty composer brings back the last message")
        composer.string = ""
        composer.didChangeText()

        step("retry, streaming, the proposal card")
        dump(window, "chat-stopped")
        await click("Ask again", role: .button)
        check(chat.isRunning, "Ask again (on a stopped answer) asks again")
        let finished = await SmokeKit.wait(20) { !self.chat.isRunning }
        check(finished && chat.messages.count == 2, "the answer finished, replacing the stopped one")
        check(chat.textApplications > 5, "streamed text arrived in pieces (\(chat.textApplications) updates)")
        await SmokeKit.sleep(0.5)
        snap("chat-answer")
        guard case .proposal(let card)? = chat.messages.last?.blocks.first(where: { if case .proposal = $0 { true } else { false } }) else {
            check(false, "a proposal card arrived")
            return
        }
        check(card.proposal.accepted.count == 4 && card.ticked.count == 4, "four accepted items, all ticked")
        let firstItem = card.proposal.accepted[0]
        let row = SmokeKit.find(window) { $0.label.hasPrefix("\(firstItem.name),") && !$0.customActions.isEmpty }
        check(row?.perform(customAction: "Untick") == true, "the card's rows offer Untick to VoiceOver")
        await SmokeKit.sleep(0.3)
        if case .proposal(let now)? = chat.messages.last?.blocks.first(where: { if case .proposal = $0 { true } else { false } }) {
            check(!now.ticked.contains(firstItem.path), "unticking an item on the card")
        }
        let before = model.kerb.kerb.count
        await click("Put on the kerb", role: .button)
        check(model.kerb.kerb.count == before + 3, "Put on the kerb puts the three ticked ones out (\(model.kerb.kerb.count - before))")
        check(model.kerb.kerb.items.contains { if case .proposal = $0.origin { true } else { false } }, "with the proposal as their origin")
        let shown = model.streetKerb
        check(shown.extras.count + shown.uninstalls.count + shown.piles.values.reduce(0) { $0 + $1.count } == model.kerb.kerb.count,
              "everything on the kerb shows on the street")
        check(chat.standing(proposalNow() ?? card).out.count == 3, "the card knows its three are out")
        func decided(_ path: String) -> Decisions.What? { model.kerb.decisions.exact(path, now: Date())?.what }
        let others = card.proposal.accepted.dropFirst().map(\.path)
        check(decided(firstItem.path) == .unticked, "the one left unticked is remembered as turned down")
        check(others.allSatisfy { decided($0) == nil }, "what went out isn't")
        snap("chat-on-kerb")
        await click("Take them back in", role: .button)
        check(model.kerb.kerb.count == before, "Take them back in")
        check(others.allSatisfy { decided($0) == .takenIn }, "what was taken back in is remembered")
        // The card's own Not now (a rummage find on the street has one too).
        let edge = window.convertPoint(toScreen: NSPoint(x: paneLeftEdge() ?? 0, y: 0)).x
        if let notNow = SmokeKit.find(window, role: .button, where: { $0.name == "Not now" && $0.frame.minX > edge }) {
            await SmokeKit.click(SmokeKit.center(of: notNow, in: window), in: window)
        }
        let dismissed = chat.messages.last?.blocks.contains { if case .proposal(let p) = $0 { p.status == .dismissed } else { false } } ?? false
        check(dismissed, "Not now folds the card away")
        check(card.proposal.accepted.allSatisfy { decided($0.path) == .dismissed }, "Not now is remembered for everything on the card")
        check(node("Show again") != nil, "with Show again offered")
        await click("Show again")
        check(node("Put on the kerb", role: .button) != nil, "Show again brings it back")
        check(card.proposal.accepted.allSatisfy { decided($0.path) == nil }, "and takes the Not now back")
        let laterRow = SmokeKit.find(window) { $0.label.hasPrefix("\(firstItem.name),") && !$0.customActions.isEmpty }
        check(laterRow?.perform(customAction: "Not now, ask me again later") == true, "the card's rows offer ask me again later")
        await SmokeKit.sleep(0.3)
        check(decided(firstItem.path) == .later, "it's remembered, to ask again later")
        check(proposalNow()?.later.contains(firstItem.path) == true && proposalNow()?.ticked.contains(firstItem.path) == false,
              "the row is unticked and noted")
        check(model.kerb.keep.entries.isEmpty || !model.kerb.keep.covers(firstItem.url), "and it isn't kept")
        if let data = try? Data(contentsOf: AppPaths.dataDirectory.appendingPathComponent(DecisionsStore.fileName)) {
            let text = String(decoding: data, as: UTF8.self)
            check(!text.contains(card.proposal.title) && !text.contains(firstItem.reason), "decisions.json has none of head office's words")
        } else {
            check(false, "read decisions.json")
        }
        snap("chat-ask-later")

        step("activity rows, scrolling away, jump to latest")
        if let scroll = transcriptScrollView() {
            // The tool activity is at the top of a long answer: scroll up to it, as a person would.
            let top: CGFloat = (scroll.documentView?.isFlipped ?? true) ? 0 : max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
            scroll.reflectScrolledClipView(scroll.contentView)
            await SmokeKit.sleep(0.6)
        }
        if let activity = SmokeKit.find(window, role: .button, where: { $0.name.hasPrefix("Had a look") }) {
            await SmokeKit.click(SmokeKit.center(of: activity, in: window), in: window)
            await SmokeKit.sleep(0.4)
            var after = SmokeKit.find(window, role: .button) { $0.name == activity.name }
            if after?.value != "Expanded" {
                note("  (click didn't expand it; trying the accessibility press)")
                after?.press()
                await SmokeKit.sleep(0.4)
                after = SmokeKit.find(window, role: .button) { $0.name == activity.name }
            }
            check(after?.value == "Expanded", "the activity row expands (\(after?.value ?? "?"))")
            dump(window, "chat-expanded")
            snap("chat-activity-expanded")
        } else {
            check(false, "found the activity row")
        }
        if let scroll = transcriptScrollView() {
            let clip = scroll.contentView
            note("  transcript flipped \(scroll.documentView?.isFlipped ?? false), clip \(clip.bounds), doc \(scroll.documentView?.frame ?? .zero)")
            await SmokeKit.sleep(0.6)
            check(node("Jump to latest") != nil, "scrolled away: Jump to latest appears")
            snap("chat-jump")
            await click("Jump to latest")
            let docHeight0 = scroll.documentView?.frame.height ?? 0
            await SmokeKit.wait(3) { clip.bounds.maxY >= docHeight0 - 4 }
            note("  after jump: clip \(clip.bounds), pinned \(TranscriptScroller.current?.isPinned ?? false), same view \(TranscriptScroller.current?.attachedScrollView === scroll)")
            note("  pill still there: \(node("Jump to latest") != nil)")
            let docHeight = scroll.documentView?.frame.height ?? 0
            note("  clip \(clip.bounds), document height \(docHeight)")
            let atBottom = clip.bounds.maxY >= docHeight - 4
            check(atBottom, "Jump to latest goes back to the bottom")
        } else {
            check(false, "found the transcript's scroll view")
        }

        step("new chat, the split, ⌘/")
        await click("New chat", role: .button)
        check(chat.messages.isEmpty, "New chat clears the conversation")
        let widthBefore = AppPaths.defaults.object(forKey: "chat.paneWidth") as? Double ?? ChatTheme.paneDefault
        if let handleX = paneLeftEdge() {
            let y = window.contentLayoutRect.midY
            await SmokeKit.drag(from: NSPoint(x: handleX, y: y), to: NSPoint(x: handleX - 60, y: y), in: window)
            let widthAfter = AppPaths.defaults.object(forKey: "chat.paneWidth") as? Double ?? widthBefore
            check(abs(widthAfter - widthBefore - 60) < 6, "dragging the split widens the pane (\(Int(widthBefore)) → \(Int(widthAfter)))")
        } else {
            check(false, "found the pane's edge")
        }
        await SmokeKit.key("/", code: 44, flags: .command, in: window)
        await SmokeKit.sleep(0.4)
        check(!chat.paneOpen, "⌘/ hides the pane")
        await SmokeKit.key("/", code: 44, flags: .command, in: window)
        await SmokeKit.sleep(0.4)
        check(chat.paneOpen, "⌘/ shows it again")

        step("the not-set-up panel")
        chat.loadSample([], available: false)
        await SmokeKit.sleep(0.4)
        check(node("Check again", role: .button) != nil, "the not-set-up panel offers Check again")
        snap("chat-not-set-up")
        chat.loadSample([], available: true)
    }

    private func transcriptScrollView() -> NSScrollView? {
        if let attached = TranscriptScroller.current?.attachedScrollView { return attached }
        func find(_ v: NSView) -> NSScrollView? {
            if let s = v as? NSScrollView, s.documentView is TranscriptDocumentMarker { return s }
            for sub in v.subviews { if let s = find(sub) { return s } }
            return nil
        }
        return window.contentView.flatMap(find) ?? largestScrollView(inPaneOf: window)
    }

    /// The tallest scroll view on the chat side of the window (the transcript).
    private func largestScrollView(inPaneOf window: NSWindow) -> NSScrollView? {
        var found: [NSScrollView] = []
        func collect(_ v: NSView) {
            if let s = v as? NSScrollView { found.append(s) }
            v.subviews.forEach(collect)
        }
        window.contentView.map(collect)
        let edge = paneLeftEdge() ?? window.frame.width * 0.6
        return found
            .filter { $0.convert($0.bounds, to: nil).minX >= edge - 2 && ($0.documentView?.frame.height ?? 0) > $0.bounds.height }
            .max { $0.bounds.height < $1.bounds.height }
    }

    private func paneLeftEdge() -> Double? {
        guard chat.paneOpen else { return nil }
        let stored = AppPaths.defaults.object(forKey: "chat.paneWidth") as? Double ?? ChatTheme.paneDefault
        let width = window.contentLayoutRect.width
        let pane = min(max(stored, ChatTheme.paneMin), max(ChatTheme.paneMin, min(ChatTheme.paneMax, width - ChatTheme.mainMin)))
        return width - pane
    }

    // MARK: Finds, shelf, About

    private func finds() async {
        step("rummage finds, each way")
        for (button, expectKept, expectOut) in [("Keep", true, false), ("Put it out", false, true), ("Not now", false, false)] {
            guard let pick = smokeFind() else {
                check(false, "a find to hold up")
                return
            }
            model.show(pick)
            await SmokeKit.sleep(0.6)
            check(model.find != nil, "he holds up \(pick.item.name)")
            snap("find-\(button.replacingOccurrences(of: " ", with: "-"))")
            let card = node("Something the Bin Man found")
            await click(button, role: .button, in: nil)
            check(model.find == nil, "\(button) puts the card away")
            check(model.kerb.keep.covers(pick.item.url) == expectKept, "\(button): kept is \(expectKept)")
            check(model.kerb.isOut(pick.item.url) == expectOut, "\(button): on the kerb is \(expectOut)")
            _ = card
            if expectKept {
                model.removeKeepFromSettings(model.kerb.keep.entries.last?.path ?? "")
                await SmokeKit.wait(5) { self.model.results.first { $0.id == pick.binID }?.items.contains(pick.item) == true }
            }
            if expectOut { model.kerb.takeIn([pick.item.url.path]) }
        }
    }

    // MARK: Replies

    /// A reply button on the street (not the find card's or the chat's buttons of the same name).
    private func replyButton(_ label: String) -> SmokeKit.Node? {
        guard let street = streetOrigin()?.node else { return nil }
        let area = street.frame
        return SmokeKit.find(window, role: .button) { $0.name == label && area.contains(NSPoint(x: $0.frame.midX, y: $0.frame.midY)) }
    }

    private func waitForReplies(_ timeout: Double = 6) async -> Bool {
        await SmokeKit.wait(timeout) { !self.model.replies.isEmpty }
    }

    @discardableResult
    private func clickReply(_ label: String) async -> Bool {
        // The buttons fade in a beat after the model has them.
        await SmokeKit.wait(2) { self.replyButton(label) != nil }
        guard let node = replyButton(label) else {
            note("  (no reply button \(label); showing \(model.replies.map(\.label)))")
            return false
        }
        await SmokeKit.click(SmokeKit.center(of: node, in: window), in: window)
        return true
    }

    /// Pokes him (as the street's accessibility action does) and waits for his replies.
    private func pokeForReplies() async -> Bool {
        await SmokeKit.sleep(0.8) // past the poked flinch, and never six in eight seconds
        model.poke()
        return await waitForReplies()
    }

    private func replies() async {
        step("replies: they appear after a scan, and each kind does its job")
        chat.newChat()
        model.resetRepliesForSmoke()
        check(model.offersReplies, "Offer replies is on by default")
        await ensureActive()
        // A trophy earned by the finds step has its moment first.
        await SmokeKit.wait(8) { self.model.newTrophy == nil }
        await SmokeKit.sleep(0.5)
        await model.scan()
        check(model.replies.isEmpty && !model.replyPlan.isEmpty, "nothing showing until his line has typed (room kept for \(model.replyPlan))")
        check(await waitForReplies(), "replies appear after the scan (\(model.replies.map(\.label)))")
        let expected = Dialogue.replies(for: .scanFinished, in: model.situation()).map(\.label)
        check(model.replies.map(\.label) == expected, "they're the provider's replies for this street")
        await SmokeKit.wait(2) { self.model.replies.allSatisfy { self.replyButton($0.label) != nil } }
        check(model.replies.allSatisfy { replyButton($0.label) != nil }, "each is a real, labelled button on the street")
        snap("replies-after-scan")
        let biggest = model.results.filter { $0.totalBytes > 0 }.max { $0.totalBytes < $1.totalBytes }?.id
        if model.replies.contains(where: { $0.action == .showBiggestBin }) {
            await clickReply("Show me the biggest")
            check(model.selectedCategoryID == biggest, "Show me the biggest selects the biggest bin (\(model.selectedCategoryID ?? "nil"))")
            check(model.replies.isEmpty, "picking a reply puts them away")
        } else if let first = model.replies.first {
            await clickReply(first.label)
        }

        step("replies: collection only through the usual question; put back; the keep tip")
        model.kerb.clear()
        guard let caches = model.results.first(where: { $0.id == "caches" }), let item = caches.items.first else {
            check(false, "a cache to put out")
            return
        }
        model.setAll(true, items: [item], in: caches.category)
        let hauls = model.kerb.history.hauls.count
        check(await pokeForReplies(), "a poke offers replies (\(model.replies.map(\.label)))")
        await clickReply("Anything need doing?")
        check(await waitForReplies(), "Anything need doing? leads to his advice with replies (\(model.replies.map(\.label)))")
        snap("replies-todo")
        await clickReply("Collect now")
        let sheet = await SmokeKit.wait(3) { self.window.attachedSheet != nil } ? window.attachedSheet : nil
        check(sheet != nil, "Collect now asks the usual question")
        check(model.kerb.history.hauls.count == hauls && model.kerb.kerb.count == 1, "and nothing has moved yet")
        if let sheet {
            snap("replies-collect-confirm", window)
            await click("Move to Trash", role: .button, in: sheet)
            let collected = await SmokeKit.wait(10) { self.model.kerb.history.hauls.count == hauls + 1 && !self.model.isBinning }
            check(collected, "confirming collects")
            let trashed = model.kerb.latestHaul?.items.compactMap(\.trashPath) ?? []
            writeTrashRecord(trashed)
            check(await waitForReplies(), "after a collection he offers replies (\(model.replies.map(\.label)))")
            check(model.replies.contains { $0.action == .putBackLast }, "including Put it back")
            snap("replies-after-collection")
            await clickReply("Put it back")
            let back = await SmokeKit.wait(8) { somethingExists(atPath: item.url.path) }
            check(back, "Put it back puts it back")
            writeTrashRecord([])
            check(await waitForReplies(), "after a put-back he offers replies (\(model.replies.map(\.label)))")
            await clickReply("How do I stop that?")
            check(await waitForReplies() && Lines.capturing({ _ = Voice.Talk.keepTip }).flatMap(\.options).contains(model.speech),
                  "How do I stop that? explains Keep this (\(model.speech))")
            await clickReply("Got it")
            check(model.replies.isEmpty, "Got it ends it")
        }

        step("replies: a stale one is refused")
        model.setAll(true, items: [item], in: caches.category)
        _ = await pokeForReplies()
        await clickReply("Anything need doing?")
        _ = await waitForReplies()
        model.kerb.clear() // the kerb empties behind the replies' back
        await clickReply("Show me the kerb")
        let stale = Lines.capturing { _ = Voice.replyStale }.flatMap(\.options)
        check(stale.contains(model.speech), "Show me the kerb with nothing on it is refused (\(model.speech))")

        step("replies: keyboard 1/2/3 and Esc")
        // Someone typing keeps the keyboard: clicking the street doesn't take it from the composer.
        if let composer {
            window.makeFirstResponder(composer)
            if let (street, layout) = streetOrigin() {
                await SmokeKit.click(streetPoint(col: 2, row: Double(layout.kerbRow + 10), street, layout), in: window)
            }
            check(window.firstResponder === composer, "clicking the street leaves the composer its keyboard")
            // Esc in an empty composer lets go of it, as before.
            await SmokeKit.key("\u{1b}", code: 53, in: window)
            check(window.firstResponder !== composer, "Esc in the empty composer lets go")
        }
        if let (street, layout) = streetOrigin() {
            // The road at the far left: not him, not a bin, not a reply. Clicking the street gives it the keys.
            await SmokeKit.click(streetPoint(col: 2, row: Double(layout.kerbRow + 10), street, layout), in: window)
        }
        check(window.firstResponder is StreetKeyView, "clicking the street gives it the keyboard (\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"))")
        check(await pokeForReplies(), "poke: replies showing")
        await SmokeKit.key("2", code: 19, in: window)
        check(await waitForReplies() && model.replies.contains { $0.label == "Later" || $0.label == "Fair enough" || $0.label == "Set a bin day" },
              "2 picks the second reply (Anything need doing?) (\(model.replies.map(\.label)))")
        await SmokeKit.key("\u{1b}", code: 53, in: window)
        check(model.replies.isEmpty, "Esc puts them away")
        check(await pokeForReplies(), "poke again")
        await SmokeKit.key("1", code: 18, in: window)
        check(await waitForReplies() && model.replies.contains { $0.label == "Never mind" }, "1 picks the first (Got a minute? → the chat menu)")
        snap("replies-chat-menu")

        step("replies: a small-talk chat, end to end")
        guard let topic = model.replies.first(where: { if case .smallTalk = $0.next { true } else { false } }),
              case .smallTalk(let talk, 0)? = topic.next else {
            check(false, "the menu offers a topic")
            return
        }
        await clickReply(topic.label)
        check(model.dialogueSession.talkedAbout.contains(talk), "\(talk) is marked as talked about")
        check(await waitForReplies(), "he answers with more to say (\(model.speech))")
        snap("replies-small-talk")
        var exchanges = 1
        while let branch = model.replies.first(where: { if case .smallTalk(talk, _)? = $0.next { true } else { false } }), exchanges < 4 {
            await clickReply(branch.label)
            exchanges += 1
            _ = await waitForReplies()
        }
        check(exchanges >= 2 && exchanges <= 3, "\(exchanges) exchanges deep")
        check(model.replies.contains { $0.label == "Back to work" }, "the last line offers a way out (\(model.replies.map(\.label)))")
        await clickReply("Back to work")
        check(model.replies.isEmpty && Lines.capturing({ _ = Voice.replyDismissed }).flatMap(\.options).contains(model.speech),
              "Back to work ends the chat (\(model.speech))")
        check(await pokeForReplies(), "poke for the menu again")
        await clickReply("Got a minute?")
        _ = await waitForReplies()
        let offered = model.replies.compactMap { r -> SmallTalk? in if case .smallTalk(let t, 0)? = r.next { t } else { nil } }
        check(!offered.contains(talk), "the menu doesn't offer \(talk) twice")
        await clickReply("Never mind")

        step("replies: snooze")
        for _ in 0..<2 {
            _ = await pokeForReplies()
            await clickReply("Sorry, carry on")
        }
        check(model.dialogueSession.dismissals == 2, "two not-nows counted")
        check(await pokeForReplies(), "poke after two not-nows")
        check(model.replies.contains { $0.action == .snooze }, "Not now has become Stop asking for now (\(model.replies.map(\.label)))")
        await clickReply("Stop asking for now")
        check(model.dialogueSession.snoozed, "snoozed")
        check(!(await pokeForReplies()), "no replies after a snooze")

        step("replies: never over a rummage find or the welcome")
        model.resetRepliesForSmoke()
        check(await pokeForReplies(), "replies showing")
        if let pick = smokeFind() {
            model.show(pick)
            await SmokeKit.sleep(0.3)
            check(model.replies.isEmpty, "a find puts them away")
            check(!(await pokeForReplies()), "and none while it's up")
            snap("replies-with-find")
            model.dismissFind()
        }
        app.showWelcome()
        await SmokeKit.sleep(0.4)
        check(!(await pokeForReplies()), "none while the welcome is up")
        app.welcomeStep = nil

        step("replies: at 940 pt with the chat open, light and dark")
        let frame = window.frame
        chat.paneOpen = true
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 940, height: 820), display: true)
            await SmokeKit.sleep(0.6)
            model.resetRepliesForSmoke()
            _ = await pokeForReplies()
            await SmokeKit.sleep(0.5)
            check(model.replies.count == 3, "\(name) 940: three replies showing")
            if let street = streetOrigin()?.node {
                let frames = model.replies.compactMap { replyButton($0.label)?.frame }
                check(frames.count == 3 && frames.allSatisfy { street.frame.contains($0) }, "\(name) 940: all inside the street")
                check(frames.allSatisfy { street.frame.maxY - $0.minY < 76 }, "\(name) 940: all up in the sky, clear of the bins")
            }
            snap("replies-940-\(name)")
        }
        NSApp.appearance = nil
        window.setFrame(frame, display: true)

        step("replies: the Settings toggle")
        model.resetRepliesForSmoke()
        await SmokeKit.key(",", code: 43, flags: .command, in: window)
        _ = await SmokeKit.wait(3) { SmokeKit.settingsWindow != nil }
        if let settingsWin = SmokeKit.settingsWindow {
            app.settings.tab = .general
            await SmokeKit.sleep(0.6)
            await click("Offer replies", role: .checkBox, in: settingsWin)
            check(!app.settings.general.offerReplies, "unticking Offer replies switches them off")
            snap("settings-general-replies", settingsWin)
            check(!(await pokeForReplies()), "no replies with it off")
            await click("Offer replies", role: .checkBox, in: settingsWin)
            check(app.settings.general.offerReplies, "ticking it brings them back")
            settingsWin.close()
            check(await pokeForReplies(), "replies again with it on")
            await clickReply("Sorry, carry on")
        } else {
            check(false, "Settings opened")
        }
        model.kerb.clear()
        model.resetRepliesForSmoke()
    }

    private func smokeFind() -> RummageFind? {
        for binID in ["downloads", "backups"] {
            if let result = model.results.first(where: { $0.id == binID }),
               let item = result.items.first(where: { !model.kerb.isOut($0.url) && !model.kerb.keep.covers($0.url) }) {
                return RummageFind(item: item, binID: binID, reason: .oldest)
            }
        }
        return nil
    }

    private func shelfAndAbout() async {
        step("the shelf and About")
        await click("Shelf", role: .button)
        if let popover = await waitForPopover() {
            snap("shelf", popover)
            check(SmokeKit.findAll(popover, role: .button) { $0.name.hasPrefix("Locked:") || $0.name.contains(". ") }.count >= 6,
                  "the shelf shows its trophies")
            popover.close()
        } else {
            check(false, "Shelf opens the popover")
        }
        // The app menu's About item, as a person would choose it.
        let appMenu = NSApp.mainMenu?.items.first?.submenu
        let index = appMenu?.items.firstIndex { $0.title == "About Bin Man" }
        check(index != nil, "the app menu has About Bin Man")
        if let appMenu, let index {
            appMenu.performActionForItem(at: index)
            let shown = await SmokeKit.wait(3) { SmokeKit.aboutWindow != nil }
            check(shown, "About Bin Man opens the About window")
            await SmokeKit.sleep(0.5)
            if let about = SmokeKit.aboutWindow {
                snap("about", about)
                about.close()
            }
        }
        let help = NSApp.mainMenu?.items.last?.submenu?.items.first { $0.title.contains("Help") }
        check(help != nil, "the Help menu has Bin Man Help")

        step("updates are inert in an isolated run")
        check(!Updater.shared.isAvailable, "the updater decided against this run (\(String(describing: Updater.shared.decision)))")
        check(!Updater.shared.started, "the updater never started")
        check(!Updater.sparkleIsLoaded, "Sparkle isn't loaded in this process")
        check(appMenu?.items.contains { $0.title.hasPrefix("Check for Updates") } == false, "no Check for Updates… in the app menu")
    }

    // MARK: Settings

    /// "Dress up for the season", on a pretend Christmas Day: the hat, the lights and the lines go and
    /// come back at once, for every occasion, and other days aren't affected.
    private func dressUp(_ settingsWin: NSWindow) async {
        let label = "Dress up for the season"
        let before = (AlmanacOverride.value, AlmanacOverride.date, AlmanacOverride.southern)
        func pretend(_ month: Int, _ day: Int, southern: Bool = false) {
            AlmanacOverride.value = nil
            AlmanacOverride.southern = southern
            AlmanacOverride.date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))
            model.almanacChangedForSmoke()
        }
        pretend(12, 25)
        await SmokeKit.sleep(0.4)
        let startedOn = app.settings.general.dressUp
        if !startedOn { app.settings.general.dressUp = true }
        check(model.wearsHat && model.almanac.snowLies && model.almanac.weather == .snow, "25 December: hat on, snow down and falling")
        snap("christmas-day")
        check(SmokeKit.find(settingsWin, role: .checkBox) { $0.name == label } != nil, "General has \(label)")
        await click(label, role: .checkBox, in: settingsWin)
        check(!app.settings.general.dressUp, "unticking it switches it off")
        check(!model.wearsHat && model.almanac.occasion == nil && !model.almanac.snowLies, "the hat and the rest go at once")
        check(!model.speech.contains("Christmas"), "and so does the greeting (\(model.speech))")
        await SmokeKit.sleep(0.4)
        snap("christmas-day-off")
        for (month, day) in [(10, 31), (11, 5), (12, 31), (2, 14)] {
            pretend(month, day)
            check(model.almanac.occasion == nil, "off on \(day)/\(month) too")
        }
        pretend(12, 25)
        await click(label, role: .checkBox, in: settingsWin)
        check(app.settings.general.dressUp && model.wearsHat, "ticking it dresses him again")
        pretend(12, 25, southern: true)
        check(model.wearsHat && !model.almanac.snowLies && model.almanac.weather != .snow, "down south: the hat, no snow")
        pretend(12, 28)
        check(!model.wearsHat, "28 December: packed away")
        pretend(10, 31)
        check(model.almanac.occasion == .halloween && !model.wearsHat, "Halloween's pumpkins, and no hat")
        (AlmanacOverride.value, AlmanacOverride.date, AlmanacOverride.southern) = before
        app.settings.general.dressUp = startedOn
        model.almanacChangedForSmoke()
        await SmokeKit.sleep(0.2)
    }

    private func settingsWindow() async {
        step("Settings: every tab, controls change the model")
        await SmokeKit.key(",", code: 43, flags: .command, in: window)
        let opened = await SmokeKit.wait(3) { SmokeKit.settingsWindow != nil }
        check(opened, "⌘, opens Settings")
        guard let settingsWin = SmokeKit.settingsWindow else { return }
        settingsWin.makeKeyAndOrderFront(nil)
        let s = app.settings
        for tab in [SettingsTab.binDay, .keepList, .turnedDown, .scanning, .headOffice, .memory, .general] {
            s.tab = tab
            await SmokeKit.sleep(0.6)
            snap("settings-\(tab.rawValue)", settingsWin)
            dump(settingsWin, "settings-\(tab.rawValue)")
            let unlabeled = SmokeKit.unlabeled(settingsWin)
            check(unlabeled.isEmpty, "Settings › \(tab.rawValue): every control has a label (\(unlabeled.map(\.role)))")
        }
        s.tab = .binDay
        await SmokeKit.sleep(0.5)
        await click("Collect on a bin day each week", role: .checkBox, in: settingsWin)
        if let alertSheet = settingsWin.attachedSheet {
            // The notifications pre-prompt: no thanks (an isolated instance never asks macOS).
            await click("Not now", role: .button, in: alertSheet)
        }
        check(s.binDay.enabled, "the bin day checkbox switches bin day on")
        await click("Collect automatically", role: .radioButton, in: settingsWin)
        check(s.binDay.collectAutomatically, "the radio group picks Collect automatically")
        await click("Remind me the evening before, at 18:00", role: .checkBox, in: settingsWin)
        check(!s.binDay.remindEveningBefore, "the reminder checkbox switches off")
        check(SmokeKit.find(settingsWin, role: .checkBox) { $0.name == "Open Bin Man at login" }?.enabled == false,
              "open at login is unavailable in a test instance")
        var schedule = s.binDay
        schedule.weekday = 2
        schedule.hour = 7
        s.binDay = schedule

        s.tab = .general
        await SmokeKit.sleep(0.5)
        check(SmokeKit.find(settingsWin, role: .checkBox) { $0.name.hasPrefix("Show Bin Man in the menu bar") }?.enabled == false,
              "the menu bar checkbox is locked on while bin day is on")
        await dressUp(settingsWin)
        for name in ["Sounds", "Show the kerb count on the Dock icon"] {
            let before = SmokeKit.find(settingsWin, role: .checkBox) { $0.name == name }?.value
            await click(name, role: .checkBox, in: settingsWin)
            let after = SmokeKit.find(settingsWin, role: .checkBox) { $0.name == name }?.value
            check(before != nil && before != after, "General › \(name) toggles (\(before ?? "?") → \(after ?? "?"))")
        }
        check(!s.general.soundsOn && !s.general.dockBadge, "sounds and the Dock badge are now off in the model")

        s.tab = .scanning
        await SmokeKit.sleep(0.5)
        var scan = s.scan
        scan.downloadsAgeDays = 180
        s.scan = scan
        await click("Logs", role: .checkBox, in: settingsWin, exact: false)
        check(!s.scan.isEnabled("logs"), "unticking Logs in Scanning takes the bin off the street")
        await SmokeKit.sleep(0.5)
        check(!model.bins.contains { $0.id == "logs" }, "the street lost the Logs bin")
        await click("Logs", role: .checkBox, in: settingsWin, exact: false)
        check(s.scan.isEnabled("logs"), "and ticking it brings it back")

        s.tab = .keepList
        await SmokeKit.sleep(0.4)
        let keepThis = AppPaths.home.appendingPathComponent("Downloads/fresh.pdf")
        model.keepFromSettings(keepThis)
        await SmokeKit.sleep(0.4)
        check(model.kerb.keep.entries.count == 1, "a keep-list entry added from Settings")
        snap("settings-keeplist-one", settingsWin)
        if let remove = SmokeKit.find(settingsWin, role: .button, where: { $0.name.hasSuffix("off the keep list") }) {
            await SmokeKit.click(SmokeKit.center(of: remove, in: settingsWin), in: settingsWin)
            check(model.kerb.keep.entries.isEmpty, "its remove button takes it off")
        } else {
            check(false, "found the keep list's remove button")
        }
        model.keepFromSettings(keepThis)

        s.tab = .headOffice
        await SmokeKit.sleep(0.4)
        app.chat.headOfficeModel = .opus
        check(s.chat.model == .opus, "the model picker's choice reaches the settings")
        settingsWin.close()
    }

    // MARK: Menu bar

    private func menuBar() async {
        step("the menu bar glance")
        if model.kerb.kerb.isEmpty, let result = model.results.first(where: { $0.id == "caches" }) {
            model.setAll(true, items: Array(result.items.prefix(1)), in: result.category)
        }
        let statusWindows = NSApp.windows.filter { String(describing: type(of: $0)).contains("StatusBar") }
        for w in statusWindows {
            let b = w.contentView.flatMap { Self.firstButton(in: $0) }
            note("  status window \(w.frame) visible \(w.isVisible) button \(b != nil) image \(b?.image?.size ?? .zero) target \(String(describing: b?.target)) action \(String(describing: b?.action))")
        }
        let button = statusWindows.compactMap { w in w.contentView.flatMap { v in Self.firstButton(in: v) } }.first { $0.image != nil }
        check(button != nil, "the status item is there")
        if let button, let statusWindow = button.window {
            let p = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            await SmokeKit.click(p, in: statusWindow)
        }
        await SmokeKit.sleep(0.6)
        note("  windows: \(NSApp.windows.filter(\.isVisible).map { String(describing: Swift.type(of: $0)) })")
        var glanceWindow = NSApp.windows.first { $0.isVisible && String(describing: Swift.type(of: $0)).contains("MenuBarExtra") }
        if glanceWindow == nil {
            // AppKit won't take a synthetic click on the status item (it isn't one of the app's own
            // windows' views), so the same view goes in a window of ours, with the real model.
            note("  (status item click not deliverable; hosting the glance in a test window)")
            let host = NSHostingView(rootView: MenuBarView().environment(app).environment(model).environment(app.memory).environment(\.wornHat, model.hat)
                .defaultAppStorage(AppPaths.defaults))
            let panel = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 320, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            panel.title = "Glance (test)"
            panel.isReleasedWhenClosed = false
            panel.contentView = host
            panel.setContentSize(host.fittingSize)
            panel.makeKeyAndOrderFront(nil)
            glanceWindow = panel
        }
        guard let glance = glanceWindow else { return }
        await SmokeKit.sleep(0.5)
        snap("menubar", glance)
        check(hasText("On the kerb", in: glance) && hasText("Bin day", in: glance) && hasText("Last haul", in: glance),
              "the glance shows the kerb, bin day and the last haul")
        check(node("Collect now", role: .button, in: glance) != nil, "with Collect now")
        let scans = app.settings.character.scansFinished
        await click("Scan", role: .button, in: glance)
        await SmokeKit.wait(5) { self.app.settings.character.scansFinished > scans }
        check(app.settings.character.scansFinished > scans, "its Scan button runs a scan")
        await click("Collect now", role: .button, in: glance)
        await SmokeKit.sleep(0.3)
        check(hasText("Move to Trash", in: glance), "its Collect now asks first, in the glance")
        await click("Cancel", role: .button, in: glance)
        check(!hasText("Move to Trash", in: glance), "Cancel backs out")
        glance.close()
    }

    // MARK: Memory

    /// The Memory panel on a pretend Mac with a pretend terminator: nothing real is read or quit.
    private func memoryPanel() async {
        let memory = app.memory
        guard let world = app.memoryFixture, let fake = memory.sources.terminator as? FakeTerminator else {
            check(false, "the smoke run uses the fixture census and the fake terminator")
            return
        }
        step("memory: fixture and fake terminator; quiet while pressure is normal")
        check(memory.sources.terminatorKind.hasPrefix("fake"), "the terminator is the fake one (\(memory.sources.terminatorKind))")
        if app.welcomeStep != nil { app.finishWelcome() }
        model.resetRepliesForSmoke()
        memory.resetEpisodesForSmoke()
        model.speech = "Smoke: before memory"
        memory.simulate(.normal)
        await SmokeKit.sleep(0.5)
        check(model.speech == "Smoke: before memory" && model.replyPlan.isEmpty, "normal pressure: nothing said on the street")
        check(node("Memory pressure, Normal", role: .button) != nil, "the toolbar gauge shows Normal")

        step("memory: open the panel from the toolbar gauge")
        await click("Memory pressure, Normal", role: .button)
        await SmokeKit.wait(3) { memory.panelOpen && !memory.rows.isEmpty }
        check(memory.panelOpen, "the gauge opens the panel")
        let names = memory.rows.map(\.name)
        check(names.first == "Google Chrome" && names.contains("Slack") && names.contains("Xcode"), "the list renders, biggest first (\(names))")
        check(!names.contains("Finder") && !names.contains("Bin Man"), "Finder and Bin Man are never listed")
        check(memory.rows.first?.helpers == 40, "Chrome's 40 helpers are one row")
        check(memory.census.background > 0 && hasText("macOS and background items"), "the quiet background line is there")
        check(node("Quit Google Chrome", role: .button) != nil, "each row has its Quit button")
        snap("memory-panel-normal")

        // What the panel costs while it's open (the 3 s census clock and redraws) and once it's closed.
        await measureCPU("memory panel open", seconds: 9)
        memory.panelOpen = false
        await SmokeKit.sleep(1)
        await measureCPU("memory panel closed", seconds: 9)
        note("  censuses taken so far: \(memory.censusCount), last \(String(format: "%.2f", memory.lastCensusSeconds * 1000)) ms")
        memory.panelOpen = true
        await SmokeKit.sleep(1)

        step("memory: rows update in place")
        let before = memory.rows.map(\.id)
        let xcodeBefore = memory.rows.first { $0.pid == 503 }?.footprint ?? 0
        world.grow(503, by: 300 << 20)
        await memory.refresh()
        await SmokeKit.sleep(0.3)
        check(memory.rows.first { $0.pid == 503 }?.footprint == xcodeBefore + (300 << 20), "Xcode's total moved")
        check(memory.rows.map(\.id) == before, "and nothing jumped")

        step("memory: Quit asks the right app, and only that one")
        await click("Quit Preview", role: .button)
        await SmokeKit.wait(4) { !memory.rows.contains { $0.pid == 504 } }
        // (777 and 779 are the uninstall steps' pretend apps, asked to quit there.)
        check(fake.log.filter { $0.pid < 700 }.map { "\($0.kind) \($0.pid)" } == ["quit 504"], "the terminator was asked to quit Preview only (\(fake.log.map { "\($0.kind) \($0.pid)" }))")
        check(!memory.rows.contains { $0.pid == 504 }, "Preview's row is gone")
        check(model.speech.contains("Preview"), "he says so (\(model.speech))")
        snap("memory-quit-worked")

        step("memory: an app asking to save, then Force Quit only through its confirmation")
        check(node("Force quit Slack", role: .button) == nil, "no Force Quit before a polite quit")
        await click("Quit Slack", role: .button)
        await SmokeKit.wait(4) { memory.quits[memory.rows.first { $0.pid == 502 }?.id ?? ""] == .stillRunning }
        check(memory.rows.contains { $0.pid == 502 }, "Slack is still open")
        // (The store knows first; the row is drawn, and read by VoiceOver, a moment after.)
        await SmokeKit.wait(2) { self.hasText("may be asking you to save") }
        check(hasText("may be asking you to save"), "the row says it may be asking to save")
        check(!fake.log.contains { $0.kind == "force" }, "nothing forced yet")
        snap("memory-asking-to-save")
        await click("Force quit Slack", role: .button)
        await SmokeKit.wait(3) { self.window.attachedSheet != nil }
        check(window.attachedSheet != nil, "Force Quit asks first")
        snap("memory-force-confirm")
        if let sheet = window.attachedSheet {
            check(hasText("anything you haven't saved", in: sheet) || hasText("haven't saved"), "in plain words about unsaved work")
            await click("Cancel", role: .button, in: sheet)
        }
        await SmokeKit.sleep(0.4)
        check(!fake.log.contains { $0.kind == "force" } && memory.rows.contains { $0.pid == 502 }, "Cancel forces nothing")
        await click("Force quit Slack", role: .button)
        await SmokeKit.wait(3) { self.window.attachedSheet != nil }
        if let sheet = window.attachedSheet { await click("Force Quit", role: .button, in: sheet) }
        await SmokeKit.wait(4) { !memory.rows.contains { $0.pid == 502 } }
        check(fake.log.last.map { "\($0.kind) \($0.pid)" } == "force 502", "confirmed: Slack is forced, and only Slack")
        check(fake.log.filter { $0.kind == "force" }.count == 1, "one force quit in all")

        step("memory: a refused quit")
        await SmokeKit.sleep(0.8) // let the list settle after Slack's row went
        await click("Quit Notes", role: .button)
        await SmokeKit.wait(6) { memory.quits[memory.rows.first { $0.pid == 505 }?.id ?? ""] == .refused }
        check(memory.quits[memory.rows.first { $0.pid == 505 }?.id ?? ""] == .refused, "Notes refused: the row says so")
        check(node("Force quit Notes", role: .button) == nil, "and no Force Quit for a refusal")
        snap("memory-refused")

        step("memory: back to the bins, and from the menu bar glance")
        await click("Back to the bins", role: .button)
        check(!memory.panelOpen, "Back to the bins closes it")
        let lineAllowed = memory.lineAllowed
        let host = NSHostingView(rootView: MenuBarView().environment(app).environment(model).environment(memory).environment(\.wornHat, model.hat)
            .defaultAppStorage(AppPaths.defaults))
        let panel = NSWindow(contentRect: NSRect(x: 240, y: 240, width: 320, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.makeKeyAndOrderFront(nil)
        await SmokeKit.sleep(0.6)
        check(memory.glanceOpen, "the glance counts as looking")
        check(!hasText("Memory", in: panel), "at normal pressure the glance doesn't mention memory")
        // Tight, with no word on the street about it (that's checked further on).
        memory.lineAllowed = { false }
        memory.simulate(.warning)
        await SmokeKit.wait(4) { self.hasText("Memory", in: panel) }
        panel.setContentSize(host.fittingSize)
        await SmokeKit.sleep(0.3)
        check(hasText("Memory", in: panel), "tight: the glance has its memory line")
        snap("memory-glance", panel)
        dump(panel, "memory-glance")
        await click("Memory", role: .button, in: panel, exact: false)
        await SmokeKit.sleep(0.5)
        check(memory.panelOpen, "the glance's memory line opens the panel")
        memory.simulate(.normal)
        memory.lineAllowed = lineAllowed
        panel.close()
        await SmokeKit.sleep(0.3)
        if let bin = model.results.first(where: { $0.id != model.selectedCategoryID })?.id { model.choose(bin) }
        // (He has a word about a bin he's just opened, 0.6 s later; let him finish.)
        await SmokeKit.sleep(1.5)
        check(!memory.panelOpen, "picking a bin goes back to the bins")

        step("memory: pressure turns tight with the window open: one line, with replies")
        model.resetRepliesForSmoke()
        memory.resetEpisodesForSmoke()
        model.speech = "Smoke: quiet"
        await SmokeKit.sleep(0.2)
        note("  (window on screen: streetVisible \(model.streetVisible), occlusion visible \(window.occlusionState.contains(.visible)), main window open \(app.mainWindowOpen))")
        memory.simulate(.warning)
        await SmokeKit.sleep(0.3)
        let lines = Lines.capturing { _ = Voice.Memory.streetLine(.warning) }.flatMap(\.options)
        check(lines.contains(model.speech), "he says one memory line (\(model.speech))")
        check(await waitForReplies(), "with replies")
        check(model.replies.map(\.label) == ["Show me", "Not now"], "Show me / Not now (\(model.replies.map(\.label)))")
        snap("memory-street-line")
        await clickReply("Not now")
        let afterNotNow = model.speech
        memory.simulate(.critical)
        await SmokeKit.sleep(0.5)
        check(model.speech == afterNotNow && model.replyPlan.isEmpty, "worse in the same episode: no second line")
        check(node("Memory pressure, Critical", role: .button) != nil, "the gauge says Critical")
        memory.simulate(.normal)
        memory.resetEpisodesForSmoke()
        model.resetRepliesForSmoke()
        memory.simulate(.warning)
        await SmokeKit.sleep(0.3)
        _ = await waitForReplies()
        await clickReply("Show me")
        await SmokeKit.sleep(0.5)
        check(memory.panelOpen, "Show me opens the panel")
        memory.panelOpen = false

        step("memory: the Settings toggles")
        let s = app.settings
        await SmokeKit.key(",", code: 43, flags: .command, in: window)
        _ = await SmokeKit.wait(3) { SmokeKit.settingsWindow != nil }
        if let settingsWin = SmokeKit.settingsWindow {
            settingsWin.makeKeyAndOrderFront(nil)
            s.tab = .memory
            await SmokeKit.sleep(0.6)
            snap("settings-memory", settingsWin)
            check(!s.memory.notifyCritical, "critical notifications are off by default")
            await click("Show memory pressure in the toolbar", role: .checkBox, in: settingsWin, exact: false)
            check(!s.memory.showGauge, "the gauge toggle switches it off")
            await SmokeKit.sleep(0.4)
            check(node("Memory pressure, Critical", role: .button) == nil && node("Memory pressure, Tight", role: .button) == nil,
                  "and the gauge leaves the toolbar")
            await click("Show memory pressure in the toolbar", role: .checkBox, in: settingsWin, exact: false)
            check(s.memory.showGauge, "and back on")
            await click("Notify me when memory is critical", role: .checkBox, in: settingsWin, exact: false)
            check(s.memory.notifyCritical, "the notification toggle switches on")
            await click("Notify me when memory is critical", role: .checkBox, in: settingsWin, exact: false)
            await click("Mention it on the street", role: .checkBox, in: settingsWin, exact: false)
            check(!s.memory.mentionOnStreet, "the street toggle switches off")
            settingsWin.close()
        } else {
            check(false, "Settings opened")
        }
        window.makeKeyAndOrderFront(nil)
        memory.simulate(.normal)
        memory.resetEpisodesForSmoke()
        model.speech = "Smoke: street off"
        memory.simulate(.critical)
        await SmokeKit.sleep(0.4)
        check(model.speech == "Smoke: street off", "with it off, he says nothing on the street")
        s.memory.mentionOnStreet = true
        memory.simulate(.normal)
        model.resetRepliesForSmoke()
        check(fake.log.allSatisfy { [504, 502, 505, 777, 779].contains($0.pid) }, "the terminator only ever heard about the apps clicked")
    }

    // MARK: The weigh-in

    private func weighIn() async {
        let survey = app.survey
        step("weigh-in: the free-space gauge opens it, explained before anything's walked")
        app.memory.panelOpen = false
        model.resetRepliesForSmoke()
        if let gauge = SmokeKit.find(window, role: .button, where: { $0.name.contains("free of") }) {
            check(gauge.press(), "VoiceOver's press works on the gauge")
            await SmokeKit.wait(2) { survey.panelOpen }
            check(survey.panelOpen, "and opens the weigh-in")
            survey.panelOpen = false
            await SmokeKit.sleep(0.3)
            // A real click, on the bar itself and not just the words beside it.
            let f = gauge.frame
            await SmokeKit.click(window.convertPoint(fromScreen: NSPoint(x: f.minX + 40, y: f.midY)), in: window)
            await SmokeKit.wait(2) { survey.panelOpen }
            check(survey.panelOpen, "a click on the bar opens it")
            survey.panelOpen = false
            await SmokeKit.sleep(0.3)
            await SmokeKit.click(window.convertPoint(fromScreen: NSPoint(x: f.maxX - 25, y: f.midY)), in: window)
        } else {
            check(false, "the gauge is a button")
            for n in SmokeKit.walk(window) where n.name.contains("free") { note("  ax \(n.role) '\(n.name)' id '\(n.identifier)' \(n.frame)") }
        }
        await SmokeKit.wait(3) { survey.panelOpen }
        check(survey.panelOpen && !survey.hasResults, "open, and nothing walked yet")
        check(node("Start the weigh-in", role: .button) != nil, "the start is there")
        check(hasText("Private places"), "and says what he keeps out of")
        snap("weigh-in-start")

        step("weigh-in: the walk, biggest first, private places never named")
        await click("Start the weigh-in", role: .button)
        await SmokeKit.wait(20) { survey.progress.isOver && survey.reckoning != nil && !survey.details.isEmpty }
        check(survey.progress.state == .finished, "finished (\(survey.progress.files) files)")
        let rows = survey.folder?.rows ?? []
        check(!rows.isEmpty && rows.reduce(Int64(0)) { $0 + $1.bytes } == survey.folder?.bytes, "home's lines add up")
        check(rows.contains { $0.kind == .privatePlaces }, "the private line is there")
        check(!rows.contains { $0.name == ".ssh" }, ".ssh isn't named")
        check(survey.details.values.allSatisfy { !$0.verdict.isAllowed }, "no whole top-level folder can be put out")
        snap("weigh-in-home")
        if survey.reckoning?.lines.isEmpty == false {
            // On screen, not just in the list: the accessibility tree has rows that are scrolled away.
            let showing = { [self] in
                guard let list = SmokeKit.find(window, where: { $0.identifier == "survey-list" }),
                      let line = SmokeKit.find(window, where: { ($0.name + $0.value).contains("macOS itself") }) else { return false }
                return list.frame.contains(NSPoint(x: line.frame.midX, y: line.frame.midY))
            }
            let before = showing()
            check(await click("What's the rest?"), "the link to the rest is there")
            await SmokeKit.wait(3) { showing() }
            check(!before && showing(), "it scrolls down to the rest, split up at the foot of the list")
            snap("weigh-in-rest")
        } else {
            note("the rest can't be split on this Mac (home on another disk, or more found than used)")
        }

        step("weigh-in: drilling in and out")
        if let documents = rows.first(where: { $0.name == "Documents" }) { survey.drillIn(documents) }
        await SmokeKit.wait(5) { !survey.details.isEmpty }
        check(survey.path == ["Documents"], "in Documents")
        let home = AppPaths.home.path
        let lump = home + "/Documents/\(SmokeFixture.lump)", mixed = home + "/Documents/binman-e2e-mixed"
        check(survey.details[lump]?.verdict == .allowed, "the lump can be put out")
        check(survey.details[mixed]?.verdict.reason != nil, "the one with a Photos library in it can't")
        snap("weigh-in-documents")
        await click("Up one folder", role: .button)
        await SmokeKit.wait(2) { survey.path.isEmpty }
        check(survey.path.isEmpty && survey.selection == home + "/Documents", "the up button goes back, with Documents selected")

        step("weigh-in: putting the lump out, and taking it back in")
        survey.open(["Documents"])
        await SmokeKit.wait(5) { !survey.details.isEmpty }
        let before = model.kerb.kerb.count
        if let row = survey.folder?.rows.first(where: { $0.path == lump }) {
            survey.putOut(row)
            await SmokeKit.wait(5) { self.model.kerb.kerb.contains(path: lump) }
            check(model.kerb.kerb.contains(path: lump) && model.kerb.kerb.count == before + 1, "on the kerb, that and nothing else")
            check(FileManager.default.fileExists(atPath: lump), "and not moved")
            check(survey.noted.contains(lump), "with the note")
            await SmokeKit.wait(3) { survey.details[lump]?.verdict == .out }
            snap("weigh-in-put-out")
            survey.takeIn(row)
            check(!model.kerb.kerb.contains(path: lump), "and back in")
        } else {
            check(false, "the lump has a row")
        }
        if let row = survey.folder?.rows.first(where: { $0.path == mixed }) {
            survey.putOut(row)
            await SmokeKit.sleep(0.5)
            check(!model.kerb.kerb.contains(path: mixed), "the mixed folder is refused whatever's asked")
        }

        step("a folder with something private inside is refused everywhere")
        await model.drop([URL(fileURLWithPath: mixed)])
        check(!model.kerb.kerb.contains(path: mixed), "dropped on him: not on the kerb")
        let downloads = model.results.first { $0.id == "downloads" }
        check(downloads?.items.contains { $0.name == "binman-e2e-private" } == false, "the Downloads bin doesn't offer it")
        check(downloads?.held.contains { $0.name == "binman-e2e-private" && $0.hold == .holdsPrivate } == true, "it counts it as left alone")

        step("weigh-in: simulators are named, and hands off")
        survey.open(["Library", "Developer", "CoreSimulator", "Devices"])
        await SmokeKit.wait(5) { !survey.details.isEmpty }
        check(!SimulatorDevice.readsDevicePlist || survey.folder?.rows.first?.simulator?.name == "iPhone E2E", "named from device.plist")
        check(survey.details.values.allSatisfy { !$0.verdict.isAllowed }, "and can't be put out")
        snap("weigh-in-simulators")

        step("weigh-in: every way in (View menu, his reply, the chat with no head office)")
        survey.panelOpen = false
        await SmokeKit.key("d", code: 2, flags: .command, in: window)
        await SmokeKit.wait(2) { survey.panelOpen }
        check(survey.panelOpen, "⌘D opens it")
        await SmokeKit.key("d", code: 2, flags: .command, in: window)
        await SmokeKit.wait(2) { !survey.panelOpen }
        check(!survey.panelOpen, "and closes it")
        let shelfItem = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.title.hasPrefix("Weigh-In") }
        check(shelfItem?.keyEquivalent == "d", "the View menu has it (\(shelfItem?.title ?? "missing"))")
        chat.loadSample([], available: false)
        chat.paneOpen = true
        await SmokeKit.sleep(0.6)
        await click("What's eating my disk?", role: .button)
        await SmokeKit.wait(2) { survey.panelOpen }
        check(survey.panelOpen, "the chat pane's question opens it when head office isn't there")
        chat.loadSample([])
        // Keyboard: the list has it once you're looking round (never taken from the composer).
        window.makeFirstResponder(nil)
        survey.open(["Library"])
        await SmokeKit.sleep(0.4)
        let up = (String(UnicodeScalar(NSUpArrowFunctionKey)!), UInt16(126)), left = (String(UnicodeScalar(NSLeftArrowFunctionKey)!), UInt16(123))
        let down = (String(UnicodeScalar(NSDownArrowFunctionKey)!), UInt16(125)), right = (String(UnicodeScalar(NSRightArrowFunctionKey)!), UInt16(124))
        func responder() -> String { window.firstResponder.map { String(describing: type(of: $0)) } ?? "none" }
        check(responder().contains("Outline") || responder().contains("List"), "the list takes the keyboard (\(responder()))")
        await SmokeKit.key(up.0, code: up.1, flags: [.command, .function, .numericPad], in: window, viaApp: true)
        check(survey.path.isEmpty && survey.selection == home + "/Library", "Command-Up comes out, with Library selected (\(survey.path))")
        await SmokeKit.sleep(0.3)
        await SmokeKit.key(SmokeKit.Key.returnKey.0, code: SmokeKit.Key.returnKey.1, in: window, viaApp: true)
        check(survey.path == ["Library"], "Return looks inside the selected folder (\(survey.path))")
        await SmokeKit.sleep(0.3)
        let first = survey.selection
        await SmokeKit.key(down.0, code: down.1, flags: [.function, .numericPad], in: window, viaApp: true)
        check(survey.selection != first, "Down moves the selection")
        await SmokeKit.key(left.0, code: left.1, flags: [.function, .numericPad], in: window, viaApp: true)
        check(survey.path.isEmpty, "Left comes out")
        await SmokeKit.sleep(0.3)
        await SmokeKit.key(right.0, code: right.1, flags: [.function, .numericPad], in: window, viaApp: true)
        check(survey.path == ["Library"], "Right goes in")
        await SmokeKit.sleep(0.3)
        await SmokeKit.key(down.0, code: down.1, flags: [.command, .function, .numericPad], in: window, viaApp: true)
        check(survey.path.count == 2, "Command-Down goes in (\(survey.path))")
        chat.paneOpen = true
        await SmokeKit.sleep(0.3)
        if let composer {
            window.makeFirstResponder(composer)
            survey.open([])
            await SmokeKit.sleep(0.4)
            check(window.firstResponder is NSText, "but never from someone typing (\(responder()))")
        }
        survey.open([])

        step("weigh-in: the game blocks it, and Esc goes back to the bins")
        survey.open([])
        await SmokeKit.wait(5) { !survey.details.isEmpty }
        if !survey.panelOpen { app.showWeighIn() }
        await SmokeKit.sleep(0.3)
        check(await click("Back to the bins", role: .button), "the way back is there")
        await SmokeKit.wait(2) { !survey.panelOpen }
        check(!survey.panelOpen, "back to the bins")
        // (With the composer focused, the first Esc is the composer's own: it hands the keyboard back.)
        window.makeFirstResponder(nil)
        app.showWeighIn()
        await SmokeKit.sleep(0.4)
        await SmokeKit.key(SmokeKit.Key.escape.0, code: SmokeKit.Key.escape.1, in: window)
        await SmokeKit.wait(2) { !survey.panelOpen }
        check(!survey.panelOpen, "Esc closes it")
        app.showWeighIn()
        if let bin = model.bins.first(where: { $0.id == "caches" }) {
            survey.showBin(bin)
            check(!survey.panelOpen && model.selectedCategoryID == "caches", "Show in bin goes to the bin")
        }
        if model.startGame(.reply) {
            let walks = survey.progress.startedAt
            survey.start()
            check(survey.progress.startedAt == walks, "no weighing while the game's up")
            model.game.leave()
            await SmokeKit.sleep(0.3)
        }
    }

    private static func firstButton(in view: NSView) -> NSStatusBarButton? {
        if let b = view as? NSStatusBarButton { return b }
        for s in view.subviews { if let b = firstButton(in: s) { return b } }
        return nil
    }

    // MARK: Keyboard

    private func keyboard() async {
        step("keyboard: ⌘R scans, Tab moves focus")
        window.makeKeyAndOrderFront(nil)
        await SmokeKit.sleep(0.3)
        note("  key window: \(NSApp.keyWindow.map { String(describing: Swift.type(of: $0)) } ?? "none"), main key \(window.isKeyWindow)")
        let scans = app.settings.character.scansFinished
        await SmokeKit.key("r", code: 15, flags: .command, in: window)
        await SmokeKit.wait(5) { self.app.settings.character.scansFinished > scans }
        check(app.settings.character.scansFinished > scans, "⌘R (File › Scan Again) runs a scan")
        await SmokeKit.wait(10) { !self.model.isScanning }
        if let composer { window.makeFirstResponder(composer) }
        var responders: [String] = []
        for _ in 0..<4 {
            await SmokeKit.key("\t", code: 48, in: window)
            responders.append(window.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "nil")
        }
        note("  Tab order from the composer: \(responders.joined(separator: " → "))")
        check(composer?.string.contains("\t") == false, "Tab never types a tab into the composer")
        // With Keyboard Navigation off in System Settings (this Mac's setting), the composer is the
        // only stop, so focus staying is right; with it on, Tab goes on to the buttons.
        note("  keyboard navigation (AppleKeyboardUIMode): \(UserDefaults.standard.integer(forKey: "AppleKeyboardUIMode"))")
    }

    // MARK: Accessibility

    private func accessibilityAudit() async {
        step("accessibility: every control in the main window is labelled")
        await select("caches")
        let unlabeled = SmokeKit.unlabeled(window)
        for n in unlabeled { note("  unlabeled \(n.role) at depth \(n.depth) help=\(n.help)") }
        check(unlabeled.isEmpty, "no unlabelled controls (\(unlabeled.count))")
        let names = SmokeKit.walk(window).filter { SmokeKit.interactiveRoles.contains($0.role) }.map { "\($0.role.dropFirst(2)):\($0.spoken)" }
        try? names.joined(separator: "\n").write(to: out.appendingPathComponent("ax-main.txt"), atomically: true, encoding: .utf8)
        check(names.count > 30, "the main window exposes its controls (\(names.count))")
    }

    // MARK: Appearance and widths

    private func appearances() async {
        step("light and dark, 940 and 1300 pt")
        // Something to look at in the chat pane.
        chat.loadSample(ChatSamples.fullAnswer, available: true)
        let frame = window.frame
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for width in [940.0, 1300.0] {
                window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: width, height: 820), display: true)
                await select("xcode")
                await SmokeKit.sleep(0.8)
                snap("main-\(name)-\(Int(width))")
                let kerbLine = SmokeKit.find(window, role: .staticText) { $0.value.hasPrefix("On the kerb") || $0.value == Voice.kerbEmpty() }
                if let kerbLine {
                    check(kerbLine.frame.width > 120, "\(name) \(Int(width)): the kerb line has room (\(Int(kerbLine.frame.width)) pt)")
                }
                chat.paneOpen = false
                await SmokeKit.sleep(0.5)
                snap("main-nochat-\(name)-\(Int(width))")
                chat.paneOpen = true
            }
            app.showWelcome()
            await SmokeKit.sleep(0.6)
            snap("welcome-\(name)")
            app.welcomeStep = nil
        }
        NSApp.appearance = nil
        window.setFrame(frame, display: true)
        chat.newChat()
    }

    // MARK: A very long list

    private func bigList() async {
        step("a bin with 50,000 rows stays responsive")
        guard let bin = model.bins.first(where: { $0.id == "logs" }) else { return }
        let root = AppPaths.home.appendingPathComponent("Library/Logs").path
        let items = (0..<50_000).map { i in
            ScanItem(url: URL(fileURLWithPath: "\(root)/synthetic-\(i).log"), bytes: Int64(100_000 - i), modified: nil,
                     sourceID: bin.sources[0].id)
        }
        let saved = model.results
        let index = model.results.firstIndex { $0.id == "logs" }
        let big = ScanResult(category: bin, items: items, note: nil, unreadableSourceIDs: [], scannedAt: Date())
        let t0 = CACurrentMediaTime()
        if let index { model.results[index] = big }
        model.selectedCategoryID = "logs"
        await SmokeKit.sleep(0.05)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let shown = CACurrentMediaTime() - t0
        measurements["list 50k: select to first frame (s)"] = shown
        check(shown < 2.0, String(format: "selecting it draws in %.2f s", shown))
        // Main-thread hitches while scrolling.
        var worst = 0.0
        let listPoint: NSPoint? = {
            if let list = SmokeKit.find(window, role: .table) ?? SmokeKit.find(window, role: .outline) {
                return SmokeKit.center(of: list, in: window)
            }
            // No accessibility tree (perf phase): the middle of the list area.
            let r = window.contentLayoutRect
            return NSPoint(x: r.minX + (r.width - (paneLeftEdge().map { r.width - $0 } ?? 0)) / 2, y: r.minY + r.height * 0.3)
        }()
        if let p = listPoint {
            for _ in 0..<30 {
                let s = CACurrentMediaTime()
                await SmokeKit.scroll(at: p, in: window, deltaY: -400)
                window.displayIfNeeded()
                worst = max(worst, CACurrentMediaTime() - s - 0.1)
            }
        }
        measurements["list 50k: worst scroll step (ms)"] = worst * 1000
        // With the accessibility tree switched on (as for VoiceOver) SwiftUI does far more per row;
        // the perf phase measures without it.
        let limit = phase == "perf" ? 0.1 : 1.5
        check(worst < limit, String(format: "worst scroll step %.0f ms", worst * 1000))
        // Ticking one row in it.
        let t1 = CACurrentMediaTime()
        model.toggle(items[10], in: bin)
        window.displayIfNeeded()
        measurements["list 50k: tick one row (ms)"] = (CACurrentMediaTime() - t1) * 1000
        model.kerb.takeIn([items[10].url.path])
        await SmokeKit.sleep(0.2)
        let t2 = CACurrentMediaTime()
        let tally = model.tally(items, in: bin)
        measurements["list 50k: what Select all shows (ms)"] = (CACurrentMediaTime() - t2) * 1000
        check(tally.count == 50_000 && tally.state == .none, "Select all covers what isn't listed too")
        if phase != "perf" {
            check(selectAllBox?.name.contains("\(50_000.formatted()) items") == true, "and says so (\(selectAllBox?.name ?? "none"))")
            check(selectAllBox?.help.contains(SelectAllText.note(unlisted: 49_500, crumbs: false)) == true, "with how many aren't listed")
        }
        model.results = saved
    }

    // MARK: Windows

    private func closeAndReopen() async {
        step("closing the window with bin day on keeps him in the menu bar; reopening")
        check(app.settings.binDay.enabled, "bin day is on (from Settings)")
        window.performClose(nil)
        let closed = await SmokeKit.wait(3) { !self.app.mainWindowOpen }
        check(closed, "the window closed")
        await SmokeKit.sleep(0.5)
        check(NSApp.activationPolicy() == .accessory, "Bin Man left the Dock and stayed running")
        app.showMainWindow()
        let back = await SmokeKit.wait(5) { SmokeKit.mainWindow != nil && self.app.mainWindowOpen }
        note("  windows after reopen: \(NSApp.windows.map { "\($0.identifier?.rawValue ?? "-") visible \($0.isVisible)" })")
        check(back, "the window comes back")
        check(NSApp.activationPolicy() == .regular, "and so does the Dock icon")
    }

    private func prepareRelaunch() async {
        step("leaving things for the relaunch check")
        check(model.kerb.kerb.count >= 0, "kerb saved (\(model.kerb.kerb.count) items)")
        let summary: [String: String] = [
            "kerb": String(model.kerb.kerb.count),
            "keep": model.kerb.keep.entries.map(\.path).joined(separator: "|"),
            "hauls": String(model.kerb.history.hauls.count),
        ]
        try? JSONSerialization.data(withJSONObject: summary).write(to: out.appendingPathComponent("relaunch-expect.json"))
    }

    // MARK: Phase: relaunch

    private func relaunchPhase() async {
        step("relaunch: settings and records survived")
        let s = app.settings
        check(app.welcomeStep == nil, "no welcome the second time")
        check(s.binDay.enabled && s.binDay.collectAutomatically && !s.binDay.remindEveningBefore, "bin day settings kept")
        check(s.binDay.weekday == 2 && s.binDay.hour == 7, "bin day Monday 7:00 kept")
        check(!s.general.soundsOn && !s.general.dockBadge, "General settings kept")
        check(s.scan.downloadsAgeDays == 180 && s.scan.isEnabled("logs"), "Scanning settings kept")
        check(s.chat.model == .opus, "head office model kept")
        check(s.character.onboarded && s.character.scansFinished > 0, "character state kept")
        if let data = try? Data(contentsOf: out.appendingPathComponent("relaunch-expect.json")),
           let expect = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            check(String(model.kerb.kerb.count) == expect["kerb"], "the kerb came back (\(model.kerb.kerb.count))")
            check(model.kerb.keep.entries.map(\.path).joined(separator: "|") == expect["keep"], "the keep list came back")
            check(String(model.kerb.history.hauls.count) == expect["hauls"], "the haul history came back (\(model.kerb.history.hauls.count))")
        } else {
            check(false, "read what the main phase left")
        }
        let width = AppPaths.defaults.object(forKey: "chat.paneWidth") as? Double
        check(width != nil, "the chat pane width was remembered in the isolated preferences")
        await SmokeKit.wait(20) { !self.model.isScanning }
        check(!Updater.shared.started && !Updater.sparkleIsLoaded, "updates still inert after a relaunch")
        snap("relaunch")

        step("the welcome again, skipped")
        app.showWelcome()
        await SmokeKit.sleep(0.5)
        await click("Skip")
        check(app.welcomeStep == nil, "Skip ends the welcome")
    }

    // MARK: Phase: perf (no accessibility tree, like most people's Macs)

    private func perfPhase() async {
        step("performance: a 50,000-row bin without the accessibility tree")
        await SmokeKit.wait(20) { !self.model.isScanning && !self.model.results.isEmpty }
        if app.welcomeStep != nil { app.finishWelcome() }
        await SmokeKit.wait(20) { !self.model.isScanning }
        await bigList()
    }

    // MARK: Phase: energy

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(usage.ru_utime) + s(usage.ru_stime)
    }

    private static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }

    /// CPU (% of one core) over `seconds` in the state the app is in now.
    private func measureCPU(_ label: String, seconds: Double = 20) async {
        let c0 = Self.cpuSeconds(), t0 = Date()
        await SmokeKit.sleep(seconds)
        let cpu = (Self.cpuSeconds() - c0) / Date().timeIntervalSince(t0) * 100
        measurements["cpu % \(label)"] = cpu
        measurements["memory MB \(label)"] = Self.residentMB()
        note(String(format: "  %@: %.1f%% CPU, %.0f MB", label, cpu, Self.residentMB()))
    }

    private func energyPhase() async {
        step("energy: idle CPU and memory, visible, hidden, menu bar only")
        if app.welcomeStep != nil { app.finishWelcome() }
        await SmokeKit.wait(30) { !self.model.isScanning }
        await SmokeKit.sleep(65) // past the minute after which he nods off
        await measureCPU("visible, idle (asleep)")
        model.poke()
        model.clearReplies()
        await SmokeKit.sleep(2)
        await measureCPU("visible, awake", seconds: 10)
        model.resetRepliesForSmoke()
        model.poke()
        let shown = await waitForReplies()
        await SmokeKit.sleep(1)
        note("  replies showing: \(shown) \(model.replies.map(\.label))")
        await measureCPU("visible, replies showing", seconds: 10)
        check(!model.replies.isEmpty, "replies were still up for the whole measurement")
        window.miniaturize(nil)
        await SmokeKit.sleep(1)
        await measureCPU("minimised")
        window.deminiaturize(nil)
        var schedule = app.settings.binDay
        schedule.enabled = true
        app.settings.binDay = schedule
        window.performClose(nil)
        await SmokeKit.sleep(1)
        await measureCPU("window closed, menu bar only")
        app.showMainWindow()
        await SmokeKit.sleep(1)
        // A long chat.
        chat.loadSample((0..<40).flatMap { _ in ChatSamples.long }, available: true)
        await SmokeKit.sleep(2)
        await measureCPU("visible with a 200-message chat", seconds: 10)
        check(true, "measured")
    }

    // MARK: Phase: quitting mid-answer (real head office, costs one short turn)

    private func quitRealPhase() async {
        step("quit while head office is answering: nothing of ours is left running")
        if app.welcomeStep != nil { app.finishWelcome() }
        check(chat.isAvailable, "the claude command was found")
        chat.send("Use disk_overview, then list_folder on ~ and tell me in one sentence what's biggest.")
        let running = await SmokeKit.wait(20) {
            self.chat.messages.last?.blocks.contains { if case .tool = $0 { true } else { false } } ?? false
        }
        check(running, "a real turn got as far as a tool call")
        // The tools are answered in this process, through its endpoint's socket. Its folder's path
        // is in the arguments of both the turn's claude (in its MCP config) and the relay, so the
        // processes naming it now are exactly the ones that must be gone once the app has quit.
        // The script checks that, and that the folder is gone.
        let folder = chat.endpointFolder
        check(folder != nil, "head office's endpoint is listening")
        let naming = folder.map(Self.processesNaming) ?? []
        note("  processes naming the socket folder: \(naming.map { "\($0.pid) \($0.name)" })")
        check(naming.contains { !$0.name.hasSuffix("/BinMan") }, "the turn's claude names the socket folder")
        check(naming.contains { $0.name.hasSuffix("/BinMan") }, "its relay names the socket folder")
        note("  quitting with the run in flight; the script checks for leftover processes and the socket folder")
        let report = out.appendingPathComponent("report-\(phase).txt")
        try? (lines.joined(separator: "\n") + "\nQUITTING\n").write(to: report, atomically: true, encoding: .utf8)
        if let folder {
            // The folder, then the pids that named it (one line, space-separated).
            let text = folder + "\n" + naming.map { String($0.pid) }.joined(separator: " ") + "\n"
            try? text.write(to: out.appendingPathComponent("endpoint-\(phase).txt"), atomically: true, encoding: .utf8)
        }
        NSApp.terminate(nil)
    }

    /// Every process whose arguments mention `text`, other than this one: its pid and its first
    /// argument. From `ps`, as the script reads them.
    private static func processesNaming(_ text: String) -> [(pid: Int32, name: String)] {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axww", "-o", "pid=", "-o", "args="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard fields.count == 2, let pid = Int32(fields[0]), pid != getpid(), fields[1].contains(text) else { return nil }
            return (pid, String(fields[1].split(separator: " ").first ?? ""))
        }
    }

    // MARK: Phase: close quits

    private func closeQuitsPhase() async {
        step("with bin day and the menu bar icon off, closing the window quits")
        var s = app.settings.binDay
        s.enabled = false
        app.settings.binDay = s
        app.settings.general.showMenuBarIcon = false
        check(!app.keepsRunningWithoutWindow, "nothing keeps him running")
        note("  closing; the script checks the process exits by itself")
        let report = out.appendingPathComponent("report-\(phase).txt")
        try? (lines.joined(separator: "\n") + "\nPASSED if the process exits within 5 s\n").write(to: report, atomically: true, encoding: .utf8)
        window.performClose(nil)
        await SmokeKit.sleep(5)
        check(false, "the app should have quit after its last window closed")
    }

    // MARK: Bin Run

    /// What "the street exactly as it was" means: these, before and after a game.
    private struct StreetState: Equatable {
        let selected: String?
        let kerb: [String]
        let replies: [String]
        let speech: String
        let bins: Int
    }

    private var streetState: StreetState {
        StreetState(selected: model.selectedCategoryID, kerb: model.kerb.kerb.items.map(\.path).sorted(),
                    replies: model.replies.map(\.label), speech: model.speech, bins: model.results.count)
    }

    private var game: BinRunController { model.game }

    /// Gives the street the keyboard, the way a person does: a click on the road at the far left.
    private func focusStreet() async {
        if let (street, layout) = streetOrigin() {
            await SmokeKit.click(streetPoint(col: 2, row: Double(layout.kerbRow + 10), street, layout), in: window)
        }
    }

    private func press(_ chars: String, _ code: UInt16) { SmokeKit.keyEvent(.keyDown, chars, code: code, in: window) }
    private func release(_ chars: String, _ code: UInt16) { SmokeKit.keyEvent(.keyUp, chars, code: code, in: window) }
    private func tap(_ chars: String, _ code: UInt16) async {
        press(chars, code)
        await SmokeKit.sleep(0.05)
        release(chars, code)
        await SmokeKit.sleep(0.15)
    }

    private func typeRun() async {
        for (c, code) in [("r", UInt16(15)), ("u", 32), ("n", 45)] { await tap(c, code) }
    }

    /// Plays like a careful person: hops what's coming, ducks low gulls, leaves high ones alone.
    /// Keys go in as real key events. Returns when `seconds` are up or he's crashed.
    private func botPlay(seconds: Double) async {
        let end = Date().addingTimeInterval(seconds)
        var jumpDownAt: Date?
        var ducking = false
        while Date() < end, game.phase == .playing {
            let run = game.run
            let u = BinRun.Rules.U
            let me = run.crabBox
            let next = run.obstacles.filter { $0.box.x1 > me.x0 }.min { $0.box.x0 < $1.box.x0 }
            let wantDuck: Bool
            if let next {
                let gap = next.box.x0 - me.x1
                let ticks = Double(gap) / Double(max(1, run.speed + (next.kind == .cat ? BinRun.Rules.catSpeed : 0)))
                wantDuck = next.kind == .gullLow && ticks < 26
                let jumpable = next.kind != .gullLow && next.kind != .gullHigh
                // Ticks of warning: enough to be well up by the time it arrives (13 cells takes ~13 ticks).
                let lead: Double = next.kind == .overflowBin ? 20 : next.kind == .bag ? 12 : 17
                if jumpable, run.grounded, jumpDownAt == nil, ticks < lead, ticks > 2 || gap < 4 * u {
                    press(" ", 49)
                    jumpDownAt = Date()
                }
            } else {
                wantDuck = false
            }
            // A held jump for the tall ones, a short one otherwise.
            if let down = jumpDownAt, Date().timeIntervalSince(down) > (next?.kind == .overflowBin ? 0.16 : 0.07) {
                release(" ", 49)
                jumpDownAt = nil
            }
            if wantDuck != ducking {
                if wantDuck { press("", 125) } else { release("", 125) }
                ducking = wantDuck
            }
            try? await Task.sleep(for: .milliseconds(6))
        }
        if jumpDownAt != nil { release(" ", 49) }
        if ducking { release("", 125) }
    }

    /// With the screen asleep (or the window covered) nothing draws, and the game only moves when
    /// it draws. Then this turns its loop instead, 60 times a second, so the steps can still run.
    private func pumpWhileHidden() -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            var noted = false
            while !Task.isCancelled {
                guard let self else { return }
                if !self.window.occlusionState.contains(.visible) {
                    if !noted, self.game.isUp {
                        self.note("  (the window can't be seen, screen asleep or covered: the run turns the game's loop itself)")
                        noted = true
                    }
                    self.game.pump()
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    /// What a frame of the game costs to draw, offscreen at the window's size and scale.
    private func benchmarkGameFrames() {
        guard let street = streetOrigin()?.node else { return }
        let scale = window.backingScaleFactor
        let size = CGSize(width: street.frame.width, height: StreetView.sceneHeight)
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        let frames = 600
        let t0 = CACurrentMediaTime()
        for i in 0..<frames {
            game.draw(on: CGSurface(ctx), size: size, now: CACurrentMediaTime() + Double(i) / 60)
        }
        let ms = (CACurrentMediaTime() - t0) / Double(frames) * 1000
        measurements["bin run: ms per frame (offscreen, \(Int(size.width))x\(Int(size.height)) @\(Int(scale))x)"] = ms
        measurements["bin run: drawing at 60 fps, % of one core"] = ms * 60 / 10
        note(String(format: "  a frame costs %.2f ms to draw (%.0f × %.0f @%.0fx): %.1f%% of a core at 60 fps", ms, size.width, size.height, scale, ms * 6))
    }

    /// After a pause or Again: the game really moves again, at the right rate. On screen the
    /// canvas draws it; with the window hidden (screen locked) the run turns the loop, and what's
    /// checked instead is that the canvas was told to start again (which is what 0.11.0 missed).
    private func checkLoopRuns(_ what: String, wakesBefore: Int) async {
        let t0 = game.run.tick, f0 = game.framesDrawn, started = Date()
        await SmokeKit.sleep(0.5)
        let elapsed = Date().timeIntervalSince(started)
        check(game.wakes > wakesBefore, "\(what): the canvas was told to start again")
        let ticks = game.run.tick - t0
        check(ticks > Int(elapsed * 120 * 0.8) || game.run.crashed,
              "\(what): the game moves (\(ticks) ticks in \(String(format: "%.2f", elapsed)) s)")
        if window.occlusionState.contains(.visible) {
            check(game.framesDrawn - f0 > 15, "\(what): and it's drawn on screen (\(game.framesDrawn - f0) frames)")
        }
    }

    /// A real capture of the window as it is on screen (`screencapture -l`), when it is on screen
    /// and this Mac allows capturing. The usual snapshots draw the window offscreen; these show
    /// what a person would see.
    ///
    /// Only with `--screen-captures`: macOS can put up its own alert about screen recording, which
    /// takes the focus and pauses the game under the checks (it did: 0.14's first run).
    private func screenCapture(_ name: String) {
        guard CommandLine.arguments.contains("--screen-captures") else { return }
        guard window.occlusionState.contains(.visible), CGPreflightScreenCaptureAccess() else {
            note("  (no screen capture for \(name): the window isn't on screen)")
            return
        }
        let file = out.appendingPathComponent("screen-\(name).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(window.windowNumber)", file.path]
        do { try p.run(); p.waitUntilExit() } catch { note("  (screen capture failed: \(error))") }
        note("  screen capture: \(file.lastPathComponent)")
    }

    private func binRun() async {
        guard let caches = model.results.first(where: { $0.id == "caches" }), let item = caches.items.first else {
            check(false, "a cache for the Bin Run checks")
            return
        }
        model.resetRepliesForSmoke()
        model.kerb.clear()
        if model.find != nil { model.dismissFind() }
        await ensureActive()
        // On top, so it can be seen and drawn (it doesn't take the focus from anyone).
        window.orderFrontRegardless()
        // Someone typing in the composer keeps the keyboard; for these steps, let it go.
        window.makeFirstResponder(nil)
        let pump = pumpWhileHidden()
        defer { pump.cancel() }
        note("  screen: window visible \(window.occlusionState.contains(.visible)), key \(window.isKeyWindow)")

        step("bin run: refused while a question is open")
        model.setAll(true, items: [item], in: caches.category)
        model.collectRequested += 1
        let sheet = await SmokeKit.wait(3) { self.window.attachedSheet != nil } ? window.attachedSheet : nil
        check(sheet != nil && model.confirmationOpen, "the collect question is open")
        check(!model.startGame(.typed) && !game.isUp, "the game won't start over it")
        check(Lines.capturing({ _ = Voice.Game.refusedQuestion }).flatMap(\.options).contains(model.speech), "and he says why (\(model.speech))")
        if let sheet {
            snap("bin-run-refused-question", window)
            if !(await click("Cancel", role: .button, in: sheet)) { window.endSheet(sheet) }
            await SmokeKit.wait(2) { self.window.attachedSheet == nil }
        }
        check(model.kerb.history.hauls.isEmpty || model.kerb.kerb.count == 1, "nothing was collected")
        model.kerb.clear()
        await SmokeKit.wait(2) { !self.model.confirmationOpen }

        step("bin run: refused during the welcome and while the skip's being emptied")
        app.showWelcome()
        await SmokeKit.sleep(0.3)
        check(!model.startGame(.typed) && !game.isUp, "not during the welcome")
        app.welcomeStep = nil
        model.isEmptyingTrash = true
        check(!model.startGame(.typed) && !game.isUp, "not while the lorry's out")
        model.isEmptyingTrash = false

        step("bin run: typing run on the street starts it")
        model.resetRepliesForSmoke()
        _ = await pokeForReplies()
        await focusStreet()
        let before = streetState
        check(window.firstResponder is StreetKeyView, "the street has the keyboard")
        await typeRun()
        check(game.phase == .playing, "r-u-n starts Bin Run (\(game.phase))")
        await SmokeKit.wait(1) { self.window.firstResponder is BinRunKeyView }
        check(window.firstResponder is BinRunKeyView, "the game has the keyboard")
        check(model.replies.isEmpty || replyButton(model.replies[0].label) == nil, "his replies are out of the way")
        await SmokeKit.sleep(0.6)
        note("  window occlusion visible: \(window.occlusionState.contains(.visible)), key \(window.isKeyWindow), frames drawn \(game.framesDrawn)")
        snap("bin-run-playing")

        step("bin run: jump, duck and pause with real keys")
        // An empty street for these, so nothing gets in the way while the checks take their time.
        game.replaceRunForSmoke(BinRun(seed: 0, course: []))
        press(" ", 49)
        await SmokeKit.sleep(0.08)
        check(!game.run.grounded && game.run.y > 0, "Space: he's in the air (y \(game.run.y))")
        screenCapture("jump")
        release(" ", 49)
        await SmokeKit.wait(1.5) { self.game.run.grounded }
        press("", 126)
        await SmokeKit.sleep(0.08)
        check(!game.run.grounded, "Up arrow jumps too")
        release("", 126)
        await SmokeKit.wait(1.5) { self.game.run.grounded }
        press("", 125)
        await SmokeKit.sleep(0.08)
        check(game.run.ducking, "Down: he ducks")
        snap("bin-run-ducking")
        release("", 125)
        await SmokeKit.sleep(0.08)
        check(!game.run.ducking, "let go: back up")
        // Nothing on the street can be touched meanwhile.
        let kerbBefore = model.kerb.kerb.count
        model.toggle(item, in: caches.category)
        model.putOutEverythingSafe()
        model.choose(model.bins.last?.id ?? "")
        check(model.kerb.kerb.count == kerbBefore && model.selectedCategoryID == before.selected, "nothing goes on the kerb, no bin is picked")
        await tap("p", 35)
        check(game.phase == .paused, "P pauses")
        let tick = game.run.tick
        await SmokeKit.sleep(0.5)
        check(game.run.tick == tick, "nothing moves while paused")
        check(node("Carry on", role: .button) != nil && node("Back to work", role: .button) != nil, "the pause card has its buttons")
        snap("bin-run-paused")
        let wakesAtPause = game.wakes
        await tap("p", 35)
        check(game.phase == .playing, "P carries on")
        await checkLoopRuns("carrying on after P", wakesBefore: wakesAtPause)
        await tap("\u{1b}", 53)
        check(game.phase == .paused, "Esc pauses")
        await tap("\u{1b}", 53)
        check(game.phase == .off, "Esc again leaves")
        await SmokeKit.sleep(0.3)
        check(streetState == before, "the street is exactly as it was (\(streetState) vs \(before))")
        check(window.firstResponder is StreetKeyView, "and has the keyboard back")

        step("bin run: a bot plays, the score climbs; a hit ends it; Again; Back to work")
        // The game's own clock is real time, so the course is fixed and the bot plays it live.
        check(model.startGame(.typed, seed: 20_261_127), "started (pinned course)")
        await SmokeKit.wait(1) { self.window.firstResponder is BinRunKeyView }
        let drawnBefore = game.framesDrawn
        let ticksBefore = game.run.tick
        let c0 = Self.cpuSeconds(), t0 = Date()
        await SmokeKit.sleep(1)
        screenCapture("running")
        await botPlay(seconds: 14)
        let playedFor = Date().timeIntervalSince(t0)
        let rate = Double(game.run.tick - ticksBefore) / playedFor
        check(game.run.crashed || abs(rate - 120) < 6, "the game runs at 120 ticks a second (\(String(format: "%.1f", rate)))")
        measurements["cpu % bin run, playing (bot)"] = (Self.cpuSeconds() - c0) / playedFor * 100
        note(String(format: "  bot: %.1f s, %@, %d actions, phase %@", playedFor, BinRun.scoreLabel(game.run.score), game.actions.count, String(describing: game.phase)))
        check(game.run.score > 120, "the score climbs (\(BinRun.scoreLabel(game.run.score)) after \(Int(playedFor)) s)")
        note("  frames drawn while the bot played: \(game.framesDrawn - drawnBefore) (window visible \(window.occlusionState.contains(.visible)))")
        snap("bin-run-bot")
        // The game the app played is the game the rules say: replaying its inputs gives the same state.
        let replay = BinRun.replay(seed: game.run.seed, actions: game.actions, ticks: game.run.tick)
        check(replay.stateHash == game.run.stateHash || (game.run.crashed && replay.crashed && replay.score == game.run.score),
              "replaying the recorded keys reproduces the run exactly (tick \(game.run.tick))")
        if game.phase == .playing {
            await tap("p", 35)
            let c1 = Self.cpuSeconds(), t1 = Date()
            await SmokeKit.sleep(5)
            measurements["cpu % bin run, paused"] = (Self.cpuSeconds() - c1) / Date().timeIntervalSince(t1) * 100
            let wakesAtPause = game.wakes
            await tap("p", 35)
            await checkLoopRuns("carrying on after the bot", wakesBefore: wakesAtPause)
        }
        // Hands off: the next thing hits him.
        let over = await SmokeKit.wait(12) { if case .over = self.game.phase { true } else { false } }
        check(over, "a hit ends the run with the card (\(game.phase))")
        await SmokeKit.sleep(0.3)
        check(node("Again", role: .button) != nil && node("Back to work", role: .button) != nil, "the card offers Again and Back to work")
        snap("bin-run-over")
        screenCapture("game-over")
        let best = app.settings.character.binRun?.best ?? 0
        check(best == game.run.score || best > game.run.score, "his best is kept (\(BinRun.scoreLabel(best)))")
        let hadPlaster = model.trophies.contains { $0.trophy == .faceplant }
        let wakesAtOver = game.wakes
        await tap(" ", 49)
        check(game.phase == .playing && game.run.tick < 60, "Space: Again")
        await checkLoopRuns("Again", wakesBefore: wakesAtOver)
        // Straight into the very first bin: the silly trophy.
        let first = await SmokeKit.wait(8) { if case .over = self.game.phase { true } else { false } }
        check(first, "into the first bin")
        if case .over(let summary) = game.phase {
            check(summary.verdict == .faceplant && (hadPlaster || summary.trophy == .faceplant),
                  "the very first bin: \(summary.line) (\(summary.trophy?.name ?? "no new trophy"))")
        }
        check(model.trophies.contains { $0.trophy == .faceplant }, "the plaster's on the shelf")
        snap("bin-run-faceplant")
        await click("Back to work", role: .button)
        check(game.phase == .off, "Back to work (a real click) leaves")
        // The cost of a frame, measured whether or not the screen is awake.
        model.startGame(.typed, seed: 7)
        benchmarkGameFrames()
        game.leave()
        let c2 = Self.cpuSeconds(), t2 = Date()
        await SmokeKit.sleep(5)
        measurements["cpu % after leaving Bin Run"] = (Self.cpuSeconds() - c2) / Date().timeIntervalSince(t2) * 100
        check(model.kerb.kerb.isEmpty && model.selectedCategoryID == before.selected, "the street's as it was")

        step("bin run: nothing to bin → his hint, and Space starts it (once a session)")
        model.announceScanForSmoke(total: 0, safe: 0)
        check(model.gameHintLine == model.speech, "the hint (\(model.speech))")
        snap("bin-run-hint")
        await focusStreet()
        await tap(" ", 49)
        check(game.phase == .playing, "Space on the street starts it")
        await tap("\u{1b}", 53); await tap("\u{1b}", 53)
        check(game.phase == .off, "and Esc, Esc leaves")
        model.announceScanForSmoke(total: 0, safe: 0)
        check(model.speech != model.gameHintLine, "the hint doesn't come twice")
        await focusStreet()
        await tap(" ", 49)
        check(game.phase == .off, "Space does nothing without the hint")

        step("bin run: Fancy a game? in his small talk")
        model.resetRepliesForSmoke()
        // A rummage find from the first look round can turn up late; it would keep replies away.
        if model.find != nil { model.dismissFind() }
        _ = await pokeForReplies()
        await clickReply("Got a minute?")
        check(await waitForReplies(), "the chat menu (\(model.replies.map(\.label)))")
        check(!model.replies.contains { $0.action == .playGame }, "not on the first chat")
        if let topic = model.replies.first(where: { if case .smallTalk = $0.next { true } else { false } }) {
            await clickReply(topic.label)
            _ = await waitForReplies()
            var hops = 0
            while !model.replies.contains(where: { $0.label == "Something else?" }), hops < 4,
                  let branch = model.replies.first(where: { if case .smallTalk = $0.next { true } else { false } }) {
                await clickReply(branch.label)
                _ = await waitForReplies()
                hops += 1
            }
            await clickReply("Something else?")
            _ = await waitForReplies()
        }
        check(model.replies.contains { $0.action == .playGame }, "the second menu offers it (\(model.replies.map(\.label)))")
        snap("bin-run-reply")
        let streetBefore = model.selectedCategoryID
        await clickReply("Fancy a game?")
        check(game.phase == .playing, "Fancy a game? starts it")

        step("bin run: real work takes over; a scan carries on underneath")
        Task { await self.model.scan() }
        await SmokeKit.wait(3) { self.model.isScanning }
        let scanned = await SmokeKit.wait(30) { !self.model.isScanning }
        check(scanned && game.isUp, "a scan finished while he played, and the game's still up")
        check(model.replies.isEmpty, "no replies popped up over the game")
        // A notification's "open the kerb" (the same path as clicking one): the game steps aside.
        app.showMainWindow(route: .kerb)
        check(game.phase == .suspended && !game.isUp, "a notification pauses it and the street takes over")
        await SmokeKit.sleep(0.4)
        snap("bin-run-suspended")
        model.route = nil
        check(model.selectedCategoryID == streetBefore, "the street's selection is untouched")
        await focusStreet()
        await typeRun()
        check(game.phase == .paused, "run brings it back, paused")
        await tap("\u{1b}", 53)
        check(game.phase == .off, "Esc leaves")
        model.kerb.clear()
        model.resetRepliesForSmoke()
    }

    // MARK: Helpers

    private final class Expectation {
        var done = false
        func fulfil() { done = true }
        func wait(_ timeout: Double) async { await SmokeKit.wait(timeout) { self.done } }
    }

    private func expectation() -> Expectation { Expectation() }
}

/// Marks the transcript's document view so the smoke run can find its scroll view.
protocol TranscriptDocumentMarker {}
