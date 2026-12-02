import Foundation

/// What the menu bar glance works out before it draws: the free-space words and bar, what the last
/// haul took, and whether a bin day is waiting on the user. Pure.
public enum Glance {
    /// "119 GB": whole gigabytes (tenths of a terabyte past 1 TB). It's a glance, not an invoice.
    public static func roughly(_ bytes: Int64) -> String {
        let gb: Int64 = 1_000_000_000
        guard bytes >= gb else { return bytes > 0 ? "Less than \(gb.bytesString)" : "Nothing" }
        // Past 999.5 GB it would round up to a whole terabyte, so the terabyte's step takes over there.
        let step = bytes >= 999 * gb + gb / 2 ? 100 * gb : gb
        return ((bytes + step / 2) / step * step).bytesString
    }

    /// The bar, as shares of the whole disk: what's used and staying, the kerb's share of what's used,
    /// and what's free. They add up to 1.
    public struct Bar: Sendable, Equatable {
        public let staying: Double
        public let kerb: Double
        public let free: Double

        public init(disk: DiskStats, kerbBytes: Int64) {
            guard disk.total > 0 else {
                (staying, kerb, free) = (0, 0, 1)
                return
            }
            let total = Double(disk.total)
            let used = Double(min(max(disk.used, 0), disk.total))
            let out = min(max(Double(kerbBytes), 0), used)
            staying = (used - out) / total
            kerb = out / total
            free = (total - used) / total
        }
    }

    /// How long the glance offers to put the last haul back. It's in Hauls for longer.
    public static let putBackOffer: TimeInterval = 24 * 3600

    /// The last haul, in a few words: "1.2 GB, 2 hours ago", "Put back", or "None yet".
    public static func lastHaul(_ haul: Haul?, now: Date, locale: Locale = .current) -> String {
        guard let haul else { return "None yet" }
        let left = haul.items.filter { !$0.restored }
        guard !left.isEmpty else { return "Put back" }
        let bytes = left.reduce(0) { $0 + $1.bytes }
        guard now.timeIntervalSince(haul.date) >= 60 else { return "\(bytes.bytesString), just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        return "\(bytes.bytesString), \(formatter.localizedString(for: haul.date, relativeTo: now))"
    }

    /// What went, biggest first: "Spotify, DerivedData and 12 more". `name` is what a thing is called
    /// on screen. Things already put back aren't counted, and nor are an uninstall's leftovers (the app
    /// speaks for them).
    public static func whatWent(_ haul: Haul, name: (Haul.Item) -> String) -> String {
        let left = haul.items.filter { !$0.restored }
        let apps = Set(left.filter { $0.uninstall?.role == .app }.compactMap { $0.uninstall?.group })
        let shown = left.filter { item in
            guard let tag = item.uninstall, tag.role == .leftover else { return true }
            return !apps.contains(tag.group)
        }.sorted { $0.bytes > $1.bytes }
        let names = shown.map { $0.uninstall?.role == .app ? $0.uninstall?.app ?? name($0) : name($0) }
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]), \(names[1]) and \((names.count - 2).formatted()) more"
        }
    }

    /// Whether the last haul is recent enough to offer to put back from the glance.
    public static func offersPutBack(_ haul: Haul?, restorable: Bool, now: Date) -> Bool {
        guard let haul, restorable else { return false }
        return now.timeIntervalSince(haul.date) < putBackOffer
    }

    /// Bin day came today, he asked rather than collected, and something that was out then still is.
    public static func binDayWaiting(_ schedule: BinDaySchedule, state: BinDayState, kerbSince: [Date],
                                     now: Date, calendar: Calendar) -> Bool {
        guard schedule.enabled, !schedule.collectAutomatically, let came = state.lastBinDay,
              calendar.isDate(came, inSameDayAs: now) else { return false }
        return kerbSince.contains { $0 <= came }
    }
}
