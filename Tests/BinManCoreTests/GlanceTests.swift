import Foundation
import Testing
@testable import BinManCore

@Suite("The menu bar glance")
struct GlanceTests {
    let gb: Int64 = 1_000_000_000
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func freeSpaceIsWholeGigabytes() {
        #expect(Glance.roughly(119_310_000_000) == (119 * gb).bytesString)
        #expect(Glance.roughly(119_500_000_000) == (120 * gb).bytesString)
        #expect(Glance.roughly(gb) == gb.bytesString)
        #expect(Glance.roughly(999_600_000_000) == (1000 * gb).bytesString)
        #expect(Glance.roughly(1_240_000_000_000) == (1200 * gb).bytesString)
        #expect(Glance.roughly(400_000_000) == "Less than \(gb.bytesString)")
        #expect(Glance.roughly(0) == "Nothing")
    }

    @Test func barAddsUpWhateverTheFigures() {
        let disk = DiskStats(total: 500 * gb, available: 100 * gb)
        for kerb in [0, 8 * gb, 400 * gb, 900 * gb, -5] {
            let bar = Glance.Bar(disk: disk, kerbBytes: kerb)
            #expect(abs(bar.staying + bar.kerb + bar.free - 1) < 1e-9)
            #expect(bar.staying >= 0 && bar.kerb >= 0 && bar.free >= 0)
        }
        #expect(Glance.Bar(disk: disk, kerbBytes: 50 * gb).kerb == 0.1)
        // More out than is used (stale sizes): never more than what's used.
        #expect(Glance.Bar(disk: disk, kerbBytes: 900 * gb).kerb == 0.8)
        #expect(Glance.Bar(disk: DiskStats(total: 0, available: 0), kerbBytes: 5).free == 1)
    }

    private func item(_ name: String, _ bytes: Int64, restored: Bool = false, _ tag: Haul.Uninstall? = nil) -> Haul.Item {
        Haul.Item(originalPath: "/Users/me/\(name)", bytes: bytes, trashPath: "/t", binID: "caches", restored: restored, uninstall: tag)
    }

    @Test func lastHaulWords() {
        let en = Locale(identifier: "en_GB")
        #expect(Glance.lastHaul(nil, now: now) == "None yet")
        let fresh = Haul(date: now.addingTimeInterval(-3), trigger: .manual, items: [item("a", 2 * gb), item("b", gb, restored: true)])
        #expect(Glance.lastHaul(fresh, now: now) == "\((2 * gb).bytesString), just now")
        // A clock put back never says "in 5 minutes".
        #expect(Glance.lastHaul(fresh, now: now.addingTimeInterval(-600)).hasSuffix("just now"))
        let older = Haul(date: now.addingTimeInterval(-7200), trigger: .manual, items: [item("a", gb)])
        #expect(Glance.lastHaul(older, now: now, locale: en) == "\(gb.bytesString), 2 hours ago")
        let back = Haul(date: now, trigger: .manual, items: [item("a", gb, restored: true)])
        #expect(Glance.lastHaul(back, now: now) == "Put back")
    }

    @Test func whatWentBiggestFirst() {
        func words(_ items: [Haul.Item]) -> String {
            Glance.whatWent(Haul(date: now, trigger: .manual, items: items)) { $0.name }
        }
        #expect(words([]) == "")
        #expect(words([item("a", 1)]) == "a")
        #expect(words([item("a", 1), item("b", 2)]) == "b and a")
        #expect(words([item("a", 1), item("b", 2), item("c", 3), item("d", 4)]) == "d, c and 2 more")
        #expect(words([item("a", 1), item("b", 2, restored: true)]) == "a")
        let app = Haul.Uninstall(group: "g", app: "Slack", bundleID: "x", role: .app)
        let leftover = Haul.Uninstall(group: "g", app: "Slack", bundleID: "x", role: .leftover)
        #expect(words([item("Slack.app", 5, app), item("cache", 9, leftover)]) == "Slack")
        // Leftovers on their own (the app stayed) are named.
        #expect(words([item("cache", 9, leftover)]) == "cache")
    }

    @Test func putBackOfferedForADay() {
        let haul = Haul(date: now, trigger: .manual, items: [item("a", 1)])
        #expect(Glance.offersPutBack(haul, restorable: true, now: now))
        #expect(!Glance.offersPutBack(haul, restorable: false, now: now))
        #expect(!Glance.offersPutBack(haul, restorable: true, now: now.addingTimeInterval(25 * 3600)))
        #expect(!Glance.offersPutBack(nil, restorable: true, now: now))
    }

    @Test func binDayWaitsOnlyWhenHeAskedAndItsStillOut() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        var schedule = BinDaySchedule()
        schedule.enabled = true
        let came = BinDayState(handledThrough: now, lastBinDay: now.addingTimeInterval(-60))
        func waiting(_ s: BinDaySchedule, _ state: BinDayState, _ since: [Date], at: Date? = nil) -> Bool {
            Glance.binDayWaiting(s, state: state, kerbSince: since, now: at ?? now, calendar: calendar)
        }
        let before = now.addingTimeInterval(-3600), after = now
        #expect(waiting(schedule, came, [before]))
        #expect(!waiting(schedule, came, []))
        #expect(!waiting(schedule, came, [after]))
        #expect(!waiting(schedule, BinDayState(), [before]))
        #expect(!waiting(schedule, came, [before], at: now.addingTimeInterval(2 * 86_400)))
        var automatic = schedule
        automatic.collectAutomatically = true
        #expect(!waiting(automatic, came, [before]))
        #expect(!waiting(BinDaySchedule(), came, [before]))
    }
}
