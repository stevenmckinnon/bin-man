import Foundation

/// Everything the MCP tools need to know about the outside world, so tests can point them at a
/// temporary home with fake apps and fake records.
public struct ToolEnvironment: Sendable {
    /// The user's home. Everything the tools look at must be inside it (`PathPolicy`).
    public var home: URL
    /// Where the app keeps `kerb.json`, `keep.json`, `last-scan.json`, `scan-history.json`,
    /// `decisions.json` and `history.json`. Nil: no records.
    public var supportDirectory: URL?
    /// Folders holding installed apps, for `find_app_leftovers`.
    public var appFolders: [URL]
    /// Folders holding command-line tools. A leftover named like a command (`node`, `gh`) belongs
    /// to a tool that is still installed even though it has no app.
    public var commandFolders: [URL]
    /// Where else installed software shows itself, and what the system knows. Its app and command
    /// folders are this environment's (see `world`).
    public var installed = InstalledWorld(appFolders: [])
    /// For the bin day. Nil: unknown.
    public var preferences: PreferencesStore?
    /// How long one tool call may spend walking and measuring before it answers with what it has.
    public var timeBudget: TimeInterval
    public var now: @Sendable () -> Date
    public var disk: @Sendable () -> DiskStats?
    /// Memory pressure and who's using memory, for `memory_overview`. Nil: not available.
    public var memory: @Sendable () -> MemoryLook?
    /// Applications folders `preview_uninstall` looks in (read-only).
    public var uninstallRoots: [URL] = []
    public var signing: any SigningReader = NoSigningReader()

    public init(home: URL, supportDirectory: URL?, appFolders: [URL], commandFolders: [URL] = [],
                preferences: PreferencesStore? = nil, timeBudget: TimeInterval = 12,
                now: @escaping @Sendable () -> Date = { Date() },
                disk: @escaping @Sendable () -> DiskStats? = { DiskStats.current() },
                memory: @escaping @Sendable () -> MemoryLook? = { nil }) {
        self.home = home
        self.supportDirectory = supportDirectory
        self.appFolders = appFolders
        self.commandFolders = commandFolders
        self.preferences = preferences
        self.timeBudget = timeBudget
        self.now = now
        self.disk = disk
        self.memory = memory
    }

    /// The real Mac, as this process sees it (`AppPaths`: an isolated development copy's own
    /// folders), for the app's head-office endpoint.
    public static func live() -> ToolEnvironment {
        let home = AppPaths.home
        let world = InstalledWorld.live(home: home)
        var env = ToolEnvironment(home: home, supportDirectory: SupportFiles.defaultDirectory, appFolders: world.appFolders,
                                  commandFolders: world.commandFolders, preferences: PreferencesStore(defaults: AppPaths.defaults),
                                  memory: { MemoryLook.live() })
        env.installed = world
        env.uninstallRoots = AppBundlePolicy.liveRoots
        env.signing = SystemSigningReader()
        return env
    }

    /// Everything that shows what's installed: the bin's index and the tools' are this one.
    var world: InstalledWorld {
        var world = installed
        world.appFolders = appFolders
        world.commandFolders = commandFolders
        return world
    }

    // MARK: Records (read fresh on every call: the user may keep something mid-conversation)

    var keepList: KeepList {
        guard let supportDirectory else { return KeepList() }
        return KeepListStore(directory: supportDirectory, readOnly: true).list
    }

    var policy: PathPolicy { PathPolicy(home: home, keep: keepList) }

    var kerb: KerbStore? {
        supportDirectory.map { KerbStore(directory: $0, readOnly: true) }
    }

    var lastScan: LastScanFile? {
        supportDirectory.flatMap { LastScanStore(url: $0.appendingPathComponent("last-scan.json")).load() }
    }

    /// The looks round the app has kept, for `what_changed`. Empty when there's no record.
    var scanHistory: ScanHistory {
        supportDirectory.map { ScanHistoryStore(directory: $0, readOnly: true).history } ?? ScanHistory()
    }

    /// What the user has turned down, for marking rows `turned_down`. Read-only: memory, never a refusal.
    var decisions: Decisions {
        supportDirectory.map { DecisionsStore(directory: $0, readOnly: true, now: now()).decisions } ?? Decisions()
    }

    /// What was collected, for `what_changed` to tell a collection from a bin shrinking by itself.
    var haulHistory: HaulHistory? {
        supportDirectory.map { HaulHistory(directory: $0, readOnly: true) }
    }
}

/// A "stop now" switch that flips itself when the time budget runs out.
final class Deadline: Sendable {
    let flag = CancellationFlag()
    private let end: Date

    init(seconds: TimeInterval) {
        end = Date().addingTimeInterval(seconds)
        let flag = self.flag
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(0, seconds)) { flag.cancel() }
    }

    var expired: Bool { flag.isCancelled || Date() >= end }
    var remaining: TimeInterval { max(0, end.timeIntervalSinceNow) }
}

/// How tool results describe things: compact, with human words *and* raw numbers.
struct ToolFormat {
    let home: String
    let now: Date

    init(home: URL, now: Date) {
        self.home = PathPolicy.realPath(home.path) ?? home.path
        self.now = now
    }

