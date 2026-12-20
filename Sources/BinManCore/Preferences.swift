import Foundation

/// What the scanner looks for. Feeds `CleanupCategory.catalog(home:scan:)`.
public struct ScanSettings: Codable, Equatable, Sendable {
    /// Downloads untouched for this long count as old.
    public var downloadsAgeDays: Int
    /// "Big old files": at least this big…
    public var bigFileMinBytes: Int64
    /// …and unchanged for this long.
    public var bigFileAgeDays: Int
    /// Bins left off the street and out of scans. Things already on the kerb from them stay out.
    public var disabledBins: Set<String>
    /// "Old projects": a project counts as old after this long without a change.
    public var projectsAgeDays: Int
    /// Folders the user added for "Old projects" to search, besides the usual ones. Absolute paths.
    public var projectFolders: [String]

    public static let downloadsAgeChoices = [30, 60, 90, 180, 365]
    public static let bigFileSizeChoices: [Int64] = [100_000_000, 250_000_000, 500_000_000, 1_000_000_000, 5_000_000_000]
    public static let bigFileAgeChoices = [90, 180, 365, 730]
    public static let projectsAgeChoices = [30, 90, 180, 365]

    public init(downloadsAgeDays: Int = 90, bigFileMinBytes: Int64 = 500_000_000, bigFileAgeDays: Int = 365,
                disabledBins: Set<String> = [], projectsAgeDays: Int = 90, projectFolders: [String] = []) {
        self.downloadsAgeDays = max(1, downloadsAgeDays)
        self.bigFileMinBytes = max(1_000_000, bigFileMinBytes)
        self.bigFileAgeDays = max(1, bigFileAgeDays)
        self.disabledBins = disabledBins
        self.projectsAgeDays = max(1, projectsAgeDays)
        var seen = Set<String>()
        self.projectFolders = projectFolders.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private enum Keys: String, CodingKey {
        case downloadsAgeDays, bigFileMinBytes, bigFileAgeDays, disabledBins, projectsAgeDays, projectFolders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = ScanSettings()
        self.init(downloadsAgeDays: try c.decodeIfPresent(Int.self, forKey: .downloadsAgeDays) ?? d.downloadsAgeDays,
                  bigFileMinBytes: try c.decodeIfPresent(Int64.self, forKey: .bigFileMinBytes) ?? d.bigFileMinBytes,
                  bigFileAgeDays: try c.decodeIfPresent(Int.self, forKey: .bigFileAgeDays) ?? d.bigFileAgeDays,
                  disabledBins: try c.decodeIfPresent(Set<String>.self, forKey: .disabledBins) ?? d.disabledBins,
                  projectsAgeDays: (try? c.decodeIfPresent(Int.self, forKey: .projectsAgeDays)).flatMap { $0 } ?? d.projectsAgeDays,
                  projectFolders: (try? c.decodeIfPresent([String].self, forKey: .projectFolders)).flatMap { $0 } ?? d.projectFolders)
    }

    public func isEnabled(_ binID: String) -> Bool { !disabledBins.contains(binID) }

    /// "90 days", "6 months", "a year", "2 years".
    public static func ageWords(_ days: Int) -> String {
        switch days {
        case 365: "a year"
        case 730: "2 years"
        case 180: "6 months"
        case 1: "a day"
        default: "\(days) days"
        }
    }
}

/// Plain app preferences.
public struct GeneralSettings: Codable, Equatable, Sendable {
    public var soundsOn: Bool
    /// 0…1, on top of each sound's own (modest) level.
    public var soundVolume: Double
    public var showMenuBarIcon: Bool
    /// The Dock icon shows how many things are on the kerb.
    public var dockBadge: Bool
    /// How often he holds up a rummage find.
    public var rummage: RummageFrequency
    /// One-off hints already shown ("window closed, still here", …). Clearing it shows them again.
    public var hintsShown: Set<String>
    /// He offers a few things to say back when he speaks (game-style replies).
    public var offerReplies: Bool
    /// He and the street dress up for Christmas, Halloween and the rest, with a few lines to match.
    public var dressUp: Bool
    /// One notification when the disk is nearly full, saying what's ready to go.
    public var notifyLowSpace: Bool

    public init(soundsOn: Bool = true, soundVolume: Double = 0.6, showMenuBarIcon: Bool = true, dockBadge: Bool = true,
                rummage: RummageFrequency = .sometimes, hintsShown: Set<String> = [], offerReplies: Bool = true, dressUp: Bool = true,
                notifyLowSpace: Bool = true) {
        self.soundsOn = soundsOn
        self.soundVolume = min(1, max(0, soundVolume))
        self.showMenuBarIcon = showMenuBarIcon
        self.dockBadge = dockBadge
        self.rummage = rummage
        self.hintsShown = hintsShown
        self.offerReplies = offerReplies
        self.dressUp = dressUp
        self.notifyLowSpace = notifyLowSpace
    }

