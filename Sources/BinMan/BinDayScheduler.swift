import AppKit
import BinManCore
import Foundation
import os

/// Runs bin day while the app is running, window open or not.
///
/// It never trusts one long timer: it looks again at the next due time (capped at ten minutes),
/// and whenever the Mac wakes, the clock or time zone changes, the day rolls over, the app comes
/// forward, or the schedule is edited. Whether anything is due is decided by `BinDay.due`, and the
/// state is marked handled *before* acting, so a bin day happens once however many of those fire.
@MainActor
final class BinDayScheduler {
    private unowned let app: AppModel
    private var settings: AppSettings { app.settings }
    private var timer: Task<Void, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var running = false
    private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "binday")

    /// The longest it sleeps between looks.
    static let maxWait: TimeInterval = 600

    init(app: AppModel) {
        self.app = app
    }

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let local = NotificationCenter.default
        let watched: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (local, .NSSystemClockDidChange),
            (local, .NSSystemTimeZoneDidChange),
            (local, .NSCalendarDayChanged),
            (local, NSApplication.didBecomeActiveNotification),
        ]
        for (center, name) in watched {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let reason = note.name.rawValue
                MainActor.assumeIsolated { self?.evaluate(reason: reason) }
            }
            observers.append((center, token))
        }
        evaluate(reason: "launch")
    }

    /// Looks at the schedule now, acts on anything due, and sets the next look.
    func evaluate(reason: String) {
        let schedule = settings.schedule
        let now = settings.now()
        if let event = schedule.due(now: now, state: settings.binDayState) {
            settings.binDayState = BinDay.handled(event, state: settings.binDayState, now: now)
            log.notice("Due (\(reason, privacy: .public)): \(String(describing: event), privacy: .public)")
            switch event {
            case .reminder(let collection):
                remind(about: collection, now: now)
            case .binDay:
                Task { await runBinDay() }
            }
        }
        rearm()
    }

    private func rearm() {
        timer?.cancel()
        let now = settings.now()
        guard let next = settings.schedule.nextCheck(after: now, state: settings.binDayState) else { return }
        let wait = min(max(next.timeIntervalSince(now), 1), Self.maxWait)
        log.debug("Next look in \(Int(wait))s (next event \(next, privacy: .public))")
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.evaluate(reason: "timer")
        }
    }

    // MARK: Events

    private func remind(about collection: Date, now: Date) {
        guard settings.binDay.remindEveningBefore else { return }
        let kerb = app.model.kerb.kerb
        let when = settings.schedule.describe(collection, now: now)
        app.notifier.post(Voice.binDayReminder(when: when, count: kerb.count, bytes: kerb.totalBytes),
                          kind: .reminder, sound: settings.general.soundsOn)
    }

    /// Bin day: a quiet look round, a check of the kerb, then collect or ask.
    private func runBinDay() async {
        guard !running else { return }
        running = true
        defer { running = false }
        let model = app.model
        await model.launch()
        if !model.isScanning { await model.scan(quietScan: true) }
        model.kerb.validate()
        let kerb = model.kerb.kerb
        let sound = settings.general.soundsOn

        if kerb.isEmpty {
            // No nagging. One quiet line if they like reminders, nothing at all if they don't.
            log.notice("Bin day with an empty kerb")
            if settings.binDay.remindEveningBefore {
                app.notifier.post(Voice.binDayNothingOut, kind: .info, sound: false)
            }
            return
        }
        // Bin day is real work: a game in progress pauses and the street takes over.
        model.suspendGame()
        if settings.binDay.collectAutomatically {
            await app.collectForBinDay()
        } else {
            log.notice("Bin day: asking about \(kerb.count) items")
            model.speech = Voice.binDayWaiting(count: kerb.count, bytes: kerb.totalBytes)
            model.offerBinDay()
            app.notifier.post(Voice.binDayAsk(count: kerb.count, bytes: kerb.totalBytes), kind: .binDay, sound: sound)
        }
    }
}
