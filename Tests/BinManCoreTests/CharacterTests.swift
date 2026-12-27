import Foundation
import Testing
@testable import BinManCore

// MARK: - Voice

@Suite(.serialized) struct VoiceTests {
    static let counts = [0, 1, 2, 47, 1_000_000, Int(Int32.max)]
    static let sizes: [Int64] = [0, 1, 999, 52_000_000, 5_000_000_000, 25_000_000_000, 1_000_000_000_000_000, .max]

    /// Every variant of every line, gathered by calling each with awkward numbers.
    static func bubbleLines() -> [(key: String, options: [String])] {
        Lines.capturing {
            for c in counts {
                for b in sizes {
                    _ = Voice.putOut(count: c, kerbBytes: b)
                    _ = Voice.bigPutOut(count: c, kerbBytes: b)
                    _ = Voice.collected(b, count: c)
                    _ = Voice.collectionOutcome(moved: c, bytes: b, stuck: [.system, .needsFullDiskAccess, .running])
                    _ = Voice.collectionOutcome(moved: 0, bytes: b, stuck: Array(repeating: .needsFullDiskAccess, count: min(max(1, c), 50)))
                    _ = Voice.droppedOn(count: c, kerbBytes: b)
                    _ = Voice.binDayWaiting(count: c, bytes: b)
                    _ = Voice.proposalOnKerb(count: c, bytes: b)
                    _ = Voice.skipPartly(b, failures: c)
                }
                _ = Voice.kerbTidied(c)
                _ = Voice.putBack(count: c)
                _ = Voice.putBackPartly(restored: c, skipped: c)
                _ = Voice.proposalArrived(count: c)
                _ = Voice.droppedSome(added: c, refused: c, firstReason: "It's in the Trash already.")
                _ = Voice.shelfSummary(won: min(c, 13), of: 13)
            }
            for b in sizes {
                for s in sizes {
                    for first in [true, false] {
                        for quiet in [0, 3] { _ = Voice.scanDone(total: b, safe: s, firstScan: first, quietStreak: quiet) }
                    }
                }
                _ = Voice.binDone(b)
                _ = Voice.skipEmptied(b)
                _ = Voice.wince(bin: "Big files", bytes: b)
                _ = Voice.wince(bin: "Xcode", bytes: b, isXcode: true)
            }
            for name in ["a", "Taxes 2019", String(repeating: "Very long folder name ", count: 8)] {
                _ = Voice.kept(name)
                _ = Voice.rummageKept(name)
                _ = Voice.dropRefused(name, why: "It's in the Trash already.")
            }
            for t in Trophy.allCases { _ = Voice.trophyEarned(t) }
            for find in sampleFinds() { _ = Voice.rummage(find, binName: "Old downloads") }
            _ = Voice.scanStart; _ = Voice.binning; _ = Voice.thinking; _ = Voice.answered; _ = Voice.noSignal
            _ = Voice.pokedTooMuch; _ = Voice.seagullEasterEgg; _ = Voice.seagullLeaves; _ = Voice.asleep(); _ = Voice.wake
            _ = Voice.takenBackIn; _ = Voice.kerbEmpty(); _ = Voice.collecting(); _ = Voice.collectionFailed
            _ = Voice.putBackNothing; _ = Voice.keepUndone; _ = Voice.emptyingSkip; _ = Voice.haulsEmpty; _ = Voice.shelfEmpty
            _ = Voice.rummagePutOut; _ = Voice.rummageNotNow; _ = Voice.binDaySkipped
            _ = Voice.pickABinBody; _ = Voice.nothingToBin(); _ = Voice.measuringBin
            for v in ["0.10.0", "1.0", "12.345.6789-beta.12+build.99999"] { _ = Voice.updateAvailable(v) }
            _ = Voice.updateWaitsForLorry
            for v in ["0.10.0", "1.0", "12.345.6789-beta.12+build.99999"] { _ = Voice.parcelOpened(v) }
            for v in ["0.10.0", "12.345.6789-beta.12+build.99999"] {
                for h in [nil, "", "A bin for the AI tools.", String(repeating: "Very long headline ", count: 8)] as [String?] {
                    _ = Voice.updated(v, headline: h)
                }
            }
            for days in [0.0, 90, 400] { _ = Voice.askAgainLater(until: Date().addingTimeInterval(days * 86_400)) }
            _ = Voice.turnedDownEmpty
            for m in moments() { _ = Voice.greeting(m); _ = Voice.poke(m) }
            christmasLines()
            // New situations and small talk.
            for id in DialogueTests.binIDs + ["unknown"] {
                _ = Voice.binOpinion(id); _ = Voice.Talk.explain(binID: id); _ = Voice.Talk.tip(forBin: id)
            }
            _ = Voice.Talk.tip(forBin: nil)
            for name in ["a", "Taxes 2019", String(repeating: "Very long folder name ", count: 8)] {
                for year in [1970, 2019, 99_999] { _ = Voice.ancientFile(name, year: year) }
                for b in sizes {
                    _ = Voice.enormousFile(name, bytes: b)
                    _ = Voice.Talk.weekBiggest(name: name, bytes: b)
                    _ = Voice.Talk.roundBiggest(name: name, bytes: b)
                }
                for date in [nil, Date(timeIntervalSince1970: 0), Date()] as [Date?] { _ = Voice.Talk.weekOldest(name: name, modified: date) }
            }
            _ = Voice.Talk.roundBiggest(name: nil, bytes: 0)
            for c in counts {
                for b in sizes {
                    _ = Voice.Talk.todoBinDay(count: c, bytes: b); _ = Voice.Talk.todoKerb(count: c, bytes: b)
                    for last in [nil, Date(), Date().addingTimeInterval(-86_400), Date().addingTimeInterval(-86_400 * 40),
                                 Date().addingTimeInterval(-86_400 * 400)] as [Date?] {
                        _ = Voice.Talk.round(lifetime: b, hauls: c, last: last)
                    }
                }
            }
            for b in sizes { _ = Voice.Talk.todoSafe(b) }
            for on in [true, false] { _ = Voice.Talk.generalTip(binDayOn: on) }
            _ = Voice.fancyAChat; _ = Voice.replyDismissed; _ = Voice.replySnoozed; _ = Voice.replyStale
            let T = Voice.Talk.self
            for line in [T.menu, T.talkedOut, T.keepTip, T.roundThanks, T.seagulls, T.seagullsBad, T.seagullsLike, T.derivedData,
                         T.derivedDataSafe, T.derivedDataBig, T.vest, T.shell, T.vestSafety, T.twentyYears, T.twentyYearsChanged,
                         T.twentyYearsBored, T.headOffice, T.headOfficeSees, T.headOfficeSetup, T.weekQuiet, T.todoNoBinDay,
                         T.todoNothing] { _ = line }
        }
    }

