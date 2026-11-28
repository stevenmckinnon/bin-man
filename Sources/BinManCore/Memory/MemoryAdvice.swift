import Foundation

// What, if anything, is worth doing about memory. Pure: the same pressure, census and context
// always give the same advice.
//
// The rule that matters most: when pressure is normal there is nothing to do, however big
// anything is. Big apps on a Mac with room to spare are fine; macOS is using the memory, not
// wasting it. Only when the system itself says memory is tight does he point at anything, and
// then only at real apps with a plain reason.

/// What he remembers about apps this session: how big each was when he first saw it (for "grown
/// a lot since launch") and when each was last in front (for "not looked at for hours").
public struct MemorySession: Sendable, Equatable {
    public let started: Date
    /// Footprint the first time each run of an app was seen (by `AppMemory.sessionKey`).
    public private(set) var firstSeen: [String: Int64] = [:]
    /// When each app (by bundle path) was last the frontmost app.
    public private(set) var lastActive: [String: Date] = [:]

    public init(started: Date = Date()) {
        self.started = started
    }

    /// Remembers what's new in `census` and notes whichever app is in front.
    public mutating func observe(_ census: MemoryCensus) {
        let live = Set(census.apps.map(\.sessionKey))
        // An app that quit and came back is a new run with a fresh baseline.
        firstSeen = firstSeen.filter { live.contains($0.key) }
        for app in census.apps {
            if firstSeen[app.sessionKey] == nil { firstSeen[app.sessionKey] = app.footprint }
            if app.isActive { lastActive[app.id] = census.takenAt }
        }
    }

    /// An app came to the front (from the workspace's notifications).
    public mutating func noteActivated(_ bundlePath: String, at date: Date) {
        lastActive[bundlePath] = date
    }

    /// How much it has grown since he first saw this run of it; nil when he hasn't seen it before.
    public func growth(of app: AppMemory) -> Int64? {
        firstSeen[app.sessionKey].map { app.footprint - $0 }
    }

    public func baseline(of app: AppMemory) -> Int64? { firstSeen[app.sessionKey] }

    /// Since when it's certainly not been looked at: its last time in front, or (never seen in
    /// front) whichever is later of its launch and the start of this session. Nil while it's in front.
    public func unlookedSince(_ app: AppMemory) -> Date? {
        guard !app.isActive else { return nil }
        if let last = lastActive[app.id] { return last }
        return max(started, app.launched ?? started)
    }
}

/// The advice: at normal pressure, nothing; otherwise a few apps worth a look, each with a reason.
public struct MemoryAdvice: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// Grown by this much since he first saw it this session: possibly a leak.
        case grown(Int64)
        /// Open this many days and holding a lot.
        case openForDays(Int)
        /// Not in front for this many hours and holding a lot.
        case unlookedForHours(Int)
        /// Simply the biggest, and memory is tight.
        case biggest
    }

    public struct Pick: Sendable, Equatable, Identifiable {
        public let appID: String
        public let name: String
        public let footprint: Int64
        public let reason: Reason
        public var id: String { appID }
    }

    /// What he needs to know besides pressure and census. `growth` and `unlookedSince` come from
    /// a `MemorySession`; without one (head office's tool, a one-off look) those reasons don't arise.
    public struct Context: Sendable {
        public var installed: Int64
        public var now: Date
        public var session: MemorySession?
        public init(installed: Int64, now: Date = Date(), session: MemorySession? = nil) {
            self.installed = installed
            self.now = now
            self.session = session
        }
    }

    /// The thresholds, as fractions of installed memory so an 8 GB Mac and a 64 GB one get the
    /// same judgement. Tested in table form.
    public struct Thresholds: Sendable, Equatable {
        /// "Holding a lot": 8% of installed memory (650 MB on 8 GB, 2.6 GB on 32 GB).
        public static let largeFraction = 0.08
        /// Growth worth mentioning: 5% of installed memory…
        public static let growthFraction = 0.05
        /// …and at least half again what it was when he first saw it.
        public static let growthRatio = 0.5
        /// The single biggest app is only worth naming if it holds at least 4%.
        public static let biggestFraction = 0.04
        /// "Open for days".
        public static let openDays = 3
        /// "Not looked at for hours".
        public static let unlookedHours = 4
        /// Never more than this many apps at once: a short list is advice, a long one is a chore.
        public static let maxPicks = 3

        public let large: Int64
        public let growth: Int64
        public let biggest: Int64

        public init(installed: Int64) {
            let gb = Double(max(installed, 1))
            large = Int64(gb * Self.largeFraction)
            growth = Int64(gb * Self.growthFraction)
            biggest = Int64(gb * Self.biggestFraction)
        }
    }

    public let level: MemoryPressureLevel
    public let picks: [Pick]

    public init(level: MemoryPressureLevel, picks: [Pick]) {
        self.level = level
        self.picks = picks
    }

    /// Nothing worth doing (always the case at normal pressure).
    public var nothingToDo: Bool { picks.isEmpty }

    public func reason(for appID: String) -> Reason? { picks.first { $0.appID == appID }?.reason }

    public static func make(level: MemoryPressureLevel, census: MemoryCensus, context: Context) -> MemoryAdvice {
        guard level.isElevated else { return MemoryAdvice(level: level, picks: []) }
        let t = Thresholds(installed: context.installed)
        let now = context.now
        var picks: [Pick] = []
        for app in census.apps {
            if let reason = reason(for: app, thresholds: t, now: now, session: context.session) {
                picks.append(Pick(appID: app.id, name: app.name, footprint: app.footprint, reason: reason))
            }
        }
        picks.sort { $0.footprint > $1.footprint }
        picks = Array(picks.prefix(Thresholds.maxPicks))
        // When it's tight and nothing stands out, or it's critical, the biggest is worth a look.
        if let biggest = census.apps.max(by: { $0.footprint < $1.footprint }), biggest.footprint >= t.biggest,
           !picks.contains(where: { $0.appID == biggest.id }), picks.isEmpty || level == .critical {
            if picks.count >= Thresholds.maxPicks { picks.removeLast() }
            picks.insert(Pick(appID: biggest.id, name: biggest.name, footprint: biggest.footprint, reason: .biggest), at: 0)
        }
        return MemoryAdvice(level: level, picks: picks)
    }

    /// The most telling reason this app is worth a look, if any. A possible leak first, then
    /// long-open, then forgotten.
    static func reason(for app: AppMemory, thresholds t: Thresholds, now: Date, session: MemorySession?) -> Reason? {
        if let session, let base = session.baseline(of: app) {
            let grown = app.footprint - base
            if grown >= t.growth, Double(grown) >= Double(base) * Thresholds.growthRatio { return .grown(grown) }
        }
        guard app.footprint >= t.large else { return nil }
        if let launched = app.launched {
            let days = Int(now.timeIntervalSince(launched) / 86_400)
            if days >= Thresholds.openDays { return .openForDays(days) }
        }
        // Menu bar apps are never "looked at" in the usual sense, so this doesn't apply to them.
        if let session, app.kind == .regular, let since = session.unlookedSince(app) {
            let hours = Int(now.timeIntervalSince(since) / 3_600)
            if hours >= Thresholds.unlookedHours { return .unlookedForHours(hours) }
        }
        return nil
    }
}

