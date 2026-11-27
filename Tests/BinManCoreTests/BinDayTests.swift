import Foundation
import Testing
@testable import BinManCore

/// London: clocks go forward 01:00 → 02:00 on Sunday 29 March 2026 and back 02:00 → 01:00 on
/// Sunday 25 October 2026. 26 November 2026 is a Thursday.
private let london: Calendar = {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/London")!
    cal.locale = Locale(identifier: "en_GB")
    return cal
}()

private func at(_ text: String, _ cal: Calendar = london) -> Date {
    let f = DateFormatter()
    f.calendar = cal
    f.timeZone = cal.timeZone
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.date(from: text)!
}

private func thursday9(_ edit: (inout BinDaySchedule) -> Void = { _ in }) -> BinDay {
    var schedule = BinDaySchedule(enabled: true)
    edit(&schedule)
    return BinDay(schedule: schedule, calendar: london)
}

@Suite struct BinDayTests {
    // MARK: Defaults and dates

    @Test func defaultsAreThursdayNineAskingWithAReminderAndOff() {
        let s = BinDaySchedule()
        #expect(s.weekday == 5 && s.hour == 9 && s.minute == 0)
        #expect(!s.enabled)
        #expect(!s.collectAutomatically)
        #expect(s.remindEveningBefore)
    }

    @Test func nextCollectionIsLaterThisWeekOrNext() {
        let day = thursday9()
        #expect(day.nextCollection(after: at("2026-11-24 12:00")) == at("2026-11-26 09:00")) // Tuesday
        #expect(day.nextCollection(after: at("2026-11-26 08:59")) == at("2026-11-26 09:00")) // same morning
        #expect(day.nextCollection(after: at("2026-11-26 09:00")) == at("2026-12-03 09:00")) // strictly after
        #expect(day.nextCollection(after: at("2026-11-27 10:00")) == at("2026-12-03 09:00")) // Friday
    }

    @Test func lastCollectionIncludesNow() {
        let day = thursday9()
        #expect(day.lastCollection(onOrBefore: at("2026-11-26 09:00")) == at("2026-11-26 09:00"))
        #expect(day.lastCollection(onOrBefore: at("2026-11-26 08:59")) == at("2026-11-19 09:00"))
        #expect(day.lastCollection(onOrBefore: at("2026-11-30 00:00")) == at("2026-11-26 09:00"))
    }

    @Test func weekBoundariesAndYearEnd() {
        // Sunday bin day, asked about late on Saturday and just after midnight.
        let sunday = thursday9 { $0.weekday = 1; $0.hour = 0; $0.minute = 15 }
        #expect(sunday.nextCollection(after: at("2026-11-28 23:59")) == at("2026-11-29 00:15"))
        #expect(sunday.nextCollection(after: at("2026-11-29 00:15")) == at("2026-12-06 00:15"))
        // Across New Year: 31 Dec 2026 is a Thursday.
        let day = thursday9()
        #expect(day.nextCollection(after: at("2026-12-31 09:01")) == at("2027-01-07 09:00"))
        // A Thursday-midnight bin day's reminder is still the evening before (Wednesday).
        let midnight = thursday9 { $0.hour = 0; $0.minute = 0 }
        #expect(midnight.reminder(for: at("2026-11-26 00:00")) == at("2026-11-25 18:00"))
    }

    // MARK: Clock changes

    @Test func staysAtNineOClockLocalAcrossTheSpringClockChange() throws {
        let day = thursday9()
        let before = try #require(day.nextCollection(after: at("2026-03-25 12:00")))
        let after = try #require(day.nextCollection(after: before))
        #expect(before == at("2026-03-26 09:00"))
        #expect(after == at("2026-04-02 09:00"))
        #expect(after.timeIntervalSince(before) == 7 * 86_400 - 3_600) // a week, less the lost hour
        #expect(london.component(.hour, from: after) == 9)
    }

    @Test func staysAtNineOClockLocalAcrossTheAutumnClockChange() throws {
        let day = thursday9()
        let before = try #require(day.nextCollection(after: at("2026-10-21 12:00")))
        let after = try #require(day.nextCollection(after: before))
        #expect(after.timeIntervalSince(before) == 7 * 86_400 + 3_600)
        #expect(london.component(.hour, from: after) == 9)
    }

