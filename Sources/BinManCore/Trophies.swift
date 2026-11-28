import Foundation

/// Hermit crabs hoard. Every notable haul earns something for his shelf. Everything here is worked
/// out from `HaulHistory` (hauls, lifetime totals and events), so it's right for people who've had
/// Bin Man for ages, and it comes back after a reinstall as long as the history file does.
/// What's been put back doesn't count, same as the lifetime total.
public enum Trophy: String, CaseIterable, Sendable, Codable, Identifiable {
    case firstHaul
    case oneGig
    case tenGigs
    case fiftyGigs
    case hundredGigs
    case whopper
    case clearOut
    case rubble
    case firstBinDay
    case streak
    case nightShift
    case skipTipper
    case treasure
    case screwdriver
    case removalVan
    case binRunner
    case faceplant

    public var id: String { rawValue }

    static let gb: Int64 = 1_000_000_000
    /// A single item at least this big earns the whopper.
    public static let whopperBytes: Int64 = 5 * gb
    /// This many items in one collection is a proper clear-out.
    public static let clearOutItems = 100
    /// This much from the Xcode bin in one go.
    public static let rubbleBytes: Int64 = 5 * gb
    /// Bin days kept in consecutive weeks.
    public static let streakWeeks = 4
    /// An uninstall (the app and what went with it) at least this big.
    public static let bigUninstallBytes: Int64 = 1 * gb

    /// What it is on the shelf.
    public var name: String {
        switch self {
        case .firstHaul: "The first bottle cap"
        case .oneGig: "Traffic cone"
        case .tenGigs: "Brass bin lid"
        case .fiftyGigs: "Golden wheelie bin"
        case .hundredGigs: "The crab statue"
        case .whopper: "The old tyre"
        case .clearOut: "Rubber duck"
        case .rubble: "Hard hat"
        case .firstBinDay: "Alarm clock"
        case .streak: "Rosette"
        case .nightShift: "Torch"
        case .skipTipper: "Tiny skip"
        case .treasure: "Message in a bottle"
        case .screwdriver: "Screwdriver"
        case .removalVan: "Removal van"
        case .binRunner: "Trainers"
        case .faceplant: "Sticking plaster"
        }
    }

    /// Shown under a locked silhouette: how to earn it, plainly.
    public var hint: String {
        switch self {
        case .firstHaul: "Collect anything at all."
        case .oneGig: "Haul 1 GB in total."
        case .tenGigs: "Haul 10 GB in total."
        case .fiftyGigs: "Haul 50 GB in total."
        case .hundredGigs: "Haul 100 GB in total."
        case .whopper: "Collect a single thing of 5 GB or more."
        case .clearOut: "Collect \(Trophy.clearOutItems) things in one go."
        case .rubble: "Collect 5 GB from the Xcode bin in one go."
        case .firstBinDay: "Have something collected on bin day."
        case .streak: "Keep bin day \(Trophy.streakWeeks) weeks running."
        case .nightShift: "Collect between midnight and 5 in the morning."
        case .skipTipper: "Empty the skip (the Trash) from Bin Man."
        case .treasure: "Put out something he found on a rummage."
        case .screwdriver: "Uninstall an app by dropping it on him."
        case .removalVan: "Uninstall an app that takes 1 GB or more with it."
        // He likes his secrets: these say just enough.
        case .binRunner: "Run. Properly. For a good while."
        case .faceplant: "Trip over the very first thing."
        }
    }

    /// His one-line story about it.
    public var story: String {
        switch self {
        case .firstHaul: "Found it on our very first round. Kept it. Obviously."
        case .oneGig: "A whole gigabyte. Nicked the cone to mark the spot."
        case .tenGigs: "Ten gigs. Polished this lid myself. You can see your face in it."
        case .fiftyGigs: "Fifty gigs. The council sent this. Well, someone did."
        case .hundredGigs: "A hundred gigs. Twenty years on the round and they finally made a statue."
        case .whopper: "One thing, five gigs or more. Like finding a tyre in a wheelie bin."
        case .clearOut: "A hundred things in one go. This duck was at the bottom of it all."
        case .rubble: "Five gigs of Xcode's builder's rubble at once. Hard hat earned."
        case .firstBinDay: "First proper bin day. I was up before the alarm, mind."
        case .streak: "Four weeks on the bounce. First prize, regular round."
        case .nightShift: "Collecting after midnight. Even the seagulls were asleep."
        case .skipTipper: "Tipped the skip. Gone for good, and the space with it."
        case .treasure: "Something I dug out on a rummage. Best find of the round."
        case .screwdriver: "First app taken apart and off the round, bits and all. Kept the screwdriver."
        case .removalVan: "A whole gigabyte of one app and its clutter. Needed the van for that one."
        case .binRunner: "Two gigs without stopping, bins flying past. Not bad for a crab with a bad back."
        case .faceplant: "Ran straight into the very first bin. We've all been there. Well, I have now."
        }
    }

    /// Bigger milestones get more fuss.
    public var isBig: Bool { [.tenGigs, .fiftyGigs, .hundredGigs, .streak].contains(self) }
}

