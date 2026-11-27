import Foundation

/// When the lorry comes: a weekday and a time, plus what to do when it does.
///
/// Stored in UserDefaults as JSON (see `PreferencesStore`). Missing keys take their defaults, so
/// adding a field never breaks an older save.
public struct BinDaySchedule: Codable, Equatable, Sendable {
    /// Off until the user picks a bin day: a fresh install never schedules anything by itself.
    public var enabled: Bool
    /// `Calendar` numbering: 1 is Sunday, 5 is Thursday, 7 is Saturday.
    public var weekday: Int
    public var hour: Int
    public var minute: Int
    /// Collect without asking on the day. Off by default: the default is to ask.
    public var collectAutomatically: Bool
    /// "Bin day tomorrow" at 18:00 the evening before.
    public var remindEveningBefore: Bool

    public static let reminderHour = 18

    public init(enabled: Bool = false, weekday: Int = 5, hour: Int = 9, minute: Int = 0,
                collectAutomatically: Bool = false, remindEveningBefore: Bool = true) {
        self.enabled = enabled
        self.weekday = min(max(weekday, 1), 7)
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.collectAutomatically = collectAutomatically
        self.remindEveningBefore = remindEveningBefore
    }

    private enum Keys: String, CodingKey { case enabled, weekday, hour, minute, collectAutomatically, remindEveningBefore }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = BinDaySchedule()
        self.init(enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled,
                  weekday: try c.decodeIfPresent(Int.self, forKey: .weekday) ?? d.weekday,
                  hour: try c.decodeIfPresent(Int.self, forKey: .hour) ?? d.hour,
                  minute: try c.decodeIfPresent(Int.self, forKey: .minute) ?? d.minute,
                  collectAutomatically: try c.decodeIfPresent(Bool.self, forKey: .collectAutomatically) ?? d.collectAutomatically,
                  remindEveningBefore: try c.decodeIfPresent(Bool.self, forKey: .remindEveningBefore) ?? d.remindEveningBefore)
    }

    /// Same day and time (and on/off), ignoring what happens on the day.
    func sameTiming(as other: BinDaySchedule) -> Bool {
        enabled == other.enabled && weekday == other.weekday && hour == other.hour && minute == other.minute
    }
}

/// What has already been dealt with, so a bin day fires exactly once: not zero times when the Mac
/// slept through it, and not again on every wake.
public struct BinDayState: Codable, Equatable, Sendable {
    /// Bin days at or before this need nothing more. Moved to "now" whenever the schedule is
    /// switched on or moved, so changing it never fires a bin day that's already gone by.
    public var handledThrough: Date?
    /// Same, for the evening-before reminder.
    public var remindedThrough: Date?
    /// When a bin day was last actually dealt with (collected, asked about, or found the kerb
    /// empty). Moving the time later on the same day doesn't make it come round twice.
    public var lastBinDay: Date?

    public init(handledThrough: Date? = nil, remindedThrough: Date? = nil, lastBinDay: Date? = nil) {
        self.handledThrough = handledThrough
        self.remindedThrough = remindedThrough
        self.lastBinDay = lastBinDay
    }
}

public enum BinDayEvent: Equatable, Sendable {
    /// Time for the evening-before reminder about this collection.
    case reminder(collection: Date)
    /// This collection is due (or overdue: the Mac was asleep or the app wasn't running).
    case binDay(Date)
}

/// The schedule maths. Pure: every answer depends only on the schedule, the calendar (with its
/// time zone and locale) and the `now` passed in.
///
/// Times are found by asking the calendar for "that day at 9:00", never by adding 7 × 24 hours, so
/// a clock change between now and bin day doesn't shift it. On a spring-forward night a time
/// that doesn't exist becomes the first one that does (2:30 → 3:00); on a fall-back night a time
/// that happens twice means the first.
public struct BinDay: Sendable {
    public let schedule: BinDaySchedule
    public let calendar: Calendar

    public init(schedule: BinDaySchedule, calendar: Calendar = .current) {
        self.schedule = schedule
        self.calendar = calendar
    }

    // MARK: Dates

    /// Bin day's time on this day, if this day is bin day's weekday.
    public func collection(onDayOf day: Date) -> Date? {
        guard calendar.component(.weekday, from: day) == schedule.weekday else { return nil }
        return at(hour: schedule.hour, minute: schedule.minute, onDayOf: day)
    }