    @Test func aTimeSkippedBySpringForwardBecomesTheNextRealTime() throws {
        // 01:30 doesn't exist in London on 29 March 2026.
        let day = thursday9 { $0.weekday = 1; $0.hour = 1; $0.minute = 30 }
        let time = try #require(day.nextCollection(after: at("2026-03-28 12:00")))
        #expect(london.isDate(time, inSameDayAs: at("2026-03-29 12:00")))
        #expect(london.component(.hour, from: time) == 2)
        #expect(london.component(.minute, from: time) == 0)
        // And it's due exactly once.
        var state = BinDayState(handledThrough: at("2026-03-28 12:00"), remindedThrough: at("2026-03-28 12:00"))
        #expect(day.due(now: time, state: state) == .binDay(time))
        state = BinDay.handled(.binDay(time), state: state, now: time)
        #expect(day.due(now: time.addingTimeInterval(3_600), state: state) == nil)
    }

    @Test func aTimeRepeatedByFallBackHappensOnceAtTheFirst() throws {
        // 01:30 happens twice in London on 25 October 2026; the first is 00:30 UTC.
        let day = thursday9 { $0.weekday = 1; $0.hour = 1; $0.minute = 30 }
        let time = try #require(day.nextCollection(after: at("2026-10-24 12:00")))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(utc.component(.hour, from: time) == 0)
        #expect(utc.component(.minute, from: time) == 30)
        var state = BinDayState(handledThrough: at("2026-10-24 12:00"), remindedThrough: at("2026-10-24 12:00"))
        state = BinDay.handled(.binDay(time), state: state, now: time)
        // An hour later the wall clock reads 01:30 again: not due a second time.
        #expect(day.due(now: time.addingTimeInterval(3_600), state: state) == nil)
        #expect(day.due(now: time.addingTimeInterval(3_660), state: state) == nil)
    }

    // MARK: Due

    @Test func dueOnceAtTheTimeThenNotAgain() {
        let day = thursday9()
        // Wednesday evening's reminder has been and gone.
        var state = BinDayState(handledThrough: at("2026-11-20 12:00"), remindedThrough: at("2026-11-25 18:00"))
        #expect(day.due(now: at("2026-11-26 08:59"), state: state) == nil)
        let now = at("2026-11-26 09:00")
        #expect(day.due(now: now, state: state) == .binDay(at("2026-11-26 09:00")))
        state = BinDay.handled(.binDay(at("2026-11-26 09:00")), state: state, now: now)
        #expect(day.due(now: at("2026-11-26 09:05"), state: state) == nil)
        #expect(day.due(now: at("2026-11-30 09:05"), state: state) == nil)
        #expect(day.due(now: at("2026-12-03 09:00"), state: state) == .binDay(at("2026-12-03 09:00")))
    }

    @Test func aMacAsleepThroughBinDayGetsItOnceOnWake() {
        let day = thursday9()
        let anchor = at("2026-11-20 12:00")
        var state = BinDayState(handledThrough: anchor, remindedThrough: anchor)
        // Asleep from Wednesday afternoon to Saturday morning.
        let wake = at("2026-11-28 08:00")
        #expect(day.due(now: wake, state: state) == .binDay(at("2026-11-26 09:00")))
        state = BinDay.handled(.binDay(at("2026-11-26 09:00")), state: state, now: wake)
        // Waking again later that day, or the next, doesn't repeat it.
        #expect(day.due(now: at("2026-11-28 14:00"), state: state) == nil)
        #expect(day.due(now: at("2026-11-29 09:00"), state: state) == nil)
    }

    @Test func asleepForThreeWeeksIsStillOnlyOneBinDay() {
        let day = thursday9()
        let anchor = at("2026-11-01 12:00")
        var state = BinDayState(handledThrough: anchor, remindedThrough: anchor)
        let wake = at("2026-11-27 10:00")
        // Only the most recent missed one, never a queue of them.
        #expect(day.due(now: wake, state: state) == .binDay(at("2026-11-26 09:00")))
        state = BinDay.handled(.binDay(at("2026-11-26 09:00")), state: state, now: wake)
        #expect(day.due(now: wake.addingTimeInterval(60), state: state) == nil)
    }

