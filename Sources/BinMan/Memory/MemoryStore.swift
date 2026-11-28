import AppKit
import BinManCore
import Foundation
import Observation
import os

/// The Memory panel's state: the pressure level, the latest census, the advice, and quits in
/// progress. Pressure comes from the system's change events (free between events); the census is
/// only taken while the panel or the menu bar glance is showing, or slowly while memory is tight.
/// Bin Man never quits anything by himself: `quit` and `forceQuit` are only ever called from a
/// click on a named app.
@MainActor
@Observable
final class MemoryStore {
    /// A quit the user asked for, as it stands.
    enum QuitState: Equatable {
        case asking
        /// Asked politely and still open after the grace period: maybe asking to save. Force Quit is possible.
        case stillRunning
        case refused
        case forcing
    }

    private(set) var level: MemoryPressureLevel = .normal
    private(set) var reading: MemoryReading?
    private(set) var census: MemoryCensus = .empty
    private(set) var advice = MemoryAdvice(level: .normal, picks: [])
    /// Row order, kept steady while the numbers move (`StableOrder`).
    private(set) var order: [String] = []
    private(set) var quits: [String: QuitState] = [:]
    /// His line in the panel after something happened (a quit); nil shows his line for the level.
    private(set) var line: String?
    /// The panel is showing in the main window.
    var panelOpen = false {
        didSet {
            guard panelOpen != oldValue else { return }
            if panelOpen { line = nil }
            resample()
        }
    }

    /// The menu bar glance is showing.
    var glanceOpen = false {
        didSet { if glanceOpen != oldValue { resample() } }
    }