    /// The first collection strictly after `now`.
    public func nextCollection(after now: Date) -> Date? {
        let today = calendar.startOfDay(for: now)
        for offset in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let time = collection(onDayOf: day) else { continue }
            if time > now { return time }
        }
        return nil
    }

    /// The latest collection at or before `now`.
    public func lastCollection(onOrBefore now: Date) -> Date? {
        let today = calendar.startOfDay(for: now)
        for offset in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let time = collection(onDayOf: day) else { continue }
            if time <= now { return time }
        }
        return nil
    }

    /// 18:00 the day before this collection.
    public func reminder(for collection: Date) -> Date? {
        guard let eve = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: collection)) else { return nil }
        return at(hour: BinDaySchedule.reminderHour, minute: 0, onDayOf: eve)
    }

    /// The first evening-before reminder strictly after `now`. Ignores whether reminders are on.
    public func nextReminder(after now: Date) -> Date? {
        guard let first = nextCollection(after: now), let r1 = reminder(for: first) else { return nil }
        if r1 > now { return r1 }
        guard let second = nextCollection(after: first) else { return nil }
        return reminder(for: second)
    }

    // MARK: What's due

    /// What needs doing right now, if anything. A bin day wins over a reminder.
    ///
    /// A missed bin day (asleep, app not running) is due once on the next look, however late,
    /// until it's marked handled. A missed reminder is only due while its bin day is still ahead.
    /// A state with no anchors yet (`nil`) has nothing due: see `PreferencesStore`.
    public func due(now: Date, state: BinDayState) -> BinDayEvent? {
        guard schedule.enabled else { return nil }
        if let anchor = state.handledThrough, let last = lastCollection(onOrBefore: now), last > anchor,
           !(state.lastBinDay.map { calendar.isDate($0, inSameDayAs: last) } ?? false) {
            return .binDay(last)
        }
        if schedule.remindEveningBefore, let anchor = state.remindedThrough,
           let next = nextCollection(after: now), let reminder = reminder(for: next),
           reminder <= now, reminder > anchor {
            return .reminder(collection: next)
        }
        return nil
    }

    /// When to look again: the next reminder or collection, or now if something's already due.
    /// Nil when bin day is off. The scheduler also looks on wake and clock changes, so this is
    /// a best guess, not a promise.
    public func nextCheck(after now: Date, state: BinDayState) -> Date? {
        guard schedule.enabled else { return nil }
        if due(now: now, state: state) != nil { return now }
        var candidates = [nextCollection(after: now)]
        if schedule.remindEveningBefore { candidates.append(nextReminder(after: now)) }
        return candidates.compactMap { $0 }.min()
    }

    /// The state after dealing with an event at `now`.
    public static func handled(_ event: BinDayEvent, state: BinDayState, now: Date) -> BinDayState {
        var next = state
        switch event {
        case .binDay:
            next.handledThrough = max(state.handledThrough ?? now, now)
            next.lastBinDay = now
            // The reminder for this one is moot now.
            next.remindedThrough = max(state.remindedThrough ?? now, now)
        case .reminder:
            next.remindedThrough = max(state.remindedThrough ?? now, now)
        }
        return next
    }

    /// The state after the schedule changes from `old` to `new` at `now`. Switching bin day on, or
    /// moving it, starts counting from now (nothing already past fires); switching reminders on
    /// does the same for reminders. Changing only "collect automatically" changes nothing.
    public static func state(afterChanging old: BinDaySchedule, to new: BinDaySchedule,
                             state: BinDayState, now: Date) -> BinDayState {
        var next = state
        if !old.sameTiming(as: new) || (new.enabled && state.handledThrough == nil) {
            next.handledThrough = now
            next.remindedThrough = now
        }
        if old.remindEveningBefore != new.remindEveningBefore || (new.enabled && next.remindedThrough == nil) {
            next.remindedThrough = now
        }
        return next
    }

    // MARK: Words

    public enum Style: Sendable {
        /// "today at 9:00", "tomorrow at 9:00", "Thursday at 9:00"
        case sentence
        /// "today 9:00", "tomorrow 9:00", "Thursday 9:00": for tight spaces
        case short
        /// "today", "tomorrow", "Thursday"
        case day
    }

    /// A friendly name for a date that's coming up, relative to `now`.
    public func describe(_ date: Date, now: Date, style: Style = .sentence) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        let day: String
        switch days {
        case 0: day = "today"
        case 1: day = "tomorrow"
        case -1: day = "yesterday"
        case 2...6, -6 ... -2: day = weekdayName(date)
        case 7: day = "next \(weekdayName(date))"
        default:
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = calendar.locale ?? .current
            formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
            day = formatter.string(from: date)
        }
        switch style {
        case .sentence: return "\(day) at \(time(date))"
        case .short: return "\(day) \(time(date))"
        case .day: return day
        }
    }

    /// "Thursday", in the calendar's language.
    public func weekdayName(_ date: Date) -> String {
        Self.weekdayName(calendar.component(.weekday, from: date), calendar: calendar)
    }

    public static func weekdayName(_ weekday: Int, calendar: Calendar = .current) -> String {
        var cal = calendar
        cal.locale = calendar.locale ?? .current
        let names = cal.weekdaySymbols
        return names.indices.contains(weekday - 1) ? names[weekday - 1] : "?"
    }

    /// "9:00" (or "9:00 AM" where clocks are 12-hour). No leading zero: it's said, not typeset.
    public func time(_ date: Date) -> String {
        let locale = calendar.locale ?? .current
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        let twelveHour = (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "").contains("a")
        formatter.dateFormat = twelveHour ? "h:mm a" : "H:mm"
        return formatter.string(from: date)
    }

    // MARK: Helpers

    private func at(hour: Int, minute: Int, onDayOf day: Date) -> Date? {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: calendar.startOfDay(for: day),
                      matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
    }
}