    /// The seasonal variants, and the usual ones they're mixed with.
    static func christmasLines() {
        _ = Voice.asleep(.christmas); _ = Voice.nothingToBin(.christmas); _ = Voice.kerbEmpty(.christmas)
        _ = Voice.collecting(.christmas); _ = Voice.putBack(count: 2, .christmas); _ = Voice.hatOff
        for id in DialogueTests.binIDs { _ = Voice.binOpinion(id, .christmas) }
        let days: [Almanac.ChristmasDay?] = [nil, .eve, .day, .boxing, .after]
        for day in days {
            let moment = Moment(almanac: Almanac(season: .winter, occasion: .christmas, weather: .clear, christmasDay: day))
            _ = Voice.greeting(moment); _ = Voice.poke(moment)
        }
    }

    static func notes() -> [(key: String, options: [String])] {
        let notes = Lines.capturing {
            for c in counts {
                for b in sizes {
                    _ = Voice.binDayReminder(when: "tomorrow at 9:00", count: c, bytes: b)
                    _ = Voice.binDayAsk(count: c, bytes: b)
                    _ = Voice.binDayCollected(b, count: c)
                    _ = Voice.binDayOutcome(moved: c, bytes: b, stuck: [.system, .noPermission])
                }
            }
            _ = Voice.binDayCollectionFailed; _ = Voice.binDayNothingOut
            _ = Voice.stillHere(binDay: "Thursday 9:00")
        }
        // The partly-collected note isn't picked from variants, so add it by hand.
        return notes + counts.flatMap { c in sizes.map { ("partly", [Voice.binDayOutcome(moved: c, bytes: $0, stuck: [.system, .needsFullDiskAccess, .running]).body]) } }
    }

    static func sampleFinds() -> [RummageFind] {
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        func item(_ name: String, _ bytes: Int64) -> ScanItem {
            ScanItem(url: URL(fileURLWithPath: "/Users/me/Downloads/" + name), bytes: bytes, modified: old, sourceID: "downloads")
        }
        let long = String(repeating: "final FINAL ", count: 10) + "v2.docx"
        return [
            RummageFind(item: item("Firefox 120.0.dmg", 130_000_000), binID: "downloads", reason: .installerForInstalledApp("Firefox")),
            RummageFind(item: item(long, 1), binID: "downloads", reason: .installerForInstalledApp(String(repeating: "Long App Name ", count: 5))),
            RummageFind(item: item(long, 0), binID: "downloads", reason: .funnyName),
            RummageFind(item: item("x.pdf", 1), binID: "downloads", reason: .oldest),
            RummageFind(item: ScanItem(url: URL(fileURLWithPath: "/a"), bytes: .max, modified: nil, sourceID: "s"), binID: "bigfiles", reason: .oldest),
            RummageFind(item: item(long, .max), binID: "bigfiles", reason: .biggest),
        ]
    }

