import Foundation

/// Why a place wasn't looked in (and so has no size).
public enum SurveyNotLooked: String, Sendable, Hashable, CaseIterable {
    /// Looking would make macOS ask a new question, or fail: needs Full Disk Access.
    case needsFullDiskAccess
    /// macOS wouldn't open it.
    case refused
    /// It belongs to another user, or its permissions keep this one out.
    case noPermission
    /// Another disk is mounted there.
    case otherVolume
    /// A folder kept in the cloud: listing it would download it.
    case cloud

    /// Plain words for a row.
    public var explanation: String {
        switch self {
        case .needsFullDiskAccess: "Not looked in: needs Full Disk Access."
        case .refused: "Not looked in: macOS wouldn't allow it. Full Disk Access usually changes that."
        case .noPermission: "Not looked in: it belongs to the system or another user."
        case .otherVolume: "Not looked in: that's another disk."
        case .cloud: "Not looked in: it's kept in the cloud, and looking would download it."
        }
    }

    /// Full Disk Access would (usually) change it.
    public var fullDiskAccessHelps: Bool { self == .needsFullDiskAccess || self == .refused }
}

/// How a survey is run. The defaults are the app's; tests shrink them.
public struct SurveyOptions: Sendable {
    /// Things smaller than this don't get a row of their own.
    public var floor: Int64 = 1_000_000
    /// Files with a row of their own in one folder.
    public var filesPerFolder = 100
    /// Unopened places named in one folder (all are counted).
    public var namesPerFolder = 40
    /// Folders and files held at once, before the floor rises.
    public var ceiling = 150_000
    /// How deep the tree of rows goes; anything below counts towards the folder at this depth.
    public var depth = 48
    public var threads = 6
    /// Places (below home, lowercased) not to open.
    public var guarded: Set<String> = []
    /// The names and dates of simulators, from their device.plist (`SimulatorDevice`).
    public var namesSimulators = false
    /// An app being uninstalled: the one thing outside home that's ever measured.
    var isApp = false
    /// Ends at the first private place met.
    var stopsAtPrivate = false
    /// Tests only: called after each folder is read, before it's added up.
    var afterRead: (@Sendable (String) -> Void)?

    public init(guarded: Set<String> = []) { self.guarded = guarded }

    /// Totals only: no rows, no names.
    static func sizeOnly(for policy: PathPolicy, threads: Int, isApp: Bool = false) -> SurveyOptions {
        var options = SurveyOptions(guarded: guardedPlaces(for: policy))
        options.floor = .max
        options.depth = 0
        options.threads = threads
        options.isApp = isApp
        return options
    }

    /// The weigh-in's own.
    public static func weighIn(for policy: PathPolicy) -> SurveyOptions {
        var options = SurveyOptions(guarded: guardedPlaces(for: policy))
        options.namesSimulators = SimulatorDevice.readsDevicePlist
        return options
    }

    /// Places where looking without Full Disk Access makes macOS ask about other apps' data or the
    /// media library. The ordinary scan never goes near them, so nor does the survey.
    static let promptingPlaces: Set<String> = [
        "library/containers", "library/group containers", "library/daemon containers",
        "music/music", "music/itunes", "pictures/photo booth library",
    ]

    /// With Full Disk Access, nothing. In a stand-in home nothing is guarded either.
    public static func guardedPlaces(for policy: PathPolicy, realHome: URL = AppPaths.realHome) -> Set<String> {
        let real = PathPolicy.realPath(realHome.path) ?? realHome.path
        if policy.moveFacts.hasFullDiskAccess { return [] }
        if policy.home.path == real { return promptingPlaces }
        // Tests and the smoke run can still guard a place in a stand-in home through their facts.
        return promptingPlaces.filter { policy.moveFacts.isGuarded(policy.home.path + "/" + $0 + "/x") }
    }
}

/// A simulated device's name and when it was last started, from the one file inside a device's
/// folder that Bin Man reads: `device.plist`.
public struct SimulatorDevice: Sendable, Hashable {
    /// The one switch: with this off, device.plist is never opened and simulators are listed by their
    /// folders' names and sizes. (Then PRIVACY.md's sentence about it goes too.)
    public static let readsDevicePlist = true