    @Test func offMeansNothingIsEverDue() {
        let day = thursday9 { $0.enabled = false }
        let anchor = at("2026-11-20 12:00")
        let state = BinDayState(handledThrough: anchor, remindedThrough: anchor)
        #expect(day.due(now: at("2026-11-26 09:00"), state: state) == nil)
        #expect(day.nextCheck(after: at("2026-11-26 09:00"), state: state) == nil)
    }

    @Test func anUnanchoredStateHasNothingDue() {
        // Defaults hand-edited to "enabled" with no state: never fire last week's bin day.
        #expect(thursday9().due(now: at("2026-11-27 10:00"), state: BinDayState()) == nil)
    }

    // MARK: Changing the schedule

    @Test func switchingOnAfterBinDayHasPassedWaitsForNextWeek() {
        let off = BinDaySchedule()
        var on = off
        on.enabled = true
        let now = at("2026-11-27 10:00") // Friday
        let state = BinDay.state(afterChanging: off, to: on, state: BinDayState(), now: now)
        let day = BinDay(schedule: on, calendar: london)
        #expect(day.due(now: now, state: state) == nil)
        #expect(day.nextCheck(after: now, state: state) == at("2026-12-02 18:00")) // Wednesday's reminder
        #expect(day.due(now: at("2026-12-03 09:00"), state: state) == .binDay(at("2026-12-03 09:00")))
    }

    @Test func movingBinDayEarlierInTheWeekToADayAlreadyGoneWaitsForNextWeek() {
        let old = BinDaySchedule(enabled: true) // Thursday
        var new = old
        new.weekday = 3 // Tuesday, already gone this week
        let now = at("2026-11-25 12:00") // Wednesday
        let anchor = at("2026-11-20 12:00")
        let state = BinDay.state(afterChanging: old, to: new,
                                 state: BinDayState(handledThrough: anchor, remindedThrough: anchor), now: now)
        let day = BinDay(schedule: new, calendar: london)
        #expect(day.due(now: now, state: state) == nil)
        #expect(day.nextCollection(after: now) == at("2026-12-01 09:00"))
    }

    @Test func movingBinDayLaterInTheWeekStillHappensThisWeek() {
        let old = BinDaySchedule(enabled: true)
        var new = old
        new.weekday = 7 // Saturday
        let now = at("2026-11-25 12:00")
        let state = BinDay.state(afterChanging: old, to: new, state: BinDayState(handledThrough: now, remindedThrough: now), now: now)
        let day = BinDay(schedule: new, calendar: london)
        #expect(day.due(now: at("2026-11-28 09:00"), state: state) == .binDay(at("2026-11-28 09:00")))
    }

    @Test func movingTheTimeLaterOnADayAlreadyHandledDoesntComeRoundTwice() {
        let old = BinDaySchedule(enabled: true)
        let anchor = at("2026-11-20 12:00")
        var state = BinDayState(handledThrough: anchor, remindedThrough: anchor)
        state = BinDay.handled(.binDay(at("2026-11-26 09:00")), state: state, now: at("2026-11-26 09:00"))
        var new = old
        new.hour = 11
        state = BinDay.state(afterChanging: old, to: new, state: state, now: at("2026-11-26 10:00"))
        let day = BinDay(schedule: new, calendar: london)
        #expect(day.due(now: at("2026-11-26 11:00"), state: state) == nil)
        #expect(day.due(now: at("2026-12-03 11:00"), state: state) == .binDay(at("2026-12-03 11:00")))
    }

    @Test func movingTheTimeLaterBeforeItsHappenedTodayStillHappensToday() {
        let old = BinDaySchedule(enabled: true)
        let anchor = at("2026-11-20 12:00")
        var new = old
        new.hour = 11
        let state = BinDay.state(afterChanging: old, to: new,
                                 state: BinDayState(handledThrough: anchor, remindedThrough: anchor), now: at("2026-11-26 08:00"))
        let day = BinDay(schedule: new, calendar: london)
        #expect(day.due(now: at("2026-11-26 09:00"), state: state) == nil)
        #expect(day.due(now: at("2026-11-26 11:00"), state: state) == .binDay(at("2026-11-26 11:00")))
    }