    /// Every month, every few hours, with and without each flag.
    static func moments() -> [Moment] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        var out: [Moment] = []
        for month in 1...12 {
            for day in [1, 5, 14, 21, 25, 31] {
                for hour in [2, 7, 14, 16, 20] {
                    guard let date = cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)) else { continue }
                    out.append(Moment(date: date, calendar: cal))
                    if day == 5 {
                        out.append(Moment(date: date, calendar: cal, firstVisit: true))
                        out.append(Moment(date: date, calendar: cal, daysAway: 40))
                        out.append(Moment(date: date, calendar: cal, daysAway: 8))
                        out.append(Moment(date: date, calendar: cal, binDayToday: true))
                        out.append(Moment(date: date, calendar: cal, binDayTomorrow: true))
                        out.append(Moment(date: date, calendar: cal, daysAway: 120))
                        out.append(Moment(date: date, calendar: cal, anniversaryYears: 1))
                        out.append(Moment(date: date, calendar: cal, anniversaryYears: 21))
                    }
                }
            }
        }
        // Easter Sunday 2026 is 5 April.
        out.append(Moment(date: cal.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 10))!, calendar: cal))
        return out
    }

    static func check(_ line: String, limit: Int, key: String) {
        #expect(!line.trimmingCharacters(in: .whitespaces).isEmpty, "\(key): empty line")
        #expect(line.count <= limit, "\(key): \(line.count) chars: \(line)")
        #expect(!line.contains("Optional("), "\(key): \(line)")
        #expect(!line.contains("1 things"), "\(key): \(line)")
        #expect(!line.contains("  "), "\(key): double space: \(line)")
        #expect(!line.contains(" ."), "\(key): \(line)")
        if let first = line.unicodeScalars.first {
            #expect(!CharacterSet.lowercaseLetters.contains(first), "\(key): starts lower case: \(line)")
        }
    }

    @Test func everyBubbleLineRendersAndFitsTheBubble() {
        let all = Self.bubbleLines()
        #expect(all.count > 500)
        var distinct = Set<String>()
        for (key, options) in all {
            for line in options {
                distinct.insert(line)
                Self.check(line, limit: Voice.bubbleLimit, key: key)
            }
        }
        // Plenty to say.
        #expect(distinct.count > 600)
    }

    @Test func everyNotificationRendersAndFits() {
        for (key, options) in Self.notes() {
            for line in options { Self.check(line, limit: Voice.noteLimit, key: key) }
        }
    }

    @Test func linesThatTalkHaveSeveralVariants() {
        // Anything he says often must have at least two ways of saying it.
        let often = Lines.capturing {
            _ = Voice.scanStart; _ = Voice.thinking; _ = Voice.answered; _ = Voice.poke(); _ = Voice.wake; _ = Voice.asleep()
            _ = Voice.putOut(count: 1, kerbBytes: 1); _ = Voice.putOut(count: 3, kerbBytes: 1); _ = Voice.takenBackIn
            _ = Voice.collected(1, count: 1); _ = Voice.kerbEmpty(); _ = Voice.greeting(); _ = Voice.scanDone(total: 9_000_000_000, safe: 6_000_000_000)
            _ = Voice.haulsEmpty; _ = Voice.rummagePutOut; _ = Voice.proposalArrived(count: 3)
            _ = Voice.nothingToBin(); _ = Voice.collecting(); _ = Voice.fancyAChat; _ = Voice.replyDismissed; _ = Voice.replySnoozed
            _ = Voice.replyStale; _ = Voice.collected(20_000_000_000, count: 9)
            for id in DialogueTests.binIDs { _ = Voice.binOpinion(id) }
            _ = Voice.ancientFile("x", year: 2001); _ = Voice.enormousFile("x", bytes: 1)
        }
        for (key, options) in often { #expect(Set(options).count >= 2, "\(key) has one variant") }
    }

    @Test func everyDayOfTheYearHasMoreThanOneGreeting() throws {
        // The test above only ever sees today's.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        let start = try #require(cal.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        for day in 0..<365 {
            for hour in [2, 9, 16, 21] {
                let date = try #require(cal.date(byAdding: DateComponents(day: day, hour: hour), to: start))
                let said = Lines.capturing { _ = Voice.greeting(Moment(date: date, calendar: cal)) }
                #expect(!said.isEmpty)
                for (_, options) in said { #expect(Set(options).count >= 2, "\(date): \(options)") }
            }
        }
    }

    @Test func runningGagsAreThere() {
        let everything = Self.bubbleLines().flatMap(\.options).joined(separator: "\n").lowercased()
        #expect(everything.contains("twenty years"))
        #expect(everything.contains("seagull"))
        #expect(everything.contains("deriveddata"))
    }

    @Test func greetingFollowsTheMoment() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        func at(_ m: Int, _ d: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
        let christmas = Lines.capturing { _ = Voice.greeting(Moment(date: at(12, 20, 10), calendar: cal)) }.flatMap(\.options)
        #expect(christmas.contains { $0.contains("Boxing Day") || $0.contains("tinsel") || $0.contains("Wrapping") })
        let away = Lines.capturing { _ = Voice.greeting(Moment(date: at(3, 3, 10), calendar: cal, daysAway: 60)) }.flatMap(\.options)
        #expect(away.contains { $0.contains("stranger") })
        // 2026-11-27 is a Friday.
        let friday = Lines.capturing { _ = Voice.greeting(Moment(date: at(11, 27, 15), calendar: cal)) }.flatMap(\.options)
        #expect(friday.allSatisfy { $0.contains("Friday") || $0.contains("weekend") })
        let eve = Lines.capturing { _ = Voice.greeting(Moment(date: at(11, 25, 19), calendar: cal, binDayTomorrow: true)) }.flatMap(\.options)
        #expect(eve.allSatisfy { $0.lowercased().contains("tomorrow") || $0.contains("eve") })
        let night = Lines.capturing { _ = Voice.greeting(Moment(date: at(3, 3, 2), calendar: cal)) }.flatMap(\.options)
        #expect(night.contains { $0.contains("late") || $0.contains("midnight") || $0.contains("Small hours") })
    }

    @Test func scanDoneKnowsHugeTinyFirstAndQuiet() {
        func options(_ body: () -> Void) -> [String] { Lines.capturing(body).flatMap(\.options) }
        #expect(options { _ = Voice.scanDone(total: 30_000_000_000, safe: 25_000_000_000) }.contains { $0.contains("lorry") || $0.contains("Blimey") || $0.contains("personal best") })
        #expect(options { _ = Voice.scanDone(total: 120_000_000, safe: 100_000_000) }.contains { $0.contains("Light week") || $0.contains("Barely") })
        #expect(options { _ = Voice.scanDone(total: 5, safe: 5, firstScan: true) }.allSatisfy { $0.contains("First") })
        #expect(options { _ = Voice.scanDone(total: 0, safe: 0, quietStreak: 4) }.contains { $0.contains("knitting") || $0.contains("again") })
    }

    // Here, not with `LineMemoryTests`: the other tests in this suite say this line too, through the
    // same shared memory, and a suite only keeps its own tests from running at the same time.
    @Test func voiceLinesDontRepeatBackToBack() {
        var last = ""
        for _ in 0..<200 {
            let line = Voice.takenBackIn
            #expect(line != last)
            last = line
        }
    }
}

@Suite(.serialized) struct LineMemoryTests {
    @Test func neverTheSameLineTwiceInARow() {
        let memory = LineMemory()
        let options = ["a", "b", "c"]
        var last = ""
        for _ in 0..<500 {
            let line = memory.pick("k", options)
            #expect(line != last)
            last = line
        }
    }

    @Test func evenWithLoadedDice() {
        // A die that always lands on the first option still can't repeat.
        let memory = LineMemory(random: { 0 })
        #expect(memory.pick("k", ["a", "b"]) == "a")
        #expect(memory.pick("k", ["a", "b"]) == "b")
        #expect(memory.pick("k", ["a", "b"]) == "a")
        // Separate remarks keep separate memories.
        #expect(memory.pick("other", ["a", "b"]) == "a")
    }

    @Test func oneOptionStillWorksAndNoneIsEmpty() {
        let memory = LineMemory()
        #expect(memory.pick("k", ["only"]) == "only")
        #expect(memory.pick("k", ["only"]) == "only")
        #expect(memory.pick("k", []) == "")
    }

    @Test func captureSeesEveryVariant() {
        let captured = Lines.capturing { _ = Voice.binning }
        #expect(captured.count == 1)
        #expect(Set(captured[0].options) == ["Snip snip…", "Into the lorry it goes…", "Heave… ho…"])
    }
}

// MARK: - Almanac