    /// Below home.
    static let folder = "/Library/Developer/CoreSimulator/Devices"

    public let name: String
    /// "iOS 26.2".
    public let runtime: String?
    public let lastBooted: Date?

    public init(name: String, runtime: String?, lastBooted: Date?) {
        self.name = name
        self.runtime = runtime
        self.lastBooted = lastBooted
    }

    /// Never a link, never bigger than a plist has any business being.
    static func read(folder: String) -> SimulatorDevice? {
        let fd = open(folder + "/device.plist", O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_flags & UInt32(SF_DATALESS) == 0,
              st.st_size > 0, st.st_size <= 65_536 else { return nil }
        var data = Data(count: Int(st.st_size))
        let got = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        guard got > 0 else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(from: data.prefix(got), options: [], format: nil) as? [String: Any],
              let name = plist["name"] as? String, !name.isEmpty else { return nil }
        return SimulatorDevice(name: String(name.prefix(80)), runtime: (plist["runtime"] as? String).flatMap(runtimeName),
                               lastBooted: plist["lastBootedAt"] as? Date)
    }

    /// `com.apple.CoreSimulator.SimRuntime.iOS-26-2` as "iOS 26.2".
    static func runtimeName(_ id: String) -> String? {
        guard let last = id.split(separator: ".").last else { return nil }
        let parts = last.split(separator: "-")
        guard let system = parts.first, parts.count > 1 else { return String(last.prefix(40)) }
        return "\(system == "xrOS" ? "visionOS" : system) \(parts.dropFirst().joined(separator: "."))"
    }
}

/// One line of the survey.
public struct SurveyRow: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case folder
        /// One thing to a person, though it's a folder on disk.
        case package
        case file
        /// Everything here too small for a row.
        case smaller
        /// Files kept in the cloud, taking up nothing here.
        case cloudFiles
        /// Private places: not looked in, not named, not measured.
        case privatePlaces
        case notLooked(SurveyNotLooked)
    }

    public var id: String { path }
    public let kind: Kind
    public let name: String
    /// Absolute. Made up (and never shown) for the lines that aren't one place.
    public let path: String
    /// Allocated on disk.
    public let bytes: Int64
    /// Files inside (or how many things, for the lines that aren't one place).
    public let files: Int
    public let modified: Date?
    /// Still being weighed.
    public var isMeasuring = false
    /// The survey stopped before this was finished.
    public var isPartial = false
    public var privateInside = 0
    public var notLookedInside = 0
    public var cloudInside = 0
    public var simulator: SimulatorDevice?

    public init(kind: Kind, name: String, path: String, bytes: Int64 = 0, files: Int = 0, modified: Date? = nil) {
        self.kind = kind
        self.name = name
        self.path = path
        self.bytes = bytes
        self.files = files
        self.modified = modified
    }

    /// A real place on disk that was weighed.
    public var isItem: Bool { kind == .folder || kind == .package || kind == .file }
    public var canDrillIn: Bool { kind == .folder }
    public var isMeasured: Bool { isItem || kind == .smaller }
}

/// One folder of the survey, biggest first.
public struct SurveyFolder: Sendable, Equatable {
    /// Names below the root.
    public let path: [String]
    public let url: URL
    public let bytes: Int64
    public let files: Int
    public let rows: [SurveyRow]
    public let isMeasuring: Bool
    public let isPartial: Bool
    /// Rows are only for things at least this big.
    public let floor: Int64

    public init(path: [String], url: URL, bytes: Int64, files: Int, rows: [SurveyRow], isMeasuring: Bool = false,
                isPartial: Bool = false, floor: Int64 = 1_000_000) {
        self.path = path
        self.url = url
        self.bytes = bytes
        self.files = files
        self.rows = rows
        self.isMeasuring = isMeasuring
        self.isPartial = isPartial
        self.floor = floor
    }
}