    private enum Keys: String, CodingKey { case soundsOn, soundVolume, showMenuBarIcon, dockBadge, rummage, hintsShown, offerReplies, dressUp, notifyLowSpace }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = GeneralSettings()
        self.init(soundsOn: try c.decodeIfPresent(Bool.self, forKey: .soundsOn) ?? d.soundsOn,
                  soundVolume: (try? c.decodeIfPresent(Double.self, forKey: .soundVolume)).flatMap { $0 } ?? d.soundVolume,
                  showMenuBarIcon: try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? d.showMenuBarIcon,
                  dockBadge: (try? c.decodeIfPresent(Bool.self, forKey: .dockBadge)).flatMap { $0 } ?? d.dockBadge,
                  rummage: (try? c.decodeIfPresent(RummageFrequency.self, forKey: .rummage)).flatMap { $0 } ?? d.rummage,
                  hintsShown: try c.decodeIfPresent(Set<String>.self, forKey: .hintsShown) ?? d.hintsShown,
                  offerReplies: (try? c.decodeIfPresent(Bool.self, forKey: .offerReplies)).flatMap { $0 } ?? d.offerReplies,
                  dressUp: (try? c.decodeIfPresent(Bool.self, forKey: .dressUp)).flatMap { $0 } ?? d.dressUp,
                  notifyLowSpace: (try? c.decodeIfPresent(Bool.self, forKey: .notifyLowSpace)).flatMap { $0 } ?? d.notifyLowSpace)
    }
}

/// What he remembers about you between launches, for his own sake: whether you've met, when you
/// were last in, what he's already shown you.
public struct CharacterState: Codable, Equatable, Sendable {
    /// The first-run welcome has been seen (or skipped).
    public var onboarded: Bool
    /// The window was last opened. For "you've been away a while".
    public var lastOpened: Date?
    /// Scans finished, ever. 0 means the next one is his first look round.
    public var scansFinished: Int
    /// Scans in a row that found next to nothing.
    public var quietScans: Int
    /// When a rummage find was last held up.
    public var lastRummage: Date?
    /// How many finds he's held up (rotates the kind of find).
    public var rummageCount: Int
    /// Paths already held up, so nothing comes round twice. Newest last, capped.
    public var rummageSeen: [String]
    /// Trophies already celebrated. Nil until the shelf has been looked at once, so people who had
    /// Bin Man before the shelf existed don't get a parade for everything at once.
    public var trophiesSeen: Set<String>?
    /// The first launch he knows of, for his anniversary on your round.
    public var firstLaunch: Date?
    /// Bin Run: his best and the runs he's had. Nil until the first run.
    public var binRun: BinRunRecord?
    /// What he's chosen to wear off the lost-property pegs. Nil: never chosen, so whatever he likes
    /// (the Santa hat at Christmas, nothing otherwise).
    public var wearing: Wearing?
    /// Boxes you've told him you put something in the honesty box for. Only ever said by you, and
    /// it never leaves the Mac.
    public var paidUp: Set<String>
    /// He's already said the disk is nearly full, and it hasn't recovered since (`LowSpace`).
    public var lowSpaceTold: Bool
    /// The newest version of Bin Man that has run, for "what's new" after an update (`WhatsNew`).
    public var lastVersion: String?

    public static let seenCap = 300

    public init(onboarded: Bool = false, lastOpened: Date? = nil, scansFinished: Int = 0, quietScans: Int = 0,
                lastRummage: Date? = nil, rummageCount: Int = 0, rummageSeen: [String] = [], trophiesSeen: Set<String>? = nil,
                firstLaunch: Date? = nil, binRun: BinRunRecord? = nil, wearing: Wearing? = nil, paidUp: Set<String> = [],
                lowSpaceTold: Bool = false, lastVersion: String? = nil) {
        self.onboarded = onboarded
        self.lastOpened = lastOpened
        self.scansFinished = scansFinished
        self.quietScans = quietScans
        self.lastRummage = lastRummage
        self.rummageCount = rummageCount
        self.rummageSeen = rummageSeen
        self.trophiesSeen = trophiesSeen
        self.firstLaunch = firstLaunch
        self.binRun = binRun
        self.wearing = wearing
        self.paidUp = paidUp
        self.lowSpaceTold = lowSpaceTold
        self.lastVersion = lastVersion
    }

    private enum Keys: String, CodingKey {
        case onboarded, lastOpened, scansFinished, quietScans, lastRummage, rummageCount, rummageSeen, trophiesSeen, firstLaunch
        case binRun, wearing, paidUp, lowSpaceTold, lastVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func v<T: Decodable>(_ k: Keys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } }
        self.init(onboarded: v(.onboarded) ?? false, lastOpened: v(.lastOpened), scansFinished: v(.scansFinished) ?? 0,
                  quietScans: v(.quietScans) ?? 0, lastRummage: v(.lastRummage), rummageCount: v(.rummageCount) ?? 0,
                  rummageSeen: v(.rummageSeen) ?? [], trophiesSeen: v(.trophiesSeen), firstLaunch: v(.firstLaunch),
                  binRun: v(.binRun), wearing: v(.wearing), paidUp: v(.paidUp) ?? [], lowSpaceTold: v(.lowSpaceTold) ?? false,
                  lastVersion: v(.lastVersion))
    }

    public mutating func markSeen(_ path: String) {
        rummageSeen.removeAll { $0 == path }
        rummageSeen.append(path)
        if rummageSeen.count > Self.seenCap { rummageSeen.removeFirst(rummageSeen.count - Self.seenCap) }
    }
}