@Suite struct AlmanacTests {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }

    @Test func seasonsByMonthAndHemisphere() {
        #expect(Almanac.season(for: day(2026, 1, 10), calendar: cal) == .winter)
        #expect(Almanac.season(for: day(2026, 4, 10), calendar: cal) == .spring)
        #expect(Almanac.season(for: day(2026, 7, 10), calendar: cal) == .summer)
        #expect(Almanac.season(for: day(2026, 10, 10), calendar: cal) == .autumn)
        #expect(Almanac.season(for: day(2026, 12, 1), calendar: cal) == .winter)
        #expect(Almanac.season(for: day(2026, 7, 10), calendar: cal, southern: true) == .winter)
        #expect(Almanac.season(for: day(2026, 4, 10), calendar: cal, southern: true) == .autumn)
    }

    @Test func occasions() {
        #expect(Almanac.occasion(for: day(2026, 12, 1), calendar: cal) == .christmas)
        #expect(Almanac.occasion(for: day(2026, 12, 25), calendar: cal) == .christmas)
        #expect(Almanac.occasion(for: day(2026, 12, 27), calendar: cal) == .christmas)
        #expect(Almanac.occasion(for: day(2026, 12, 28), calendar: cal) == nil)
        #expect(Almanac.occasion(for: day(2026, 12, 31), calendar: cal) == .newYear)
        #expect(Almanac.occasion(for: day(2027, 1, 1), calendar: cal) == .newYear)
        #expect(Almanac.occasion(for: day(2026, 1, 2), calendar: cal) == nil)
        #expect(Almanac.occasion(for: day(2026, 10, 31), calendar: cal) == .halloween)
        #expect(Almanac.occasion(for: day(2026, 10, 24), calendar: cal) == nil)
        #expect(Almanac.occasion(for: day(2026, 11, 5), calendar: cal) == .bonfireNight)
        #expect(Almanac.occasion(for: day(2026, 2, 14), calendar: cal) == .valentines)
        #expect(Almanac.occasion(for: day(2026, 6, 21), calendar: cal) == .midsummer)
        #expect(Almanac.occasion(for: day(2026, 11, 27), calendar: cal) == nil)
    }

    @Test func easterFromGoodFridayToEasterMonday() {
        // Known Easter Sundays.
        for (y, m, d) in [(2024, 3, 31), (2025, 4, 20), (2026, 4, 5), (2027, 3, 28), (2038, 4, 25)] {
            let easter = Almanac.easterSunday(year: y, calendar: cal)!
            #expect(cal.dateComponents([.month, .day], from: easter) == DateComponents(month: m, day: d))
        }
        #expect(Almanac.occasion(for: day(2026, 4, 3), calendar: cal) == .easter)  // Good Friday
        #expect(Almanac.occasion(for: day(2026, 4, 6), calendar: cal) == .easter)  // Easter Monday
        #expect(Almanac.occasion(for: day(2026, 4, 2), calendar: cal) == nil)
        #expect(Almanac.occasion(for: day(2026, 4, 7), calendar: cal) == nil)
    }

    @Test func weatherIsSteadyAllDayAndSuitsTheSeason() {
        let morning = cal.date(from: DateComponents(year: 2026, month: 1, day: 9, hour: 7))!
        let night = cal.date(from: DateComponents(year: 2026, month: 1, day: 9, hour: 23))!
        #expect(Almanac.dayRoll(morning, calendar: cal) == Almanac.dayRoll(night, calendar: cal))
        var seen: [Almanac.Season: Set<Almanac.Weather>] = [:]
        var clear = 0, total = 0
        for offset in 0..<730 {
            let date = cal.date(byAdding: .day, value: offset, to: day(2026, 1, 1))!
            let a = Almanac(date: date, calendar: cal, southern: false)
            seen[a.season, default: []].insert(a.weather)
            total += 1
            if a.weather == .clear { clear += 1 }
        }
        #expect(seen[.summer]!.isSubset(of: [.clear, .rain]))
        #expect(!seen[.summer]!.contains(.snow))
        #expect(seen[.winter]!.contains(.snow) && seen[.winter]!.contains(.frost))
        #expect(seen[.spring]!.contains(.blossom))
        #expect(seen[.autumn]!.contains(.leaves))
        #expect(!seen[.autumn]!.contains(.snow) && !seen[.spring]!.contains(.snow))
        // Most days are plain, so the extras stay a treat.
        #expect(Double(clear) / Double(total) > 0.3)
    }
}

// MARK: - Christmas