    @Test func togglingCollectAutomaticallyChangesNothingElse() {
        let old = BinDaySchedule(enabled: true)
        var new = old
        new.collectAutomatically = true
        let state = BinDayState(handledThrough: at("2026-11-20 12:00"), remindedThrough: at("2026-11-20 12:00"))
        #expect(BinDay.state(afterChanging: old, to: new, state: state, now: at("2026-11-26 10:00")) == state)
    }

    // MARK: Reminders

    @Test func reminderIsSixTheEveningBefore() {
        let day = thursday9()
        #expect(day.reminder(for: at("2026-11-26 09:00")) == at("2026-11-25 18:00"))
        #expect(day.nextReminder(after: at("2026-11-25 17:00")) == at("2026-11-25 18:00"))
        // Past Wednesday's reminder: next week's.
        #expect(day.nextReminder(after: at("2026-11-25 19:00")) == at("2026-12-02 18:00"))
        #expect(day.nextCheck(after: at("2026-11-25 19:00"),
                              state: BinDayState(handledThrough: at("2026-11-25 19:00"), remindedThrough: at("2026-11-25 19:00")))
                == at("2026-11-26 09:00"))
    }

    @Test func reminderIsDueOnceAndOnlyWhileBinDayIsAhead() {
        let day = thursday9()
        let anchor = at("2026-11-20 12:00")
        var state = BinDayState(handledThrough: anchor, remindedThrough: anchor)
        #expect(day.due(now: at("2026-11-25 17:59"), state: state) == nil)
        #expect(day.due(now: at("2026-11-25 18:00"), state: state) == .reminder(collection: at("2026-11-26 09:00")))
        // Slept through 18:00, woke at 07:00 on bin day: still worth a reminder.
        #expect(day.due(now: at("2026-11-26 07:00"), state: state) == .reminder(collection: at("2026-11-26 09:00")))
        state = BinDay.handled(.reminder(collection: at("2026-11-26 09:00")), state: state, now: at("2026-11-25 18:00"))
        #expect(day.due(now: at("2026-11-25 21:00"), state: state) == nil)
        #expect(day.due(now: at("2026-11-26 09:00"), state: state) == .binDay(at("2026-11-26 09:00")))
    }

    @Test func noReminderWhenTheyreOff() {
        let day = thursday9 { $0.remindEveningBefore = false }
        let anchor = at("2026-11-20 12:00")
        let state = BinDayState(handledThrough: anchor, remindedThrough: anchor)
        #expect(day.due(now: at("2026-11-25 18:00"), state: state) == nil)
        #expect(day.nextCheck(after: at("2026-11-25 12:00"), state: state) == at("2026-11-26 09:00"))
    }

    @Test func switchingRemindersOnAfterSixDoesntRemindStraightAway() {
        var old = BinDaySchedule(enabled: true)
        old.remindEveningBefore = false
        var new = old
        new.remindEveningBefore = true
        let anchor = at("2026-11-20 12:00")
        let now = at("2026-11-25 19:00")
        let state = BinDay.state(afterChanging: old, to: new,
                                 state: BinDayState(handledThrough: anchor, remindedThrough: anchor), now: now)
        #expect(state.handledThrough == anchor)
        #expect(BinDay(schedule: new, calendar: london).due(now: now, state: state) == nil)
    }

    @Test func aBinDayWinsOverAReminder() {
        let day = thursday9()
        let anchor = at("2026-11-18 12:00")
        let state = BinDayState(handledThrough: anchor, remindedThrough: anchor)
        // Asleep since the 18th, through the 26th's bin day and past the next reminder (2 Dec 18:00).
        #expect(day.due(now: at("2026-12-02 19:00"), state: state) == .binDay(at("2026-11-26 09:00")))
    }

    // MARK: Words

    @Test func descriptions() {
        let day = thursday9()
        let now = at("2026-11-24 12:00") // Tuesday
        #expect(day.describe(at("2026-11-24 15:00"), now: now) == "today at 15:00")
        #expect(day.describe(at("2026-11-25 09:00"), now: now) == "tomorrow at 9:00")
        #expect(day.describe(at("2026-11-26 09:00"), now: now) == "Thursday at 9:00")
        #expect(day.describe(at("2026-11-26 09:00"), now: now, style: .short) == "Thursday 9:00")
        #expect(day.describe(at("2026-11-26 09:00"), now: now, style: .day) == "Thursday")
        #expect(day.describe(at("2026-12-01 09:00"), now: now, style: .day) == "next Tuesday")
        #expect(day.describe(at("2026-11-23 09:00"), now: now, style: .day) == "yesterday")
        // Just before midnight, tomorrow is a few minutes away.
        #expect(day.describe(at("2026-11-26 00:05"), now: at("2026-11-25 23:55"), style: .day) == "tomorrow")
    }

    @Test func twelveHourClocksSayAMAndPM() {
        var cal = london
        cal.locale = Locale(identifier: "en_US")
        let day = BinDay(schedule: BinDaySchedule(enabled: true), calendar: cal)
        let text = day.describe(at("2026-11-26 09:00"), now: at("2026-11-26 07:00"))
        #expect(text.hasPrefix("today at 9:00"))
        #expect(text.hasSuffix("AM"))
    }

    @Test func weekdayNames() {
        #expect(BinDay.weekdayName(5, calendar: london) == "Thursday")
        #expect(BinDay.weekdayName(1, calendar: london) == "Sunday")
    }
}