/// The Memory panel and what he says about memory. He's quiet about it by default: the gauge is
/// there to look at, a line on the street only when memory turns tight, and no notification at all
/// unless asked for.
public struct MemorySettings: Codable, Equatable, Sendable {
    /// The pressure gauge in the toolbar.
    public var showGauge: Bool
    /// One line on the street when memory turns tight (at most once an episode).
    public var mentionOnStreet: Bool
    /// A notification when pressure turns critical (at most once an episode). Off by default.
    public var notifyCritical: Bool

    public init(showGauge: Bool = true, mentionOnStreet: Bool = true, notifyCritical: Bool = false) {
        self.showGauge = showGauge
        self.mentionOnStreet = mentionOnStreet
        self.notifyCritical = notifyCritical
    }

    private enum Keys: String, CodingKey { case showGauge, mentionOnStreet, notifyCritical }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = MemorySettings()
        func v(_ k: Keys, _ fallback: Bool) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: k)).flatMap { $0 } ?? fallback }
        self.init(showGauge: v(.showGauge, d.showGauge), mentionOnStreet: v(.mentionOnStreet, d.mentionOnStreet),
                  notifyCritical: v(.notifyCritical, d.notifyCritical))
    }
}

/// Head office (the chat).
public struct ChatSettings: Codable, Equatable, Sendable {
    public var model: HeadOfficeModel
    /// Show what each answer cost (the CLI's list-price estimate) beside its time, on hover.
    public var showCost: Bool

    public init(model: HeadOfficeModel = .sonnet, showCost: Bool = false) {
        self.model = model
        self.showCost = showCost
    }

    private enum Keys: String, CodingKey { case model, showCost }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = ChatSettings()
        // An unknown model (from a newer version) falls back to the default rather than failing.
        let model = (try? c.decodeIfPresent(String.self, forKey: .model)).flatMap { $0 }.flatMap(HeadOfficeModel.init(rawValue:))
        self.init(model: model ?? d.model,
                  showCost: (try? c.decodeIfPresent(Bool.self, forKey: .showCost)).flatMap { $0 } ?? d.showCost)
    }
}

/// Settings in UserDefaults, one JSON value per key. Pass a suite in tests so nothing touches the
/// real app's defaults. Anything unreadable falls back to its defaults rather than failing.
public struct PreferencesStore: @unchecked Sendable {
    // UserDefaults is thread-safe; it just isn't marked Sendable.
    public let defaults: UserDefaults

    enum Key {
        static let binDay = "binDay.schedule"
        static let binDayState = "binDay.state"
        static let scan = "scan.settings"
        static let general = "general.settings"
        static let chat = "chat.settings"
        static let character = "character.state"
        static let memory = "memory.settings"
    }

    public init(defaults: UserDefaults = AppPaths.defaults) {
        self.defaults = defaults
    }

    public var binDay: BinDaySchedule {
        get { read(Key.binDay) ?? BinDaySchedule() }
        nonmutating set { write(newValue, Key.binDay) }
    }

    public var scan: ScanSettings {
        get { read(Key.scan) ?? ScanSettings() }
        nonmutating set { write(newValue, Key.scan) }
    }

    public var general: GeneralSettings {
        get { read(Key.general) ?? GeneralSettings() }
        nonmutating set { write(newValue, Key.general) }
    }

    public var chat: ChatSettings {
        get { read(Key.chat) ?? ChatSettings() }
        nonmutating set { write(newValue, Key.chat) }
    }

    public var character: CharacterState {
        get { read(Key.character) ?? CharacterState() }
        nonmutating set { write(newValue, Key.character) }
    }

    public var memory: MemorySettings {
        get { read(Key.memory) ?? MemorySettings() }
        nonmutating set { write(newValue, Key.memory) }
    }

    public var binDayState: BinDayState {
        get { read(Key.binDayState) ?? BinDayState() }
        nonmutating set { write(newValue, Key.binDayState) }
    }

    /// The saved state, made safe to use: an enabled schedule with no anchors (hand-edited or
    /// damaged defaults) starts counting from now instead of firing last week's bin day.
    public func loadBinDayState(now: Date = Date()) -> BinDayState {
        var state = binDayState
        guard binDay.enabled else { return state }
        var changed = false
        if state.handledThrough == nil { state.handledThrough = now; changed = true }
        if state.remindedThrough == nil { state.remindedThrough = now; changed = true }
        if changed { binDayState = state }
        return state
    }

    private func read<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, _ key: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