    /// `~/Downloads/foo` for anything in home; the full path otherwise.
    func display(_ path: String) -> String {
        if path == home { return "~" }
        let prefix = home.hasSuffix("/") ? home : home + "/"
        return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
    }

    /// Accepts `~`, `~/x`, absolute paths, and paths relative to home. Doesn't resolve anything.
    func expand(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("\""), path.hasSuffix("\""), path.count >= 2 { path = String(path.dropFirst().dropLast()) }
        if path == "~" || path.isEmpty { return home }
        if path.hasPrefix("~/") { return (home as NSString).appendingPathComponent(String(path.dropFirst(2))) }
        if path.hasPrefix("/") { return path }
        return (home as NSString).appendingPathComponent(path)
    }

    static func size(_ bytes: Int64) -> String { bytes.bytesString }
    /// For headlines people read: "empty" (or `zero`) rather than "Zero KB".
    static func spoken(_ bytes: Int64, zero: String = "empty") -> String { bytes == 0 ? zero : bytes.bytesString }

    /// "today", "yesterday", "3 days ago", "5 weeks ago", "8 months ago", "2 years ago".
    func ago(_ date: Date) -> String {
        let days = Int((now.timeIntervalSince(date) / 86_400).rounded(.down))
        switch days {
        case ..<0: return "in the future"
        case 0: return "today"
        case 1: return "yesterday"
        case 2..<14: return "\(days) days ago"
        case 14..<60: return "\(days / 7) weeks ago"
        case 60..<730: return "\(days / 30) months ago"
        default: return "\(days / 365) years ago"
        }
    }

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// `turned_down` (ago words) when the user turned this path, or a folder it's in, down before, and
    /// for "ask me again later" `ask_again_after`. Empty otherwise. Added beside `kept`, never instead
    /// of anything: it's memory for head office, not a check.
    func turnedDownFields(_ path: String, in decisions: Decisions, key: String = "turned_down") -> [String: JSONValue] {
        guard let entry = decisions.standing(ofResolved: path, now: now) else { return [:] }
        var out: [String: JSONValue] = [key: .string(ago(entry.at))]
        if entry.what == .later, let until = entry.until { out["ask_again_after"] = .string(Self.iso.string(from: until)) }
        return out
    }

    func dateFields(_ date: Date?) -> [String: JSONValue] {
        guard let date else { return [:] }
        return ["modified": .string(ago(date)), "modified_iso": .string(Self.iso.string(from: date))]
    }

    /// What a total leaves out, so it's honest.
    func excludes(_ m: BulkSizer.Measurement) -> [String: JSONValue] { excludes(privatePlaces: m.privatePlaces, notLooked: m.notLooked) }

    func excludes(privatePlaces: Int, notLooked: Int) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        var parts: [String] = []
        if privatePlaces > 0 {
            out["excludes_private_places"] = .int(Int64(privatePlaces))
            parts.append("\(privatePlaces) private place\(privatePlaces == 1 ? "" : "s")")
        }
        if notLooked > 0 {
            out["excludes_not_looked_in"] = .int(Int64(notLooked))
            parts.append("\(notLooked) place\(notLooked == 1 ? "" : "s") he couldn't look in (macOS, the cloud or another disk)")
        }
        if !parts.isEmpty { out["excludes"] = .string("The size leaves out \(parts.joined(separator: " and ")).") }
        return out
    }

    /// A finished measurement's size, or the unknown one, with what it leaves out.
    func sizeFields(_ m: BulkSizer.Measurement?) -> [String: JSONValue] {
        guard let m, m.complete else { return sizeFields(Int64?.none) }
        return sizeFields(m.bytes).merging(excludes(m)) { a, _ in a }
    }

    func sizeFields(_ bytes: Int64?) -> [String: JSONValue] {
        guard let bytes else { return ["size": "unknown (ran out of time measuring)", "bytes": .null] }
        return ["size": .string(Self.size(bytes)), "bytes": .int(bytes)]
    }
}

/// What's at a path, without following links.
struct Entry {
    enum Kind: String { case folder, file, app, package, symlink, other }

    let path: String
    let kind: Kind
    let modified: Date?
    /// For files: bytes on disk. Folders are measured separately.
    let fileBytes: Int64
    /// Kept in the cloud: never listed, never opened.
    var isDataless = false
    /// Which volume it's on.
    var device: Int32 = 0

    static func at(_ path: String) -> Entry? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let modified = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
        let kind: Kind
        switch st.st_mode & S_IFMT {
        case S_IFDIR:
            if path.lowercased().hasSuffix(".app") { kind = .app }
            else if FileWalker.isPackage(path: path) { kind = .package }
            else { kind = .folder }
        case S_IFREG: kind = .file
        case S_IFLNK: kind = .symlink
        default: kind = .other
        }
        return Entry(path: path, kind: kind, modified: modified, fileBytes: kind == .file ? Int64(st.st_blocks) * 512 : 0,
                     isDataless: st.st_flags & UInt32(SF_DATALESS) != 0, device: st.st_dev)
    }

    var isDirectoryLike: Bool { kind == .folder || kind == .app || kind == .package }
    var name: String { (path as NSString).lastPathComponent }
}