public struct TrophyAward: Sendable, Equatable {
    public let trophy: Trophy
    /// When it was earned. Nil when it's from before the records we still have.
    public let date: Date?
    /// A fact to go with it: "4.2 GB", "Xcode-15.dmg".
    public let detail: String?

    public init(trophy: Trophy, date: Date?, detail: String? = nil) {
        self.trophy = trophy
        self.date = date
        self.detail = detail
    }
}

public enum TrophyShelf {
    /// Every trophy earned so far, in shelf order.
    public static func awards(history: HaulHistory, binRun: BinRunRecord? = nil, calendar: Calendar = .current) -> [TrophyAward] {
        var won: [Trophy: TrophyAward] = [:]
        func award(_ t: Trophy, _ date: Date?, _ detail: String? = nil) {
            if won[t] == nil { won[t] = TrophyAward(trophy: t, date: date, detail: detail) }
        }

        let hauls = history.hauls.sorted { $0.date < $1.date }
        func kept(_ haul: Haul) -> [Haul.Item] { haul.items.filter { !$0.restored } }
        let counted = hauls.filter { !kept($0).isEmpty }

        // Lifetime: whatever the totals have that the hauls we still hold don't (trimmed or
        // imported from the old tally) happened before them.
        let inHauls = counted.reduce(Int64(0)) { $0 + kept($1).reduce(0) { $0 + $1.bytes } }
        var running = max(0, history.lifetime.bytes - inHauls)
        let thresholds: [(Trophy, Int64)] = [(.oneGig, Trophy.gb), (.tenGigs, 10 * Trophy.gb),
                                             (.fiftyGigs, 50 * Trophy.gb), (.hundredGigs, 100 * Trophy.gb)]
        for (t, bytes) in thresholds where running >= bytes { award(t, nil) }

        // Hauls older than the ones we hold (trimmed, or the old tally's rounds) came first.
        if history.lifetime.hauls > hauls.count || running > 0 { award(.firstHaul, nil) }

        for haul in counted {
            let items = kept(haul)
            let bytes = items.reduce(Int64(0)) { $0 + $1.bytes }
            award(.firstHaul, haul.date, bytes.bytesString)
            running += bytes
            for (t, threshold) in thresholds where running >= threshold { award(t, haul.date) }
            if let big = items.max(by: { $0.bytes < $1.bytes }), big.bytes >= Trophy.whopperBytes {
                award(.whopper, haul.date, "\(big.name), \(big.bytes.bytesString)")
            }
            if items.count >= Trophy.clearOutItems { award(.clearOut, haul.date, "\(items.count.formatted()) things") }
            let rubble = items.filter { $0.binID == "xcode" }.reduce(Int64(0)) { $0 + $1.bytes }
            if rubble >= Trophy.rubbleBytes { award(.rubble, haul.date, rubble.bytesString) }
            if haul.trigger == .binDay { award(.firstBinDay, haul.date) }
            // Uninstalls: the app itself went (and hasn't been put back).
            for group in haul.uninstalls {
                let kept = group.items.filter { !$0.restored }
                guard kept.contains(where: { $0.uninstall?.role == .app }) else { continue }
                award(.screwdriver, haul.date, group.app)
                let bytes = kept.reduce(Int64(0)) { $0 + $1.bytes }
                if bytes >= Trophy.bigUninstallBytes { award(.removalVan, haul.date, "\(group.app), \(bytes.bytesString)") }
            }
            if calendar.component(.hour, from: haul.date) < 5 { award(.nightShift, haul.date) }
        }

        if let date = streakDate(counted.filter { $0.trigger == .binDay }.map(\.date), calendar: calendar) {
            award(.streak, date, "\(Trophy.streakWeeks) weeks")
        }
        for event in history.events.sorted(by: { $0.date < $1.date }) {
            switch event.kind {
            case .skipEmptied: award(.skipTipper, event.date, event.bytes > 0 ? event.bytes.bytesString : nil)
            case .findPutOut: award(.treasure, event.date, event.name)
            case .findKept: break
            }
        }
        if let binRun {
            if let date = binRun.runnerDate { award(.binRunner, date, BinRun.scoreLabel(binRun.best)) }
            if let date = binRun.faceplantDate { award(.faceplant, date) }
        }
        return Trophy.allCases.compactMap { won[$0] }
    }

    /// When bin-day collections first ran `streakWeeks` weeks in a row.
    static func streakDate(_ dates: [Date], calendar: Calendar) -> Date? {
        var run = 0
        var lastWeekStart: Date?
        for date in dates.sorted() {
            guard let week = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { continue }
            if let last = lastWeekStart {
                let gap = calendar.dateComponents([.weekOfYear], from: last, to: week).weekOfYear ?? 99
                if gap == 0 { continue }
                run = gap == 1 ? run + 1 : 1
            } else {
                run = 1
            }
            lastWeekStart = week
            if run >= Trophy.streakWeeks { return date }
        }
        return nil
    }

    /// Trophies in `now` that weren't in `before`.
    public static func newlyEarned(before: Set<Trophy>, now awards: [TrophyAward]) -> [TrophyAward] {
        awards.filter { !before.contains($0.trophy) }
    }
}