/// How a survey is getting on, or how it ended.
public struct SurveyProgress: Sendable, Equatable {
    public enum State: Sendable, Equatable { case notStarted, walking, finished, stopped }

    public var state: State
    public var bytes: Int64
    public var files: Int
    public var folders: Int
    public var privatePlaces: Int
    /// "your mail", "SSH keys": what sort of places, for saying why. Never their contents.
    public var privateWhys: Set<String>
    public var notLooked: [SurveyNotLooked: Int]
    public var cloudFiles: Int
    public var floor: Int64
    /// Folders and files held in memory.
    public var kept: Int
    public var startedAt: Date?
    public var endedAt: Date?
    /// The folder he's in.
    public var current: String

    public init(state: State = .notStarted, bytes: Int64 = 0, files: Int = 0, folders: Int = 0, privatePlaces: Int = 0,
                privateWhys: Set<String> = [], notLooked: [SurveyNotLooked: Int] = [:], cloudFiles: Int = 0,
                floor: Int64 = 1_000_000, kept: Int = 0, startedAt: Date? = nil, endedAt: Date? = nil, current: String = "") {
        self.state = state
        self.bytes = bytes
        self.files = files
        self.folders = folders
        self.privatePlaces = privatePlaces
        self.privateWhys = privateWhys
        self.notLooked = notLooked
        self.cloudFiles = cloudFiles
        self.floor = floor
        self.kept = kept
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.current = current
    }

    public var isWalking: Bool { state == .walking }
    public var isOver: Bool { state == .finished || state == .stopped }
    public var isPartial: Bool { state == .stopped }
    public var duration: TimeInterval? {
        guard let startedAt else { return nil }
        return (endedAt ?? Date()).timeIntervalSince(startedAt)
    }
    /// Everything not looked in, the private places aside.
    public var notLookedTotal: Int { notLooked.values.reduce(0, +) }
    /// What Full Disk Access would (usually) open up.
    public var fullDiskAccessCount: Int { notLooked.reduce(0) { $0 + ($1.key.fullDiskAccessHelps ? $1.value : 0) } }
}

/// What the disk says is used against what was found in home. No breakdown of the rest is invented.
public struct SurveyReckoning: Sendable, Equatable {
    /// Everything used on the disk home is on, as macOS counts it (purgeable space included).
    public let used: Int64
    public let found: Int64
    /// What macOS says about its own share. Nil when home is on another disk, or it can't be read.
    public let system: SystemSpace?

    public init(used: Int64, found: Int64, system: SystemSpace? = nil) {
        self.used = used
        self.found = found
        self.system = system
    }

    /// The rest: macOS, other users, snapshots, purgeable space, and places not looked in. Nil when
    /// more was found than the disk says is used (copies that share storage count in full).
    public var rest: Int64? { found <= used ? used - found : nil }

    /// Lines smaller than this aren't worth reading: they stay in what he couldn't name.
    static let lineFloor: Int64 = 10_000_000

    /// The rest, a line for each part that has a figure of its own, and last what's left over. They
    /// add up to `rest`. Empty when there's nothing to name, or when shared copies in home leave
    /// less over than macOS itself takes: then the sums can't be trusted, and nothing's split.
    public var lines: [SurveyRestLine] {
        guard let rest, let system else { return [] }
        let named = [SurveyRestLine(.macOS, system.macOS), SurveyRestLine(.startup, system.startup), SurveyRestLine(.swap, system.swap)]
            .filter { $0.bytes >= Self.lineFloor }
        let left = rest - named.reduce(0) { $0 + $1.bytes }
        guard !named.isEmpty, left >= 0 else { return [] }
        return left > 0 ? named + [SurveyRestLine(.unknown, left)] : named
    }

    /// Used space on the volume holding `home`. (Capacity minus what's free right now, which is not
    /// the toolbar's figure: that one counts space macOS could clear as free.)
    public static func used(home: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        guard let values = try? home.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity, total > 0 else { return nil }
        return Int64(total) - Int64(available)
    }
}