@Suite struct ChristmasTests {
    func calendar(_ zone: String, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: identifier)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    func at(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, _ s: Int = 0) -> Date {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = cal.timeZone
        return g.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    @Test func fromThe29thOfNovemberToThe27thOfDecember() {
        let cal = calendar("Europe/London")
        for year in [2024, 2025, 2026, 2027, 2028, 2100] {
            #expect(Almanac.occasion(for: at(cal, year, 11, 28), calendar: cal) == nil)
            #expect(Almanac.occasion(for: at(cal, year, 11, 29), calendar: cal) == .christmas)
            #expect(Almanac.occasion(for: at(cal, year, 12, 27), calendar: cal) == .christmas)
            #expect(Almanac.occasion(for: at(cal, year, 12, 28), calendar: cal) == nil)
            // 29 days, and nothing else falls in them.
            let days = (0..<365).filter { Almanac.occasion(for: cal.date(byAdding: .day, value: $0, to: at(cal, year, 1, 1))!, calendar: cal) == .christmas }
            #expect(days.count == 29)
            #expect(days.last! - days.first! == 28)
        }
    }

    @Test func itTurnsOverAtMidnightWhereYouAre() {
        for zone in ["Europe/London", "Pacific/Auckland", "America/Los_Angeles", "Asia/Kolkata", "Pacific/Kiritimati"] {
            let cal = calendar(zone)
            #expect(Almanac.occasion(for: at(cal, 2026, 11, 28, 23, 59, 59), calendar: cal) == nil)
            #expect(Almanac.occasion(for: at(cal, 2026, 11, 29, 0, 0, 0), calendar: cal) == .christmas)
            #expect(Almanac.occasion(for: at(cal, 2026, 12, 27, 23, 59, 59), calendar: cal) == .christmas)
            #expect(Almanac.occasion(for: at(cal, 2026, 12, 28, 0, 0, 0), calendar: cal) == nil)
        }
        // The same instant: already the 29th in Auckland, still the 28th in Los Angeles.
        let auckland = calendar("Pacific/Auckland"), la = calendar("America/Los_Angeles")
        let instant = at(auckland, 2026, 11, 29, 8)
        #expect(Almanac.occasion(for: instant, calendar: auckland) == .christmas)
        #expect(Almanac.occasion(for: instant, calendar: la) == nil)
    }

    @Test func the25thIsThe25thWhateverCalendarTheMacKeeps() {
        for identifier in [Calendar.Identifier.buddhist, .hebrew, .islamicUmmAlQura, .japanese, .persian] {
            let cal = calendar("Europe/London", identifier)
            #expect(Almanac.occasion(for: at(cal, 2026, 12, 25), calendar: cal) == .christmas)
            #expect(Almanac.christmasDay(for: at(cal, 2026, 12, 25), calendar: cal) == .day)
            #expect(Almanac.occasion(for: at(cal, 2026, 4, 5), calendar: cal) == .easter)
            #expect(Almanac.season(for: at(cal, 2026, 7, 1), calendar: cal) == .summer)
        }
    }

    @Test func snowLiesUpNorthAndFallsNowAndThen() {
        let cal = calendar("Europe/London")
        var falling = 0, total = 0
        for year in 2024..<2054 {
            for offset in 0..<29 {
                let date = cal.date(byAdding: .day, value: offset, to: at(cal, year, 11, 29))!
                let a = Almanac(date: date, calendar: cal, southern: false)
                #expect(a.isChristmas && a.snowLies && a.season == .winter)
                #expect([.snow, .frost, .clear].contains(a.weather)) // never rain or leaves on it
                if a.christmasDay == .eve || a.christmasDay == .day {
                    #expect(a.weather == .snow)
                } else {
                    total += 1
                    if a.weather == .snow { falling += 1 }
                }
            }
        }
        #expect((0.25...0.42).contains(Double(falling) / Double(total)))
    }

    @Test func downSouthItIsSummer() {
        let cal = calendar("Australia/Sydney")
        for offset in 0..<29 {
            let a = Almanac(date: cal.date(byAdding: .day, value: offset, to: at(cal, 2026, 11, 29))!, calendar: cal, southern: true)
            #expect(a.isChristmas)
            #expect(!a.snowLies && a.weather != .snow && a.weather != .frost)
            #expect(a.season == (offset < 2 ? .spring : .summer))
        }
        #expect(Almanac(date: at(cal, 2026, 12, 25), calendar: cal, southern: true).christmasDay == .day)
    }

    @Test func switchedOffThereAreNoOccasionsAtAll() {
        let cal = calendar("Europe/London")
        for offset in 0..<365 {
            let date = cal.date(byAdding: .day, value: offset, to: at(cal, 2026, 1, 1))!
            let off = Almanac(date: date, calendar: cal, southern: false, dressUp: false)
            #expect(off.occasion == nil && off.christmasDay == nil && !off.isChristmas && !off.snowLies)
            // The ordinary season and weather, as if the occasion weren't there.
            let season = Almanac.season(for: date, calendar: cal)
            #expect(off.season == season && off.weather == Almanac.weather(for: date, season: season, calendar: cal))
        }
        // And none of the lines.
        let off = Moment(date: at(cal, 2026, 12, 25), calendar: cal,
                         almanac: Almanac(date: at(cal, 2026, 12, 25), calendar: cal, southern: false, dressUp: false))
        let said = Lines.capturing { _ = Voice.greeting(off); _ = Voice.poke(off); _ = Voice.asleep(nil) }.flatMap(\.options)
        #expect(Set(said).isDisjoint(with: Set(Self.seasonal())))
    }

    static func seasonal() -> [String] {
        let c = Voice.Christmas.self
        var all: [String] = c.greetings + c.day
        for day in [Almanac.ChristmasDay.eve, .boxing, .after] { all += c.greetings(for: day) }
        for id in DialogueTests.binIDs { all += c.lid(id) }
        all += c.collecting
        all += c.putBack
        all += c.asleep
        all += c.poke
        all += c.empty
        all += c.kerb
        return all
    }

    @Test func thirtyOddLinesAndNoneOfThemTwice() {
        let all = Self.seasonal()
        #expect(all.count == Set(all).count)
        #expect(all.count == 35) // change it when you add or drop one
        // Never on the bins where the line says to be careful.
        for id in ["backups", "bigfiles", "trash", CleanupCategory.movedOutID] { #expect(Voice.Christmas.lid(id).isEmpty) }
        // Lids that say it's safe still say so.
        for id in ["caches", "logs", "xcode"] { #expect(Voice.Christmas.lid(id).allSatisfy { $0.contains("Safe to bin") }) }
    }

    @Test func aboutOneInThreeIsSeasonal() {
        let memory = LineMemory()
        let hits = (0..<6000).count { _ in memory.chance(1.0 / 3) }
        #expect((1700...2300).contains(hits))
        // Through the real thing: the shared memory's dice, so only that both kinds turn up.
        let seasonal = Set(Voice.Christmas.asleep)
        let said = (0..<300).map { _ in Voice.asleep(.christmas) }
        let festive = said.count { seasonal.contains($0) }
        #expect((50...160).contains(festive))
        #expect((0..<50).allSatisfy { _ in !seasonal.contains(Voice.asleep()) })
    }

    @Test func christmasDayHasItsOwnGreetingEvenOnBinDay() {
        let a = Almanac(season: .winter, occasion: .christmas, weather: .snow, christmasDay: .day)
        for m in [Moment(almanac: a), Moment(daysAway: 40, almanac: a), Moment(binDayToday: true, almanac: a)] {
            #expect(Voice.greeting(m).hasPrefix("Merry Christmas"))
        }
        #expect(!Voice.greeting(Moment(firstVisit: true, almanac: a)).hasPrefix("Merry"))
    }

    @Test func warningsAndNumbersAreTheSameAllYear() {
        // Nothing that carries an outcome, a size or a refusal takes an occasion, so it can't change.
        let said = Lines.capturing {
            _ = Voice.collected(1, count: 1); _ = Voice.collectionFailed; _ = Voice.putOut(count: 2, kerbBytes: 5)
            _ = Voice.emptyingSkip; _ = Voice.skipEmptied(9); _ = Voice.binOpinion("trash", .christmas); _ = Voice.binOpinion("backups", .christmas)
        }.flatMap(\.options)
        #expect(Set(said).isDisjoint(with: Set(Self.seasonal())))
    }

    @Test func theSettingIsOnUnlessSwitchedOffAndSurvivesOldFiles() throws {
        let old = #"{"soundsOn":true,"offerReplies":false}"#.data(using: .utf8)!
        #expect(try JSONDecoder().decode(GeneralSettings.self, from: old).dressUp)
        let odd = #"{"soundsOn":true,"dressUp":"maybe"}"#.data(using: .utf8)!
        #expect(try JSONDecoder().decode(GeneralSettings.self, from: odd).dressUp)
        let off = GeneralSettings(dressUp: false)
        #expect(try JSONDecoder().decode(GeneralSettings.self, from: JSONEncoder().encode(off)) == off)
    }

    @Test func theChatSaysWhatIsSent() {
        // What PRIVACY.md lists: what you type, the opening note, and names, sizes and dates.
        for part in ["What you type", "short summary", "names, sizes and dates", "go to Claude", "Never what's inside your files"] {
            #expect(Voice.chatEmptyBody.contains(part))
        }
    }
}

// MARK: - Trophies

@Suite struct TrophyTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        c.firstWeekday = 2
        return c
    }()
    let gb: Int64 = 1_000_000_000

    func date(_ m: Int, _ d: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }

    func haul(_ sizes: [Int64], _ when: Date, trigger: Haul.Trigger = .manual, bin: String = "caches", restored: Bool = false) -> Haul {
        Haul(date: when, trigger: trigger, items: sizes.enumerated().map {
            Haul.Item(originalPath: "/u/i\($0.offset)", bytes: $0.element, trashPath: nil, binID: bin, restored: restored)
        })
    }

    func won(_ history: HaulHistory) -> [Trophy: TrophyAward] {
        Dictionary(uniqueKeysWithValues: TrophyShelf.awards(history: history, calendar: cal).map { ($0.trophy, $0) })
    }

    @Test func nothingYet() {
        #expect(TrophyShelf.awards(history: HaulHistory(directory: nil), calendar: cal).isEmpty)
    }

    @Test func firstHaulAndGigabytesWithTheDatesTheyHappened() {
        var h = HaulHistory(directory: nil)
        h.record(haul([400_000_000], date(1, 5)))
        h.record(haul([700_000_000], date(1, 12)))
        h.record(haul([3 * gb, 3 * gb, 3 * gb], date(2, 1)))
        let w = won(h)
        #expect(w[.firstHaul]?.date == date(1, 5))
        #expect(w[.oneGig]?.date == date(1, 12))
        #expect(w[.tenGigs]?.date == date(2, 1))
        #expect(w[.fiftyGigs] == nil)
        #expect(w[.whopper] == nil)
    }

    @Test func putBackDoesntCount() {
        var h = HaulHistory(directory: nil)
        let first = haul([2 * gb], date(1, 5))
        h.record(first)
        h.markRestored(haulID: first.id, originalPaths: ["/u/i0"])
        #expect(won(h)[.firstHaul] == nil)
        #expect(won(h)[.oneGig] == nil)
    }

    @Test func singleHaulFeats() {
        var h = HaulHistory(directory: nil)
        h.record(haul([6 * gb, 1], date(3, 1)))
        h.record(haul(Array(repeating: 1000, count: 120), date(3, 2)))
        h.record(haul([3 * gb, 3 * gb], date(3, 3), bin: "xcode"))
        h.record(haul([10], date(3, 4, 2)))
        let w = won(h)
        #expect(w[.whopper]?.date == date(3, 1))
        #expect(w[.whopper]?.detail?.contains("6 GB") == true)
        #expect(w[.clearOut]?.date == date(3, 2))
        #expect(w[.rubble]?.date == date(3, 3))
        #expect(w[.nightShift]?.date == date(3, 4, 2))
        // 99 items isn't a clear-out; 4.9 GB isn't a whopper.
        var close = HaulHistory(directory: nil)
        close.record(haul(Array(repeating: 1, count: 99), date(3, 1)))
        close.record(haul([4_900_000_000], date(3, 2), bin: "xcode"))
        #expect(won(close)[.clearOut] == nil)
        #expect(won(close)[.whopper] == nil)
        #expect(won(close)[.rubble] == nil)
    }

    @Test func binDaysAndStreaks() {
        var h = HaulHistory(directory: nil)
        // Thursdays: 5, 12, 19 Nov, then a gap, then 3, 10, 17, 24 Dec.
        for d in [5, 12, 19] { h.record(haul([1], date(11, d), trigger: .binDay)) }
        #expect(won(h)[.firstBinDay]?.date == date(11, 5))
        #expect(won(h)[.streak] == nil)
        for d in [3, 10, 17] { h.record(haul([1], date(12, d), trigger: .binDay)) }
        #expect(won(h)[.streak] == nil)
        // Two in the same week count once.
        h.record(haul([1], date(12, 18), trigger: .binDay))
        #expect(won(h)[.streak] == nil)
        h.record(haul([1], date(12, 24), trigger: .binDay))
        #expect(won(h)[.streak]?.date == date(12, 24))
        // Manual collections don't make a streak.
        var manual = HaulHistory(directory: nil)
        for d in [5, 12, 19, 26] { manual.record(haul([1], date(11, d))) }
        #expect(won(manual)[.streak] == nil)
        #expect(won(manual)[.firstBinDay] == nil)
    }

    @Test func eventsEarnTheSkipAndTheTreasure() throws {
        let dir = try TempDir()
        var h = HaulHistory(directory: dir.url)
        h.note(HaulEvent(kind: .findKept, date: date(4, 1), name: "keep.pdf"))
        #expect(won(h)[.treasure] == nil)
        h.note(HaulEvent(kind: .skipEmptied, date: date(4, 2), bytes: 3 * gb))
        h.note(HaulEvent(kind: .findPutOut, date: date(4, 3), bytes: 5, name: "old.dmg"))
        try h.save()
        // Survives a reload (and so a reinstall that keeps Application Support).
        let again = HaulHistory(directory: dir.url)
        #expect(again.events.count == 3)
        let w = won(again)
        #expect(w[.skipTipper]?.date == date(4, 2))
        #expect(w[.treasure]?.detail == "old.dmg")
    }

    @Test func oldFilesWithoutEventsStillLoad() throws {
        let dir = try TempDir()
        let json = """
        {"schemaVersion":1,"savedAt":"2026-01-01T00:00:00Z","lifetime":{"bytes":5,"items":1,"hauls":1},
         "importedLegacy":true,"hauls":[]}
        """
        try json.write(to: dir.path(HaulHistory.fileName), atomically: true, encoding: .utf8)
        let h = HaulHistory(directory: dir.url)
        #expect(h.loadProblem == nil)
        #expect(h.events.isEmpty)
        #expect(h.lifetime.bytes == 5)
    }

    @Test func longTimeUsersGetTheirOldTrophiesUndated() {
        // The old tally (or trimmed hauls) already passed 10 GB before the hauls we still hold.
        var h = HaulHistory(directory: nil)
        h.importLegacy(bytes: 12 * gb, rounds: 7)
        h.record(haul([40 * gb], date(5, 1)))
        let w = won(h)
        #expect(w[.firstHaul] != nil && w[.firstHaul]?.date == nil)
        #expect(w[.oneGig]?.date == nil)
        #expect(w[.tenGigs]?.date == nil)
        #expect(w[.fiftyGigs]?.date == date(5, 1))
        #expect(w[.hundredGigs] == nil)
    }

    @Test func shelfOrderAndNewOnes() {
        var h = HaulHistory(directory: nil)
        h.record(haul([2 * gb], date(1, 1), trigger: .binDay))
        let awards = TrophyShelf.awards(history: h, calendar: cal)
        #expect(awards.map(\.trophy) == [.firstHaul, .oneGig, .firstBinDay])
        let fresh = TrophyShelf.newlyEarned(before: [.firstHaul], now: awards)
        #expect(fresh.map(\.trophy) == [.oneGig, .firstBinDay])
    }

    @Test func everyTrophyHasWords() {
        for t in Trophy.allCases {
            #expect(!t.name.isEmpty && !t.hint.isEmpty && !t.story.isEmpty)
            #expect(t.story.count <= Voice.bubbleLimit, "\(t): \(t.story)")
        }
    }
}

// MARK: - Rummage finds

@Suite struct RummageTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let downloads = CleanupCategory.catalog(home: URL(fileURLWithPath: "/Users/me")).first { $0.id == "downloads" }!
    let bigfiles = CleanupCategory.catalog(home: URL(fileURLWithPath: "/Users/me")).first { $0.id == "bigfiles" }!
    let caches = CleanupCategory.catalog(home: URL(fileURLWithPath: "/Users/me")).first { $0.id == "caches" }!

