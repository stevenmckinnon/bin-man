import BinManCore
import Foundation
import Observation

enum SettingsTab: String, Hashable {
    case binDay, keepList, turnedDown, scanning, headOffice, memory, general
}

/// Every preference, live: each change is saved at once and anyone who cares is told, so nothing
/// needs a restart. The rules (schedule maths, defaults, storage format) are in BinManCore.
@MainActor
@Observable
final class AppSettings {
    var binDay: BinDaySchedule {
        didSet {
            guard binDay != oldValue else { return }
            binDayState = BinDay.state(afterChanging: oldValue, to: binDay, state: binDayState, now: now())
            if persistsBinDay { store?.binDay = binDay }
            onBinDayChange?()
        }
    }

    var binDayState: BinDayState {
        didSet { if persistsBinDay, binDayState != oldValue { store?.binDayState = binDayState } }
    }

    var scan: ScanSettings {
        didSet {
            guard scan != oldValue else { return }
            store?.scan = scan
            onScanChange?()
        }
    }

    var general: GeneralSettings {
        didSet { if general != oldValue { store?.general = general } }
    }

    var chat: ChatSettings {
        didSet { if chat != oldValue { store?.chat = chat } }
    }

    /// The Memory panel's settings.
    var memory: MemorySettings {
        didSet { if memory != oldValue { store?.memory = memory } }
    }

    /// What he remembers about you (met yet, last visit, finds shown, trophies celebrated).
    var character: CharacterState {
        didSet { if character != oldValue { store?.character = character } }
    }

    /// Which Settings tab is showing, so links ("Set a bin day") can open the right one.
    var tab: SettingsTab = .binDay

    @ObservationIgnored var onBinDayChange: (() -> Void)?
    @ObservationIgnored var onScanChange: (() -> Void)?

    /// Debug only: shifts the scheduler's clock, so bin day can be tried without waiting for Thursday.
    @ObservationIgnored private(set) var nowOffset: TimeInterval = 0
    /// False in debug mode: a made-up schedule or clock must never reach the real saved state.
    @ObservationIgnored private(set) var persistsBinDay = true

    @ObservationIgnored private let store: PreferencesStore?

    /// `persist: false` keeps everything in memory (renders, previews).
    init(persist: Bool = true, defaults: UserDefaults = AppPaths.defaults) {
        let store = persist ? PreferencesStore(defaults: defaults) : nil
        self.store = store
        binDay = store?.binDay ?? BinDaySchedule()
        binDayState = store?.loadBinDayState() ?? BinDayState()
        scan = store?.scan ?? ScanSettings()
        general = store?.general ?? GeneralSettings()
        chat = store?.chat ?? ChatSettings()
        character = store?.character ?? CharacterState()
        memory = store?.memory ?? MemorySettings()
    }

    func now() -> Date { Date().addingTimeInterval(nowOffset) }

    var calendar: Calendar { .autoupdatingCurrent }
    var schedule: BinDay { BinDay(schedule: binDay, calendar: calendar) }

    /// The next collection, when bin day is on.
    var nextCollection: Date? {
        binDay.enabled ? schedule.nextCollection(after: now()) : nil
    }

    /// "Thursday 9:00", "tomorrow at 9:00"… or nil when bin day is off.
    func nextCollectionWords(_ style: BinDay.Style = .sentence) -> String? {
        let now = now()
        return nextCollection.map { schedule.describe($0, now: now, style: style) }
    }

    // MARK: Hints

    func hintShown(_ id: String) -> Bool { general.hintsShown.contains(id) }
    func markHintShown(_ id: String) { general.hintsShown.insert(id) }
    func resetHints() { general.hintsShown = [] }

    // MARK: Debug

    /// `--debug-binday`: nothing about bin day is saved from here on, and the clock can be shifted.
    /// `inSeconds` puts bin day that far ahead (rounded up to the minute) on today's real clock.
    func enterDebugMode(nowOffset: TimeInterval, binDayIn seconds: TimeInterval?, automatic: Bool) {
        persistsBinDay = false
        self.nowOffset = nowOffset
        if let seconds {
            let target = now().addingTimeInterval(seconds + 59)
            let parts = calendar.dateComponents([.weekday, .hour, .minute], from: target)
            var schedule = binDay
            schedule.enabled = true
            schedule.weekday = parts.weekday ?? schedule.weekday
            schedule.hour = parts.hour ?? schedule.hour
            schedule.minute = parts.minute ?? schedule.minute
            schedule.collectAutomatically = automatic
            binDayState = BinDayState(handledThrough: now(), remindedThrough: now())
            binDay = schedule
        } else if automatic {
            binDay.collectAutomatically = true
        }
    }
}
