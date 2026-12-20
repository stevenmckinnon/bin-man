import AppKit
import UniformTypeIdentifiers
import BinManCore
import Foundation
import Observation
import os

/// Owns the app's stores and the things that outlive the window: settings, the street and kerb
/// (`BinManModel`), notifications, open-at-login and the bin-day scheduler. Views get the pieces
/// they need through `.environment`.
@MainActor
@Observable
final class AppModel {
    let settings: AppSettings
    let model: BinManModel
    let notifier: Notifier
    let loginItem: LoginItem
    /// The conversation with head office.
    let chat: ChatStore
    /// Memory pressure and the Memory panel.
    let memory: MemoryStore
    /// The weigh-in ("What's eating my disk?").
    let survey: SurveyStore
    /// The Memory panel's pretend Mac, when it's on one (smoke run, renders, `--memory-fixture`).
    let memoryFixture: MemoryFixtureWorld?

    private(set) var mainWindowOpen = false
    /// The first-run welcome, when it's showing.
    var welcomeStep: WelcomeView.Step?
    /// Debug mode: bin day never collects for real (see `--debug-binday`).
    private(set) var dryRun = false

    /// Set by any live view that has `openWindow`/`openSettings` (the window, the menu bar label),
    /// so notifications and the menu bar can bring things forward.
    @ObservationIgnored var openMainWindowAction: (() -> Void)?
    @ObservationIgnored var openSettingsAction: (() -> Void)?
    @ObservationIgnored var openWhatsNewAction: (() -> Void)?