    func item(_ name: String, _ bytes: Int64, daysOld: Double = 10, in dir: String = "Downloads") -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: "/Users/me/\(dir)/\(name)"), bytes: bytes,
                 modified: now.addingTimeInterval(-daysOld * 86_400), sourceID: "x")
    }

    @Test func frequency() {
        #expect(!Rummage.shouldOffer(.never, lastOffered: nil, offeredThisSession: false, now: now))
        #expect(Rummage.shouldOffer(.often, lastOffered: now, offeredThisSession: false, now: now))
        #expect(!Rummage.shouldOffer(.often, lastOffered: nil, offeredThisSession: true, now: now))
        #expect(Rummage.shouldOffer(.sometimes, lastOffered: nil, offeredThisSession: false, now: now))
        #expect(!Rummage.shouldOffer(.sometimes, lastOffered: now.addingTimeInterval(-2 * 86_400), offeredThisSession: false, now: now))
        #expect(Rummage.shouldOffer(.sometimes, lastOffered: now.addingTimeInterval(-4 * 86_400), offeredThisSession: false, now: now))
    }

    @Test func funnyNames() {
        for name in ["Essay final FINAL.docx", "report_final_final_v2.pdf", "Untitled 3.mov", "New Folder.zip",
                     "asdfgh.txt", "invoice (4).pdf", "copy of copy of plan.key", "DO NOT DELETE.zip"] {
            #expect(Rummage.hasFunnyName(name), "\(name)")
        }
        for name in ["Final Cut Pro.dmg", "invoice (1).pdf", "template.zip", "photos.zip", "final.pdf", "Finale.mp3"] {
            #expect(!Rummage.hasFunnyName(name), "\(name)")
        }
    }

    @Test func installersForAppsAlreadyInstalled() {
        let apps: Set<String> = ["Firefox", "Visual Studio Code", "Zoom", "Slack"]
        let norm = Set(apps.map(Rummage.normalizedAppName))
        #expect(Rummage.installedApp(for: "Firefox 120.0.dmg", apps: norm, original: apps) == "Firefox")
        #expect(Rummage.installedApp(for: "VSCode-darwin-universal.zip", apps: norm, original: apps) == nil)
        #expect(Rummage.installedApp(for: "Slack-4.36.140-macOS.dmg", apps: norm, original: apps) == "Slack")
        #expect(Rummage.installedApp(for: "Visual Studio Code.zip", apps: norm, original: apps) == "Visual Studio Code")
        #expect(Rummage.installedApp(for: "Firefox notes.txt", apps: norm, original: apps) == nil)
        #expect(Rummage.installedApp(for: "Blender-4.1.dmg", apps: norm, original: apps) == nil)
        // Too short to trust.
        #expect(Rummage.installedApp(for: "Zoom.pkg", apps: norm, original: apps) == "Zoom")
    }

    @Test func candidatesSkipKerbSeenTrashAndCaches() {
        let results = [
            ScanResult(category: caches, items: [item("Untitled cache", 9_000_000_000, in: "Library/Caches")]),
            ScanResult(category: downloads, items: [
                item("Firefox 120.0.dmg", 130_000_000),
                item("thesis final FINAL.docx", 2_000_000),
                item("ancient.pdf", 1_000, daysOld: 1500),
                item("older-but-out.pdf", 1_000, daysOld: 2000),
                item("seen.zip", 1_000, daysOld: 3000),
            ]),
            ScanResult(category: bigfiles, items: [item("Recording.mov", 4_000_000_000, daysOld: 400, in: "Movies")]),
        ]
        let finds = Rummage.candidates(in: results, installedApps: ["Firefox"], seen: ["/Users/me/Downloads/seen.zip"],
                                       isOut: { $0.lastPathComponent == "older-but-out.pdf" }, now: now)
        #expect(finds.map(\.item.name) == ["Firefox 120.0.dmg", "thesis final FINAL.docx", "ancient.pdf", "Recording.mov"])
        #expect(finds[0].reason == .installerForInstalledApp("Firefox"))
        #expect(finds[2].reason == .oldest)
        #expect(finds[3].reason == .biggest)
        #expect(!finds.contains { $0.binID == "caches" })
    }

    @Test func boringStreetsHaveNoFinds() {
        let results = [ScanResult(category: downloads, items: [item("photo.jpg", 3_000_000, daysOld: 40)])]
        #expect(Rummage.candidates(in: results, installedApps: [], seen: [], isOut: { _ in false }, now: now).isEmpty)
        #expect(Rummage.pick(in: [], installedApps: [], seen: [], isOut: { _ in false }, now: now) == nil)
    }

    @Test func pickRotatesThroughTheKinds() {
        let results = [ScanResult(category: downloads, items: [
            item("Firefox 1.dmg", 100), item("Untitled.txt", 50), item("old.pdf", 10, daysOld: 900),
        ])]
        let kinds = (0..<3).compactMap {
            Rummage.pick(in: results, installedApps: ["Firefox"], seen: [], isOut: { _ in false }, now: now, turn: $0)?.item.name
        }
        #expect(kinds == ["Firefox 1.dmg", "Untitled.txt", "old.pdf"])
    }
}