    /// The last census's cost (seconds), for the probe and the energy check.
    @ObservationIgnored private(set) var lastCensusSeconds: Double = 0
    @ObservationIgnored private(set) var censusCount = 0
    @ObservationIgnored let sources: MemorySources
    @ObservationIgnored let desk: QuitDesk
    @ObservationIgnored private(set) var session = MemorySession()
    @ObservationIgnored private var episodes = MemoryEpisodes()
    @ObservationIgnored private var watcher: MemoryPressureWatcher?
    @ObservationIgnored private var sampler: Task<Void, Never>?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "memory")

    /// Whether he may say a line on the street now (window open, setting on, nothing in the way).
    @ObservationIgnored var lineAllowed: () -> Bool = { false }
    /// Episode events (a street line, the critical notification) for the app to act on.
    @ObservationIgnored var onEvents: (([MemoryEpisodes.Event]) -> Void)?
    /// Something he says on the street (a quit's outcome).
    @ObservationIgnored var say: ((String) -> Void)?

    /// Census interval while the panel or the glance is up.
    static let visibleInterval: Duration = .seconds(3)
    /// Census interval while memory is tight and nothing's showing (keeps the glance's pick fresh).
    static let elevatedInterval: Duration = .seconds(30)

    init(sources: MemorySources) {
        self.sources = sources
        // On a pretend Mac the grace period runs 25 times faster (the smoke run waits on it).
        let fast = !sources.watchesSystem
        desk = QuitDesk(terminator: sources.terminator, ownBundlePath: MemoryLook.ownBundlePath,
                        sleep: { try? await Task.sleep(for: fast ? $0 / 25 : $0) })
    }

    /// Once, at launch: the level now, and the system's change events from here on.
    func start() {
        guard watcher == nil, sampler == nil else { return }
        log.notice("Memory: terminator \(self.sources.terminatorKind, privacy: .public)")
        if let level = sources.reader.level() { apply(level) }
        if sources.watchesSystem {
            watcher = MemoryPressureWatcher(queue: .main, reader: sources.reader) { [weak self] level in
                MainActor.assumeIsolated { self?.apply(level) }
            }
            // "Not looked at for hours" needs to know when each app was last in front.
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let url = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL
                MainActor.assumeIsolated {
                    guard let self, let url else { return }
                    self.session.noteActivated(PathPolicy.realPath(url.path) ?? url.path, at: Date())
                }
            }
        }
        resample()
    }

    // MARK: Pressure

    /// The level changed (a system event, or the smoke run's simulation).
    func apply(_ newLevel: MemoryPressureLevel) {
        let changed = newLevel != level
        level = newLevel
        let events = episodes.update(newLevel, at: Date(), lineAllowed: newLevel.isElevated && lineAllowed())
        if changed {
            log.notice("Memory pressure: \(newLevel.rawValue, privacy: .public)")
            advice = MemoryAdvice.make(level: newLevel, census: census, context: context())
            resample()
            // Tight: a fresh look so the line and the glance can name what's worth a look.
            if newLevel.isElevated { Task { await refresh() } }
        }
        if !events.isEmpty { onEvents?(events) }
    }

    /// `--ui-smoke`: a fresh episode, so the street line can be checked more than once in one run.
    func resetEpisodesForSmoke() {
        episodes = MemoryEpisodes()
    }

    /// The smoke run and renders: pretend the system said this.
    func simulate(_ level: MemoryPressureLevel) {
        (sources.reader as? MemoryFixtureWorld)?.setLevel(level)
        apply(level)
    }

    // MARK: Sampling

    /// Starts or stops the census clock to suit what's showing and the pressure.
    private func resample() {
        sampler?.cancel()
        sampler = nil
        let interval: Duration? = panelOpen || glanceOpen ? Self.visibleInterval : level.isElevated ? Self.elevatedInterval : nil
        guard let interval else { return }
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// A fresh reading and census, taken off the main thread.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let apps = sources.apps()
        let reader = sources.reader, table = sources.table
        let ownBundle = MemoryLook.ownBundlePath
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let (reading, census, seconds) = await Task.detached(priority: .utility) { () -> (MemoryReading?, MemoryCensus, Double) in
            let reading = reader.read()
            let start = DispatchTime.now()
            let census = MemoryCensus.build(processes: table.processes(), apps: apps, selfPID: selfPID, ownBundlePath: ownBundle)
            return (reading, census, Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9)
        }.value
        lastCensusSeconds = seconds
        censusCount += 1
        session.observe(census)
        if let reading {
            self.reading = reading
            if reading.level != level { apply(reading.level) }
        }
        // Quits that have finished (the app went) leave no state behind.
        let live = Set(census.apps.map(\.id))
        for id in quits.keys where !live.contains(id) && quits[id] != .asking && quits[id] != .forcing { quits[id] = nil }
        self.census = census
        order = StableOrder.update(order, sizes: Dictionary(uniqueKeysWithValues: census.apps.map { ($0.id, $0.footprint) }))
        advice = MemoryAdvice.make(level: level, census: census, context: context())
    }

    private func context() -> MemoryAdvice.Context {
        MemoryAdvice.Context(installed: reading?.breakdown.physical ?? sources.installed, now: Date(), session: session)
    }

    /// The apps in display order.
    var rows: [AppMemory] {
        let byID = Dictionary(uniqueKeysWithValues: census.apps.map { ($0.id, $0) })
        return order.compactMap { byID[$0] }
    }

    /// The single app most worth a look, for the menu bar (only when memory is tight).
    var topPick: AppMemory? {
        guard level.isElevated, let pick = advice.picks.first else { return nil }
        return census.app(pick.appID)
    }

    func icon(for app: AppMemory) -> NSImage {
        if let cached = icons[app.bundlePath] { return cached }
        let image = NSWorkspace.shared.icon(forFile: app.bundlePath)
        icons[app.bundlePath] = image
        return image
    }

    // MARK: Quitting (a click on a named app, every time)

    /// Asks `app` to quit, the normal way. It can ask to save first.
    func quit(_ app: AppMemory) async {
        guard quits[app.id] != .asking, quits[app.id] != .forcing else { return }
        quits[app.id] = .asking
        let outcome = await desk.quit(app)
        log.notice("Quit asked: \(String(describing: outcome), privacy: .public)")
        switch outcome {
        case .quit:
            quits[app.id] = nil
            speak(Voice.Memory.quitWorked(app.name, bytes: app.footprint))
        case .stillRunning:
            quits[app.id] = .stillRunning
            speak(Voice.Memory.askingToSave(app.name))
        case .refused:
            quits[app.id] = .refused
            speak(Voice.Memory.refused(app.name))
        case .notAllowed(let why):
            quits[app.id] = nil
            speak(Voice.Memory.notAllowed(app.name, why: why))
        case .alreadyGone:
            quits[app.id] = nil
            speak(Voice.Memory.alreadyGone(app.name))
        }
        await refresh()
    }

    /// Force Quit is only offered for an app that was asked to quit and is still running.
    func mayForceQuit(_ app: AppMemory) -> Bool {
        quits[app.id] == .stillRunning && desk.mayForceQuit(app)
    }

    /// After the user confirmed it in plain words about unsaved work. Never called otherwise.
    func forceQuit(_ app: AppMemory) async {
        guard mayForceQuit(app) else { return }
        quits[app.id] = .forcing
        let outcome = await desk.forceQuit(app)
        log.notice("Force quit: \(String(describing: outcome), privacy: .public)")
        switch outcome {
        case .quit, .alreadyGone:
            quits[app.id] = nil
            speak(Voice.Memory.forceQuitDone(app.name))
        case .notAllowed(let why):
            quits[app.id] = .stillRunning
            speak(Voice.Memory.notAllowed(app.name, why: why))
        case .stillRunning, .refused:
            quits[app.id] = .stillRunning
            speak(Voice.Memory.forceQuitFailed(app.name))
        }
        await refresh()
    }

    private func speak(_ text: String) {
        line = text
        say?(text)
    }
}