    @ObservationIgnored private var scheduler: BinDayScheduler?
    @ObservationIgnored private var started = false
    @ObservationIgnored private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "app")

    static let stillHereHint = "window-closed-still-here"

    /// The running app's model, for the AppKit delegate. Nil in renders.
    static var shared: AppModel?

    /// `persist: false` keeps everything in memory and leaves notifications and login items alone
    /// (renders, previews).
    init(persist: Bool = true) {
        let settings = AppSettings(persist: persist)
        self.settings = settings
        model = BinManModel(persist: persist, settings: settings)
        notifier = Notifier()
        loginItem = LoginItem()
        // `--fake-chat`: head office replaced by a scripted turn, for working on the chat for free.
        chat = ChatStore(model: model, settings: settings, live: persist,
                         transport: persist && Self.developerFlag("--fake-chat") ? FakeHeadOffice.transport() : nil)
        // Real figures on a real run; a pretend Mac (and a terminator that only pretends) for renders,
        // the smoke run and `--memory-fixture`. Any isolated run gets the pretend terminator anyway.
        let fixture = !persist || UISmoke.requested || Self.developerFlag("--memory-fixture") ? MemoryFixtureWorld() : nil
        memoryFixture = fixture
        memory = MemoryStore(sources: fixture.map(MemorySources.fixture) ?? .live())
        survey = SurveyStore(model: model)
        // Uninstalling: "Ask it to quit" is the Memory panel's polite quit, and "is it open?" reads
        // the same process table (the pretend Mac's, on a pretend Mac).
        model.quitDesk = memory.desk
        if let fixture { model.kerb.running = ProcessTableProbe(table: fixture) }
        settings.onBinDayChange = { [weak self] in self?.scheduler?.evaluate(reason: "schedule changed") }
        settings.onScanChange = { [weak self] in self?.model.applyScanSettings() }
        notifier.onResponse = { [weak self] in self?.handle($0) }
        model.onCollected = { [weak self] _ in self?.notifier.withdraw(.binDay) }
        // Sounds only when they're on and someone can see him: never from a bin day in the background.
        model.sounds.settings = { [weak settings] in (settings?.general.soundsOn ?? false, settings?.general.soundVolume ?? 0) }
        model.replyContext = { [weak self] in
            guard let self else { return ReplyContext() }
            return ReplyContext(headOfficeAvailable: self.chat.isAvailable, headOfficeBusy: self.chat.isRunning,
                                blocked: self.welcomeStep != nil || self.chat.hasOpenProposal,
                                welcome: self.welcomeStep != nil)
        }
        model.performAppAction = { [weak self] in self?.perform($0) }
        model.showWindowForUninstall = { [weak self] in self?.showMainWindow() }
        memory.lineAllowed = { [weak self] in
            guard let self else { return false }
            return self.settings.memory.mentionOnStreet && self.mainWindowOpen && self.model.streetVisible
                && self.welcomeStep == nil && !self.model.game.isUp && !self.model.isBinning
        }
        memory.onEvents = { [weak self] in self?.memoryEvents($0) }
        memory.say = { [weak self] line in
            guard let self, !self.model.game.isUp else { return }
            self.model.speech = line
        }
        model.sounds.audible = { [weak self] in
            guard let self else { return false }
            return self.mainWindowOpen && self.model.streetVisible
        }
    }

    /// Once, at launch: last scan on the street, a fresh one behind it, and bin day running.
    func start() {
        guard !started else { return }
        started = true
        applyDebugFlags()
        // `--no-welcome`: skip it this time without remembering (for measuring and screenshots).
        if !settings.character.onboarded, !Self.developerFlag("--no-welcome") {
            model.holdFirstScan = true
            welcomeStep = .hello
        }
        noticeUpdate()
        keepParcelUpToDate()
        keepDockBadgeUpToDate()
        memory.start()
        watchFreeSpace()
        let scheduler = BinDayScheduler(app: self)
        self.scheduler = scheduler
        scheduler.start()
        Task { await model.launch() }
    }

    // MARK: Welcome

    /// Done (or skipped): remembered, and the first look round starts if it was waiting.
    func finishWelcome() {
        welcomeStep = nil
        settings.character.onboarded = true
        if model.holdFirstScan {
            model.holdFirstScan = false
            Task { await model.scan() }
        }
    }

    /// "Meet the Bin Man again" in Settings.
    func showWelcome() {
        model.suspendGame()
        model.clearReplies()
        welcomeStep = .hello
        showMainWindow()
    }

    // MARK: Replies

    /// The reply actions that need more than the street: head office and Settings.
    private func perform(_ action: ReplyAction) {
        switch action {
        case .ask(let question):
            showMainWindow()
            chat.reveal()
            chat.send(question.prompt, display: question.display)
        case .openSettings(let page):
            showSettings(SettingsTab(rawValue: page.rawValue) ?? .binDay)
        case .showMemory:
            showMemory()
        case .showWeighIn:
            showWeighIn()
        case .showUpdate:
            Updater.shared.checkNow()
        case .showWhatsNew:
            showWhatsNew()
        default:
            break
        }
    }

    // MARK: Memory

    /// Opens the Memory panel in the main window (the toolbar gauge, the glance, "Show me").
    func showMemory() {
        model.suspendGame()
        showMainWindow()
        survey.panelOpen = false
        memory.panelOpen = true
    }

    /// Opens the weigh-in in the main window (the toolbar, the free-space gauge, the View menu, his
    /// reply, and the chat pane when head office isn't there).
    func showWeighIn() {
        guard welcomeStep == nil else { return }
        model.suspendGame()
        showMainWindow()
        memory.panelOpen = false
        survey.panelOpen = true
    }

    func toggleWeighIn() {
        if survey.panelOpen, mainWindowOpen { survey.panelOpen = false } else { showWeighIn() }
    }

    /// A pressure episode's events: at most one line on the street (with "Show me" / "Not now")
    /// and, only if the user turned it on, one notification at critical.
    private func memoryEvents(_ events: [MemoryEpisodes.Event]) {
        for event in events {
            switch event {
            case .streetLine(let level):
                guard memory.lineAllowed() else { continue }
                model.sayMemoryLine(Voice.Memory.streetLine(level))
            case .notifyCritical:
                guard settings.memory.notifyCritical else { continue }
                notifier.post(Voice.Memory.criticalNote, kind: .memory, sound: false)
            }
        }
    }

    // MARK: Free space

    /// Looks at free space a minute after launch and every quarter of an hour after: cheap, and
    /// the only way a menu bar app that's been left alone finds out the disk has filled.
    private func watchFreeSpace() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            while let self, !Task.isCancelled {
                let disk = await Task.detached(priority: .utility) { DiskStats.current() }.value
                if let disk {
                    self.model.disk = disk
                    self.freeSpaceChanged(disk)
                }
                try? await Task.sleep(for: .seconds(900))
            }
        }
    }

    /// One notification when the disk is nearly full (`LowSpace`), naming what's ready to go.
    /// The "already said" flag moves even with the setting off, so switching it on mid-way
    /// through a full spell doesn't fire for old news.
    func freeSpaceChanged(_ disk: DiskStats) {
        let step = LowSpace.step(told: settings.character.lowSpaceTold, disk: disk)
        if step.told != settings.character.lowSpaceTold { settings.character.lowSpaceTold = step.told }
        guard step.notify, settings.general.notifyLowSpace else { return }
        let kerb = model.kerb.kerb
        let green = model.results.filter { $0.category.safety == .safe && !$0.category.isTrash }.reduce(0) { $0 + $1.totalBytes }
        notifier.post(Voice.lowSpaceNote(free: disk.available, kerbCount: kerb.count, kerbBytes: kerb.totalBytes, greenBytes: green),
                      kind: .space, sound: false)
    }

    // MARK: The update parcel

    /// The street's parcel follows the waiting version. A version found this session waits for
    /// its delivery until the street can be seen (window open, nothing over it, the lorry not
    /// out), so the van is never missed; one carried over from the last session is already there.
    private func keepParcelUpToDate() {
        let updater = Updater.shared
        if let version = updater.waitingVersion {
            if model.parcel?.version != version {
                model.parcel = StreetParcel(version: version, arrived: updater.foundThisSession ? nil : .distantPast)
            }
            if model.parcel?.arrived == nil, mainWindowOpen, model.streetVisible, !model.game.isUp,
               model.lorryStart == nil, welcomeStep == nil {
                model.parcel?.arrived = Date()
            }
        } else if model.parcel != nil {
            model.parcel = nil
        }
        withObservationTracking {
            _ = updater.waitingVersion
            _ = mainWindowOpen
            _ = model.streetVisible
            _ = model.game.isUp
            _ = model.lorryStart
            _ = welcomeStep
        } onChange: { [weak self] in
            Task { @MainActor in self?.keepParcelUpToDate() }
        }
    }

    // MARK: Dock badge

    /// The Dock icon shows how many things are on the kerb, when that's switched on.
    private func keepDockBadgeUpToDate() {
        let count = model.kerb.kerb.count
        let on = settings.general.dockBadge
        let label = on && count > 0 ? "\(count)" : nil
        if NSApp.dockTile.badgeLabel != label { NSApp.dockTile.badgeLabel = label }
        withObservationTracking {
            _ = model.kerb.kerb.count
            _ = settings.general.dockBadge
        } onChange: { [weak self] in
            Task { @MainActor in self?.keepDockBadgeUpToDate() }
        }
    }

    // MARK: Windows

    /// Closing the window keeps Bin Man in the menu bar when bin day is on (it has a job to do)
    /// or the menu bar icon is showing; otherwise it quits like any other app.
    var keepsRunningWithoutWindow: Bool { settings.binDay.enabled || settings.general.showMenuBarIcon }

    /// The menu bar icon is always there while bin day is on, so a windowless Bin Man can be found.
    var showsMenuBarIcon: Bool { settings.general.showMenuBarIcon || settings.binDay.enabled }

    /// "Add a project folder…": a folder for "Old projects" to search, kept in Settings › Scanning.
    func addProjectFolder() {
        let panel = NSOpenPanel()
        panel.title = "Add a Project Folder"
        panel.message = "Bin Man checks this folder for old projects on every round."
        panel.prompt = "Add"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = AppPaths.home
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addProjectFolder(url)
    }

    func addProjectFolder(_ url: URL) {
        let path = PathPolicy.realPath(url.path) ?? url.path
        guard !settings.scan.projectFolders.contains(where: { $0.lowercased() == path.lowercased() }) else { return }
        settings.scan.projectFolders.append(path)
        model.speech = Voice.Projects.addedFolder(url.lastPathComponent)
    }

    func removeProjectFolder(_ path: String) {
        settings.scan.projectFolders.removeAll { $0 == path }
    }

    /// File › Uninstall an App…: an open panel starting in the Applications folder.
    func chooseAppToUninstall() {
        showMainWindow()
        let panel = NSOpenPanel()
        panel.title = "Uninstall an App"
        panel.message = "Pick an app. Bin Man shows what goes with it before anything moves."
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = model.kerb.appRoots.first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.beginUninstall(url)
    }

    func showMainWindow(route: KerbRoute? = nil) {
        NSApp.setActivationPolicy(.regular)
        if let window = mainWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
            // SwiftUI reuses the closed window rather than make a new one; count it as open again.
            if let window = mainWindow {
                DispatchQueue.main.async { [weak self] in
                    guard let self, window.isVisible else { return }
                    self.mainWindowOpened()
                    self.model.streetVisible = window.occlusionState.contains(.visible) && !window.isMiniaturized
                }
            }
        }
        NSApp.activate()
        if let route {
            model.suspendGame()
            model.route = route
        }
    }

    func showSettings(_ tab: SettingsTab? = nil) {
        if let tab { settings.tab = tab }
        openSettingsAction?()
        NSApp.activate()
    }

    @ObservationIgnored private weak var mainWindow: NSWindow?
    @ObservationIgnored private var closeObserver: NSObjectProtocol?
    @ObservationIgnored private var visibilityObservers: [NSObjectProtocol] = []

    /// The main window reported in (it can be a new one after a close and reopen).
    func attachMainWindow(_ window: NSWindow) {
        mainWindowOpened()
        guard window !== mainWindow else { return }
        mainWindow = window
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mainWindowClosed() }
        }
        // The street stops drawing (and he stops making noise) whenever the window can't be seen.
        visibilityObservers.forEach(NotificationCenter.default.removeObserver)
        visibilityObservers = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                               NSWindow.didDeminiaturizeNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.model.streetVisible = window.occlusionState.contains(.visible) && !window.isMiniaturized
                    // A closed window brought back is the same NSWindow, so nothing re-attaches it.
                    if window.isVisible, !self.mainWindowOpen { self.mainWindowOpened() }
                }
            }
        }
        model.streetVisible = window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    func mainWindowOpened() {
        mainWindowOpen = true
        NSApp.setActivationPolicy(.regular)
    }

    func mainWindowClosed() {
        mainWindowOpen = false
        model.streetVisible = false
        model.sounds.stop()
        guard keepsRunningWithoutWindow else { return }
        // Out of the Dock and the app switcher; the menu bar is where he lives now.
        NSApp.setActivationPolicy(.accessory)
        guard settings.binDay.enabled, !settings.hintShown(Self.stillHereHint) else { return }
        settings.markHintShown(Self.stillHereHint)
        let note = Voice.stillHere(binDay: settings.nextCollectionWords(.short) ?? "next week")
        log.notice("Window closed; staying in the menu bar")
        model.speech = note.body
        notifier.post(note, kind: .info, sound: false)
    }

    // MARK: Menu commands (they read nothing observable, so the menu never rebuilds itself)

    func scanFromMenu() {
        guard !model.isScanning, !model.isBinning else { return }
        Task { await model.scan() }
    }

    func toggleChatFromMenu() {
        showMainWindow()
        chat.paneOpen.toggle()
    }

    // MARK: Bin day

    /// Collects for bin day (automatic, or "Collect now" on the notification) and reports back.
    func collectForBinDay() async {
        let kerb = model.kerb.kerb
        guard !kerb.isEmpty else { return }
        if dryRun {
            log.notice("Dry run: would collect \(kerb.count) items (\(kerb.totalBytes) bytes) for bin day")
            notifier.post(Voice.Note(title: "Dry run", body: "Would have collected \(kerb.count) items (\(kerb.totalBytes.bytesString)). Nothing moved."),
                          kind: .info, sound: false)
            return
        }
        guard let summary = await model.collect(trigger: .binDay) else { return }
        let sound = settings.general.soundsOn
        if !summary.failed.isEmpty {
            notifier.post(Voice.binDayOutcome(moved: summary.collected.count, bytes: summary.trip.collectedBytes,
                                              stuck: summary.failed.map(\.problem.code)),
                          kind: summary.collected.isEmpty ? .info : .result, haulID: summary.haul?.id, sound: sound)
        } else if summary.collected.isEmpty {
            notifier.post(Voice.binDayCollectionFailed, kind: .info, sound: sound)
        } else {
            notifier.post(Voice.binDayCollected(summary.trip.collectedBytes, count: summary.collected.count),
                          kind: .result, haulID: summary.haul?.id, sound: sound)
        }
    }

    private func handle(_ response: Notifier.Response) {
        log.notice("Notification response: \(String(describing: response), privacy: .public)")
        // A notification is real work: the game (if it's up) pauses and the street takes over.
        model.suspendGame()
        switch response {
        case .opened(let kind):
            switch kind {
            case .binDay, .reminder: showMainWindow(route: .kerb)
            case .result: showMainWindow(route: .hauls)
            case .info: showMainWindow()
            case .memory: showMemory()
            case .space: showMainWindow(route: model.kerb.kerb.isEmpty ? nil : .kerb)
            }
        case .collectNow:
            Task { await collectForBinDay() }
        case .notToday:
            model.speech = Voice.binDaySkipped
        case .putBack(let id):
            Task { await model.putBack(id) }
        }
    }

    // MARK: Updates

    /// Sparkle is about to show a new version: he mentions it on the street (Sparkle's window has
    /// the details and the buttons).
    func updateFound(_ version: String) {
        guard !model.isBinning, !model.game.isUp else { return }
        model.clearReplies()
        model.speech = Voice.updateAvailable(version)
        model.act(.waving, for: 2)
        model.offer(.updateFound)
    }

    /// The first launch after an update: he says so once, after the first look round (see
    /// `BinManModel.whatsNewVersion`). The first run ever only remembers the version.
    /// `--debug-whats-new`: as if this were the first launch after updating, remembering nothing.
    private func noticeUpdate() {
        let debug = Self.developerFlag("--debug-whats-new")
        let step = WhatsNew.step(lastSeen: debug ? "0.0.1" : settings.character.lastVersion, running: Updater.runningVersion)
        if let remember = step.remember, !debug { settings.character.lastVersion = remember }
        if step.show, welcomeStep == nil { model.whatsNewVersion = step.remember }
    }

    /// Bin Man ▸ What's New, About, and his "What's new?" reply.
    func showWhatsNew() {
        openWhatsNewAction?()
        NSApp.activate()
    }

    /// The updater will quit the app to install. Collections are waited for (see
    /// `mustFinishBeforeUpdating`); a head-office run is stopped now, with its CLI and relay, rather
    /// than at the last moment (a relay started from the new copy would be turned away anyway: its
    /// version isn't ours). Head office's endpoint stays: if the install is held back or fails, the
    /// app carries on and the next chat turn still has its tools. Its socket and folder go when the
    /// app really quits (`applicationWillTerminate`). Everything else is already on disk: the kerb,
    /// keep list and history are saved on every change, and the single-instance lock goes with the
    /// process.
    func prepareForUpdate() {
        if mustFinishBeforeUpdating { model.speech = Voice.updateWaitsForLorry }
        chat.stopForUpdate()
    }

    /// Sparkle asks before relaunching: a collection, put-back or emptying of the Trash finishes first.
    var mustFinishBeforeUpdating: Bool { model.isBinning || model.kerb.isPuttingBack }

    // MARK: Debug

    /// `--debug-binday` (in-memory schedule, never collects), with `--debug-binday-in SECONDS`
    /// to put bin day just ahead, `--debug-now-offset SECONDS` to shift the clock, and
    /// `--debug-binday-auto` to try the automatic path (still a dry run).
    private func applyDebugFlags() {
        #if !BINMAN_RELEASED
        let args = CommandLine.arguments
        guard args.contains("--debug-binday") else { return }
        func number(_ flag: String) -> Double? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return Double(args[i + 1])
        }
        dryRun = true
        model.dryRun = true
        settings.enterDebugMode(nowOffset: number("--debug-now-offset") ?? 0,
                                binDayIn: number("--debug-binday-in"),
                                automatic: args.contains("--debug-binday-auto"))
        log.notice("Debug bin day: \(String(describing: self.settings.binDay), privacy: .public), dry run")
        // `--debug-close-window SECONDS`: closes the main window, to check Bin Man stays in the menu bar.
        if let delay = number("--debug-close-window") {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self else { return }
                self.log.notice("Debug: closing the main window (window known: \(self.mainWindow != nil))")
                self.mainWindow?.performClose(nil)
                try? await Task.sleep(for: .seconds(2))
                self.log.notice("Debug: after close, policy \(NSApp.activationPolicy().rawValue), windowOpen \(self.mainWindowOpen)")
            }
        }
        #endif
    }

    /// A developer's flag on the command line. Never in a released copy, whose code doesn't look.
    nonisolated static func developerFlag(_ flag: String) -> Bool {
        #if BINMAN_RELEASED
        return false
        #else
        return CommandLine.arguments.contains(flag)
        #endif
    }
}