// MARK: - Lorry

@Suite struct LorryRouteTests {
    @Test func alwaysWithinBudgetAndEndsOffTheStreet() {
        for cols in [187, 215, 400] {
            for n in 0...8 {
                let stops = (0..<n).map { 14 + $0 * (cols - 40) / 8 }
                let route = LorryRoute(stopColumns: stops, streetCols: cols, lorryLength: 46)
                #expect(route.duration <= LorryRoute.budget + 0.001, "cols \(cols) stops \(n): \(route.duration)")
                #expect(route.state(at: route.duration + 0.01).finished)
                #expect(route.state(at: 0).x == -46)
                #expect(route.state(at: 0).done == 0)
            }
        }
    }

    @Test func stopsAtEachBinInOrder() {
        let route = LorryRoute(stopColumns: [120, 20, 70], streetCols: 215, lorryLength: 46)
        #expect(route.stops == [20, 70, 120])
        #expect(route.stopTime > 0.1)
        var parked: [Int] = []
        var lastX = -100.0
        for step in 0...400 {
            let s = route.state(at: Double(step) / 400 * route.duration)
            #expect(s.x >= lastX)  // never reverses
            lastX = s.x
            if let p = s.parkedAt {
                #expect(s.x == route.stops[p])
                if parked.last != p { parked.append(p) }
            }
        }
        #expect(parked == [0, 1, 2])
        #expect(route.state(at: route.duration).done == 3)
    }