@Suite struct PreferencesTests {
    func store() -> (PreferencesStore, UserDefaults, String) {
        let suite = testDefaultsSuite()
        let defaults = UserDefaults(suiteName: suite)!
        return (PreferencesStore(defaults: defaults), defaults, suite)
    }

    @Test func defaultsWhenNothingIsSaved() {
        let (prefs, defaults, suite) = store()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(prefs.binDay == BinDaySchedule())
        #expect(prefs.scan == ScanSettings())
        #expect(prefs.general == GeneralSettings())
        #expect(prefs.binDayState == BinDayState())
    }

    @Test func roundTrips() {
        let (prefs, defaults, suite) = store()
        defer { defaults.removePersistentDomain(forName: suite) }
        let schedule = BinDaySchedule(enabled: true, weekday: 2, hour: 7, minute: 45, collectAutomatically: true, remindEveningBefore: false)
        prefs.binDay = schedule
        prefs.scan = ScanSettings(downloadsAgeDays: 30, bigFileMinBytes: 1_000_000_000, bigFileAgeDays: 730, disabledBins: ["trash"])
        prefs.general = GeneralSettings(soundsOn: false, showMenuBarIcon: false, hintsShown: ["x"])
        prefs.binDayState = BinDayState(handledThrough: wholeSecond, remindedThrough: wholeSecond, lastBinDay: wholeSecond)
        let again = PreferencesStore(defaults: defaults)
        #expect(again.binDay == schedule)
        #expect(again.scan.disabledBins == ["trash"])
        #expect(again.scan.bigFileAgeDays == 730)
        #expect(again.general.hintsShown == ["x"])
        #expect(again.binDayState.lastBinDay == wholeSecond)
    }

    @Test func missingFieldsTakeTheirDefaultsAndJunkIsIgnored() {
        let (prefs, defaults, suite) = store()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data(#"{"enabled": true, "weekday": 99}"#.utf8), forKey: PreferencesStore.Key.binDay)
        #expect(prefs.binDay.enabled)
        #expect(prefs.binDay.weekday == 7) // clamped
        #expect(prefs.binDay.hour == 9)
        defaults.set(Data("not json".utf8), forKey: PreferencesStore.Key.scan)
        #expect(prefs.scan == ScanSettings())
    }

    @Test func anEnabledScheduleWithNoStateStartsCountingFromNow() {
        let (prefs, defaults, suite) = store()
        defer { defaults.removePersistentDomain(forName: suite) }
        prefs.binDay = BinDaySchedule(enabled: true)
        let state = prefs.loadBinDayState(now: wholeSecond)
        #expect(state.handledThrough == wholeSecond)
        #expect(state.remindedThrough == wholeSecond)
        #expect(prefs.binDayState.handledThrough == wholeSecond)
    }
}
