import Foundation

/// What the street looks like today: the season, any occasion worth decorating for, and the
/// weather. All from the real date, and the same all day, so the street doesn't change its mind
/// every time the window opens.
public struct Almanac: Sendable, Equatable {
    public enum Season: String, Sendable, CaseIterable { case winter, spring, summer, autumn }

    public enum Occasion: String, Sendable, CaseIterable {
        /// The whole street dressed for it, 29 November to 27 December.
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

    /// The days inside the Christmas window with something of their own.
    public enum ChristmasDay: String, Sendable, CaseIterable { case eve, day, boxing, after }

    public let season: Season
    public let occasion: Occasion?
    public let weather: Weather
    public let christmasDay: ChristmasDay?

    public init(season: Season, occasion: Occasion?, weather: Weather, christmasDay: ChristmasDay? = nil) {
        self.season = season
        self.occasion = occasion
        self.weather = weather
        self.christmasDay = christmasDay
    }

    /// `dressUp` is the "Dress up for the season" setting: off, there are no occasions at all, and
    /// the season and weather are the ordinary ones.
    public init(date: Date, calendar: Calendar = .current, southern: Bool = Almanac.southernHemisphere(), dressUp: Bool = true) {
        let occasion = dressUp ? Self.occasion(for: date, calendar: calendar) : nil
        let ordinary = Self.season(for: date, calendar: calendar, southern: southern)
        guard occasion == .christmas else {
            self.init(season: ordinary, occasion: occasion, weather: Self.weather(for: date, season: ordinary, calendar: calendar))
            return
        }
        let special: ChristmasDay? = Self.christmasDay(for: date, calendar: calendar)
        guard !southern else {
            self.init(season: ordinary, occasion: occasion, weather: Self.weather(for: date, season: ordinary, calendar: calendar),
                      christmasDay: special)
            return
        }
        // Up north the whole window is winter (no leaves coming down on the snow of 29 November).
        self.init(season: .winter, occasion: occasion, weather: Self.christmasWeather(for: date, calendar: calendar, special: special),
                  christmasDay: special)
    }

    /// Dressed for Christmas: his hat, the lights, the presents.
    public var isChristmas: Bool { occasion == .christmas }

    /// Snow on the ground, the wall and the lids: all through the Christmas window, in a winter one.
    public var snowLies: Bool { isChristmas && season == .winter }

    /// The date's own day, month and year, whatever calendar the Mac keeps (25 December is
    /// 25 December in the Buddhist and Hebrew calendars too), in that calendar's time zone.
    private static func parts(_ date: Date, _ calendar: Calendar) -> (year: Int, month: Int, day: Int) {
        let p = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return (p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        return g
    }

    public static func season(for date: Date, calendar: Calendar = .current, southern: Bool = false) -> Season {
        let month = parts(date, calendar).month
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
        let calendar = gregorian(calendar)
        let (year, month, day) = parts(date, calendar)
        switch (month, day) {
        case (12, 31), (1, 1): return .newYear
        case (11, 29...30), (12, 1...27): return .christmas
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

    public static func christmasDay(for date: Date, calendar: Calendar = .current) -> ChristmasDay? {
        let (_, month, day) = parts(date, calendar)
        guard month == 12 else { return nil }
        switch day {
        case 24: return .eve
        case 25: return .day
        case 26: return .boxing
        case 27: return .after
        default: return nil
        }
    }

    /// Snow always lies at Christmas; it's only actually falling on about a third of days (the
    /// day's own dice), and always on the 24th and 25th. Never rain: it'd be slush.
    static func christmasWeather(for date: Date, calendar: Calendar, special: ChristmasDay?) -> Weather {
        if special == .eve || special == .day { return .snow }
        let roll = dayRoll(date, calendar: calendar)
        return roll < 33 ? .snow : roll < 55 ? .frost : .clear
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
        let p = parts(date, calendar)
        var h: UInt64 = 1469598103934665603
        for v in [p.year, p.month, p.day] {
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