    @Test func noBagsJustDrivesThrough() {
        let route = LorryRoute(stopColumns: [], streetCols: 215, lorryLength: 46)
        #expect(route.stopTime == 0)
        #expect(route.duration < 2.5)
        #expect(route.state(at: route.duration / 2).parkedAt == nil)
    }
}

// MARK: - Sound

@Suite struct ChiptuneTests {
    @Test func everyEffectIsShortQuietAndClickFree() {
        for effect in SoundEffect.allCases {
            let samples = Chiptune.render(effect)
            let stats = Chiptune.stats(samples)
            let maxLength = effect == .lorry ? 3.6 : effect == .snore ? 1.6 : 1.2
            #expect(stats.duration > 0.05 && stats.duration <= maxLength, "\(effect): \(stats.duration)s")
            // Never louder than its own ceiling, and nothing anywhere near full scale (-9 dBFS or quieter).
            #expect(stats.peak <= effect.peak + 0.0001, "\(effect): peak \(stats.peak)")
            #expect(stats.peakDBFS <= -9, "\(effect)")
            #expect(stats.peak > effect.peak * 0.9, "\(effect) didn't reach its level")
            // Starts and ends at silence: no pop.
            #expect(abs(stats.firstSample) < 0.001 && abs(stats.lastSample) < 0.001, "\(effect)")
            #expect(samples.allSatisfy { $0.isFinite })
        }
    }

    @Test func theSnoreIsTheQuietest() {
        let peaks = Dictionary(uniqueKeysWithValues: SoundEffect.allCases.map { ($0, Chiptune.stats(Chiptune.render($0)).peak) })
        #expect(peaks[.snore]! < peaks.values.filter { $0 != peaks[.snore]! }.min()!)
        #expect(peaks[.unsnip]! < peaks[.snip]!)
    }

    @Test func wavHeader() {
        let data = Chiptune.wav([0, 0.5, -0.5, 1])
        #expect(data.count == 44 + 8)
        #expect(String(data: data.prefix(4), encoding: .ascii) == "RIFF")
        #expect(String(data: data[8..<12], encoding: .ascii) == "WAVE")
        #expect(data[22] == 1) // mono
    }

    @Test func renderingIsRepeatable() {
        #expect(Chiptune.render(.snip) == Chiptune.render(.snip))
    }
}

// MARK: - Preferences

@Suite struct CharacterPreferencesTests {
    @Test func oldGeneralSettingsGetTheNewDefaults() throws {
        let old = #"{"soundsOn":false,"showMenuBarIcon":true,"hintsShown":["x"]}"#.data(using: .utf8)!
        let g = try JSONDecoder().decode(GeneralSettings.self, from: old)
        #expect(g.soundsOn == false)
        #expect(g.soundVolume == GeneralSettings().soundVolume)
        #expect(g.dockBadge == true)
        #expect(g.rummage == .sometimes)
        #expect(g.hintsShown == ["x"])
        #expect(GeneralSettings(soundVolume: 7).soundVolume == 1)
    }

    @Test func characterStateRoundTripsAndCaps() throws {
        let suite = testDefaultsSuite()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        #expect(store.character == CharacterState())
        var state = CharacterState(onboarded: true, scansFinished: 3, trophiesSeen: ["firstHaul"])
        for i in 0..<(CharacterState.seenCap + 20) { state.markSeen("/p\(i)") }
        state.markSeen("/p25")
        store.character = state
        let back = store.character
        #expect(back.onboarded)
        #expect(back.trophiesSeen == ["firstHaul"])
        #expect(back.rummageSeen.count == CharacterState.seenCap)
        #expect(back.rummageSeen.last == "/p25")
    }
}
