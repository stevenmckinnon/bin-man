import Foundation

/// What the street looks like today: the season, any occasion worth decorating for, and the
/// weather. All from the real date, and the same all day, so the street doesn't change its mind
/// every time the window opens.
public struct Almanac: Sendable, Equatable {
    public enum Season: String, Sendable, CaseIterable { case winter, spring, summer, autumn }

    public enum Occasion: String, Sendable, CaseIterable {
        /// Fairy lights along the wall, 1–26 December.
        case christmas
        /// 31 December and 1 January: bunting and a sparkler or two.
        case newYear
        /// 25–31 October: pumpkins on the wall.
        case halloween
        /// 4–6 November: the odd firework in the night sky.
        case bonfireNight
        /// 14 February: a heart on the wall.
        case valentines
        /// Good Friday to Easter Monday: an egg by a bin.
        case easter
        /// The summer solstice-ish, 20–22 June: bunting.
        case midsummer
    }

    public enum Weather: String, Sendable, CaseIterable { case clear, rain, snow, frost, leaves, blossom }

    public let season: Season
    public let occasion: Occasion?
    public let weather: Weather

    public init(season: Season, occasion: Occasion?, weather: Weather) {
        self.season = season
        self.occasion = occasion
        self.weather = weather
    }

    public init(date: Date, calendar: Calendar = .current, southern: Bool = Almanac.southernHemisphere()) {
        let season = Self.season(for: date, calendar: calendar, southern: southern)
        self.init(season: season, occasion: Self.occasion(for: date, calendar: calendar),
                  weather: Self.weather(for: date, season: season, calendar: calendar))
    }

    public static func season(for date: Date, calendar: Calendar = .current, southern: Bool = false) -> Season {
        let month = calendar.component(.month, from: date)
        let north: Season = switch month {
        case 12, 1, 2: .winter
        case 3, 4, 5: .spring
        case 6, 7, 8: .summer
        default: .autumn
        }
        guard southern else { return north }
        return switch north {
        case .winter: .summer
        case .summer: .winter
        case .spring: .autumn
        case .autumn: .spring
        }
    }

    public static func occasion(for date: Date, calendar: Calendar = .current) -> Occasion? {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        switch (month, day) {
        case (12, 31), (1, 1): return .newYear
        case (12, 1...26): return .christmas
        case (10, 25...31): return .halloween
        case (11, 4...6): return .bonfireNight
        case (2, 14): return .valentines
        case (6, 20...22): return .midsummer
        default: break
        }
        if let easter = easterSunday(year: year, calendar: calendar) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: easter), to: calendar.startOfDay(for: date)).day ?? 99
            if (-2...1).contains(days) { return .easter }
        }
        return nil
    }

    /// Western Easter Sunday (the anonymous Gregorian algorithm).
    public static func easterSunday(year: Int, calendar: Calendar = .current) -> Date? {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    /// The day's weather: a dice roll seeded by the date, weighted by the season. Most days are
    /// clear; the extras are a treat, not a forecast.
    public static func weather(for date: Date, season: Season, calendar: Calendar = .current) -> Weather {
        let roll = dayRoll(date, calendar: calendar)
        switch season {
        case .winter: return roll < 12 ? .snow : roll < 34 ? .frost : roll < 50 ? .rain : .clear
        case .spring: return roll < 40 ? .blossom : roll < 58 ? .rain : .clear
        case .summer: return roll < 12 ? .rain : .clear
        case .autumn: return roll < 45 ? .leaves : roll < 68 ? .rain : .clear
        }
    }

    /// 0..<100, the same for the whole of a day.
    public static func dayRoll(_ date: Date, calendar: Calendar = .current) -> Int {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        var h: UInt64 = 1469598103934665603
        for v in [p.year ?? 0, p.month ?? 0, p.day ?? 0] {
            h = (h ^ UInt64(truncatingIfNeeded: v)) &* 1099511628211
        }
        h ^= h >> 29
        h = h &* 0xBF58476D1CE4E5B9
        h ^= h >> 32
        return Int(h % 100)
    }

    /// Seasons flip below the equator. Judged from the region setting; most Macs are up north.
    public static func southernHemisphere(locale: Locale = .current) -> Bool {
        guard let region = locale.region?.identifier else { return false }
        return ["AU", "NZ", "ZA", "AR", "CL", "UY", "PY", "BR", "PE", "BO", "NA", "BW", "ZW", "MZ", "MG", "LS", "SZ", "FJ"]
            .contains(region)
    }
}