/// Pressure episodes: from the moment it leaves normal until it has been normal again for a
/// while. He says one line per episode at most, and the critical notification is sent at most once.
public struct MemoryEpisodes: Sendable, Equatable {
    /// Back to normal for this long ends the episode. Shorter dips and climbs are the same episode,
    /// so a Mac hovering on the edge doesn't hear about it every minute.
    public static let calmDown: TimeInterval = 300

    public enum Event: Sendable, Equatable {
        /// Say one line on the street about it (with "Show me" / "Not now").
        case streetLine(MemoryPressureLevel)
        /// Critical: the one notification (if the user turned that on).
        case notifyCritical
    }

    public private(set) var inEpisode = false
    public private(set) var saidLine = false
    public private(set) var notified = false
    private var normalSince: Date?

    public init() {}

    /// The level now. `lineAllowed`: the window is open, the setting is on, nothing else is up.
    public mutating func update(_ level: MemoryPressureLevel, at now: Date, lineAllowed: Bool) -> [Event] {
        guard level.isElevated else {
            if inEpisode, normalSince == nil { normalSince = now }
            return []
        }
        if !inEpisode || (normalSince.map { now.timeIntervalSince($0) >= Self.calmDown } ?? false) {
            inEpisode = true
            saidLine = false
            notified = false
        }
        normalSince = nil
        var events: [Event] = []
        if lineAllowed, !saidLine {
            saidLine = true
            events.append(.streetLine(level))
        }
        if level == .critical, !notified {
            notified = true
            events.append(.notifyCritical)
        }
        return events
    }
}

/// Keeps a list's order steady while the numbers move: rows only swap places when one has
/// clearly overtaken the other, so nothing jumps about under the pointer.
public enum StableOrder {
    /// How far ahead the lower row must be before two rows swap.
    public static let margin = 0.2

    public static func update(_ previous: [String], sizes: [String: Int64]) -> [String] {
        var order = previous.filter { sizes[$0] != nil }
        let known = Set(order)
        for id in sizes.keys.filter({ !known.contains($0) }).sorted(by: { (sizes[$0] ?? 0, $1) > (sizes[$1] ?? 0, $0) }) {
            let size = sizes[id] ?? 0
            let at = order.firstIndex { (sizes[$0] ?? 0) < size } ?? order.count
            order.insert(id, at: at)
        }
        // Bubble passes, but only for clear overtakes; stops as soon as a pass changes nothing.
        var changed = true
        var passes = 0
        while changed, passes < order.count {
            changed = false
            passes += 1
            for i in order.indices.dropLast() {
                let upper = Double(sizes[order[i]] ?? 0), lower = Double(sizes[order[i + 1]] ?? 0)
                if lower > upper * (1 + margin) {
                    order.swapAt(i, i + 1)
                    changed = true
                }
            }
        }
        return order
    }
}

/// How memory things are written in the panel and the tool.
public enum MemoryFormat {
    /// "Open 12 min", "Open 5 hr", "Open 3 days".
    public static func openFor(_ launched: Date?, now: Date) -> String? {
        guard let launched else { return nil }
        let seconds = max(0, now.timeIntervalSince(launched))
        switch seconds {
        case ..<120: return "Just opened"
        case ..<3_600: return "Open \(Int(seconds / 60)) min"
        case ..<172_800: return "Open \(Int(seconds / 3_600)) hr"
        default: return "Open \(Int(seconds / 86_400)) days"
        }
    }

    /// "+1 helper", "+40 helpers"; nil for none.
    public static func helpers(_ count: Int) -> String? {
        count <= 0 ? nil : count == 1 ? "+1 helper" : "+\(count) helpers"
    }

    /// The reason in plain words, for the row (UI chrome, not his voice).
    public static func reason(_ reason: MemoryAdvice.Reason) -> String {
        switch reason {
        case .grown(let bytes): "Grown by \(bytes.memoryString) since I first saw it"
        case .openForDays(let days): "Open \(days) days and holding a lot"
        case .unlookedForHours(let hours): "Not looked at for \(hours) hours"
        case .biggest: "The biggest, and memory is tight"
        }
    }
}
