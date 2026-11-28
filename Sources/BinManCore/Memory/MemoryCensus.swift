import Darwin
import Foundation

// Who is using memory, for the user's own apps.
//
// Calls (public `libproc`, read-only, verified on macOS 27.2):
// - `proc_listallpids`: every pid on the Mac (about 800 on a busy one).
// - `proc_pidinfo(PROC_PIDTBSDINFO)`: owner uid, parent pid and start time. It fails with EPERM for
//   processes that aren't the caller's (root daemons, `_windowserver`…), which is the filter we want.
// - `proc_pidpath`: the executable's path, used to find the app bundle a helper lives in.
// - `proc_pid_rusage(RUSAGE_INFO_V4).ri_phys_footprint`: the physical footprint, the figure
//   Activity Monitor's "Memory" column and `footprint(1)` show. Not RSS (which double-counts shared
//   pages and leaves out compressed ones).
//
// What it deliberately doesn't use: `responsibility_get_pid_responsible_for_pid` and friends are
// private API. Helpers are tied to their app by where their executable lives (inside `Foo.app`)
// and, failing that, by the parent chain. The cost of that honesty: processes macOS starts *for*
// an app (Safari's and Mail's WebKit page processes, launched by launchd from inside WebKit's
// framework) can't be tied to it, so they count in the quiet "macOS and background items" line.

/// One process, as the process table reports it.
public struct ProcessRecord: Sendable, Equatable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    /// The executable's path, when the kernel would say.
    public var path: String?
    /// Physical footprint in bytes.
    public var footprint: Int64
    public var started: Date?

    public init(pid: Int32, ppid: Int32, uid: UInt32, path: String?, footprint: Int64, started: Date? = nil) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.path = path
        self.footprint = footprint
        self.started = started
    }
}

/// Where process records come from: the real Mac, or a fixture.
public protocol ProcessTable: Sendable {
    /// The processes the caller may look at (on the real Mac: the user's own).
    func processes() -> [ProcessRecord]
}

/// The real process table: the user's own processes only (the kernel won't describe anyone else's).
public struct SystemProcessTable: ProcessTable {
    public init() {}

    public func processes() -> [ProcessRecord] {
        let uid = getuid()
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let found = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        guard found > 0 else { return [] }
        var out: [ProcessRecord] = []
        out.reserveCapacity(min(found, 600))
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(found) where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == uid else { continue }
            var usage = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0 else { continue } // gone between the list and now
            let length = proc_pidpath(pid, &path, UInt32(path.count))
            let started = info.pbi_start_tvsec > 0
                ? Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6) : nil
            out.append(ProcessRecord(pid: pid, ppid: Int32(info.pbi_ppid), uid: info.pbi_uid,
                                     path: length > 0 ? String(cString: path) : nil,
                                     footprint: Int64(clamping: usage.ri_phys_footprint), started: started))
        }
        return out
    }
}

/// A running app, as `NSRunningApplication` (in the app) or its own Info.plist (in the head-office
/// tool) describes it.
public struct RunningAppInfo: Sendable, Equatable {
    public enum Kind: String, Sendable, Codable {
        /// In the Dock, with windows.
        case regular
        /// A menu bar app (LSUIElement / accessory).
        case menuBar
        /// Never shown (LSBackgroundOnly / prohibited): helpers, agents.
        case background
    }

    public var pid: Int32
    /// The bundle's real path (symlinks resolved), no trailing slash.
    public var bundlePath: String
    public var bundleID: String?
    public var name: String
    public var launched: Date?
    public var isActive: Bool
    public var isHidden: Bool
    public var kind: Kind

    public init(pid: Int32, bundlePath: String, bundleID: String?, name: String, launched: Date? = nil,
                isActive: Bool = false, isHidden: Bool = false, kind: Kind = .regular) {
        self.pid = pid
        self.bundlePath = bundlePath
        self.bundleID = bundleID
        self.name = name
        self.launched = launched
        self.isActive = isActive
        self.isHidden = isHidden
        self.kind = kind
    }

    /// Without AppKit (the head-office tool): every process that is the main executable of a
    /// bundle (`X.app/Contents/MacOS/x`) is taken as that app, described by its Info.plist.
    public static func inferred(from processes: [ProcessRecord],
                                info: (String) -> [String: Any]? = { Bundle(path: $0)?.infoDictionary }) -> [RunningAppInfo] {
        var byBundle: [String: RunningAppInfo] = [:]
        for p in processes {
            guard let path = p.path, let bundle = MemoryCensus.mainBundle(ofExecutable: path) else { continue }
            if let existing = byBundle[bundle], existing.pid < p.pid { continue }
            let plist = info(bundle) ?? [:]
            func flag(_ key: String) -> Bool {
                if let b = plist[key] as? Bool { return b }
                if let s = plist[key] as? String { return s == "1" || s.lowercased() == "yes" || s.lowercased() == "true" }
                if let n = plist[key] as? NSNumber { return n.boolValue }
                return false
            }
            let kind: Kind = flag("LSBackgroundOnly") ? .background : flag("LSUIElement") ? .menuBar : .regular
            let name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String)
                ?? ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            byBundle[bundle] = RunningAppInfo(pid: p.pid, bundlePath: bundle, bundleID: plist["CFBundleIdentifier"] as? String,
                                              name: name, launched: p.started, kind: kind)
        }
        return Array(byBundle.values)
    }
}

/// One app's share of memory: the app and all its helpers.
public struct AppMemory: Sendable, Equatable, Identifiable {
    /// The bundle path: stable across censuses, so rows keep their place.
    public var id: String { bundlePath }
    public var name: String
    public var bundleID: String?
    public var bundlePath: String
    /// The app's own process (the one asked to quit).
    public var pid: Int32
    /// Every process counted, the app's own first.
    public var pids: [Int32]
    /// Physical footprint of them all, in bytes.
    public var footprint: Int64
    public var launched: Date?
    /// The frontmost app.
    public var isActive: Bool
    public var isHidden: Bool
    public var kind: RunningAppInfo.Kind

    public init(name: String, bundleID: String?, bundlePath: String, pid: Int32, pids: [Int32], footprint: Int64,
                launched: Date?, isActive: Bool = false, isHidden: Bool = false, kind: RunningAppInfo.Kind = .regular) {
        self.name = name
        self.bundleID = bundleID
        self.bundlePath = bundlePath
        self.pid = pid
        self.pids = pids
        self.footprint = footprint
        self.launched = launched
        self.isActive = isActive
        self.isHidden = isHidden
        self.kind = kind
    }

    public var processCount: Int { pids.count }
    /// Processes besides the app's own.
    public var helpers: Int { max(0, pids.count - 1) }
    /// For remembering this run of the app (a relaunch is a new one).
    public var sessionKey: String { "\(bundlePath)|\(pid)" }
}

/// The whole picture: apps worth listing, and one quiet total for everything else.
public struct MemoryCensus: Sendable, Equatable {
    /// Biggest first.
    public var apps: [AppMemory]
    /// The user's processes that aren't part of a listed app: background helpers, command-line
    /// tools not started from an app, macOS's own agents running as the user, Bin Man, Finder.
    public var background: Int64
    public var backgroundProcesses: Int
    public var takenAt: Date

    public init(apps: [AppMemory], background: Int64, backgroundProcesses: Int, takenAt: Date = Date()) {
        self.apps = apps
        self.background = background
        self.backgroundProcesses = backgroundProcesses
        self.takenAt = takenAt
    }

    public static let empty = MemoryCensus(apps: [], background: 0, backgroundProcesses: 0, takenAt: .distantPast)

    public var total: Int64 { apps.reduce(background) { $0 + $1.footprint } }
    public func app(_ id: String) -> AppMemory? { apps.first { $0.id == id } }

    /// Groups `processes` under the apps in `apps`.
    ///
    /// A process belongs to the innermost `.app` on its own path that is a running app the user
    /// can see: a top-level bundle that's a Dock or menu bar app, or a nested bundle that's a Dock
    /// app in its own right (Simulator inside Xcode). Helper bundles (Chrome Helper inside Chrome)
    /// are background, so their processes fall through to the app around them. A process with no
    /// such bundle on its path (a command-line tool) belongs to the nearest ancestor that has one
    /// (`node` → `zsh` → `login` → Terminal). Anything left, and every excluded app (see
    /// `MemoryExclusions`), counts in `background`.
    public static func build(processes allProcesses: [ProcessRecord], apps: [RunningAppInfo], selfPID: Int32,
                             ownBundlePath: String? = nil, ownUID: UInt32 = getuid(), now: Date = Date()) -> MemoryCensus {
        // Only the user's own: anyone else's processes (root's, `_windowserver`'s) are never listed
        // or counted (the real table can't measure them anyway).
        let processes = allProcesses.filter { $0.uid == ownUID }
        var byPID: [Int32: ProcessRecord] = [:]
        for p in processes { byPID[p.pid] = p }
        var owners: [String: RunningAppInfo] = [:]
        for app in apps where app.kind != .background {
            let nested = isNested(app.bundlePath)
            guard !nested || app.kind == .regular else { continue }
            // Two copies of the same bundle: the older one speaks for it.
            if let existing = owners[app.bundlePath], existing.pid < app.pid { continue }
            owners[app.bundlePath] = app
        }

        func ownerOnPath(_ path: String?) -> String? {
            guard let path else { return nil }
            return appBundles(onPath: path).first { owners[$0] != nil }
        }
        var memo: [Int32: String?] = [:]
        func owner(of record: ProcessRecord) -> String? {
            if let known = memo[record.pid] { return known }
            var found = ownerOnPath(record.path)
            if found == nil {
                var seen: Set<Int32> = [record.pid]
                var next = record.ppid
                while next > 1, seen.count < 64, !seen.contains(next), let parent = byPID[next] {
                    seen.insert(next)
                    if let known = memo[next] { found = known; break }
                    if let o = ownerOnPath(parent.path) { found = o; break }
                    next = parent.ppid
                }
            }
            memo[record.pid] = found
            return found
        }

        var groups: [String: [ProcessRecord]] = [:]
        var background: Int64 = 0, backgroundCount = 0
        for p in processes {
            // Bin Man's own process is never part of anyone's total, even when it was started from
            // inside another app (a Terminal, an editor): that app isn't "me".
            if p.pid != selfPID, let o = owner(of: p) {
                groups[o, default: []].append(p)
            } else {
                background += p.footprint
                backgroundCount += 1
            }
        }

        var listed: [AppMemory] = []
        for (path, members) in groups {
            guard let app = owners[path] else { continue }
            let total = members.reduce(Int64(0)) { $0 + $1.footprint }
            let excluded = MemoryExclusions.reason(bundlePath: path, bundleID: app.bundleID, pids: [app.pid],
                                                   selfPID: selfPID, ownBundlePath: ownBundlePath) != nil
            // An app whose own process isn't among the user's (or has gone) can't be asked to quit.
            if excluded || !members.contains(where: { $0.pid == app.pid }) {
                background += total
                backgroundCount += members.count
                continue
            }
            let ordered = [app.pid] + members.map(\.pid).filter { $0 != app.pid }.sorted()
            let launched = app.launched ?? byPID[app.pid]?.started
            listed.append(AppMemory(name: app.name, bundleID: app.bundleID, bundlePath: path, pid: app.pid, pids: ordered,
                                    footprint: total, launched: launched, isActive: app.isActive, isHidden: app.isHidden,
                                    kind: app.kind))
        }
        listed.sort { $0.footprint != $1.footprint ? $0.footprint > $1.footprint : $0.name < $1.name }
        return MemoryCensus(apps: listed, background: background, backgroundProcesses: backgroundCount, takenAt: now)
    }

    /// Every `.app` bundle on an executable's path, innermost first.
    static func appBundles(onPath path: String) -> [String] {
        var out: [String] = []
        var prefix = ""
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            prefix += "/" + component
            if component.lowercased().hasSuffix(".app") { out.append(prefix) }
        }
        return out.reversed()
    }

    /// `X.app` when `path` is `X.app/Contents/MacOS/<executable>`.
    static func mainBundle(ofExecutable path: String) -> String? {
        let macOS = (path as NSString).deletingLastPathComponent
        let contents = (macOS as NSString).deletingLastPathComponent
        let bundle = (contents as NSString).deletingLastPathComponent
        guard (macOS as NSString).lastPathComponent == "MacOS", (contents as NSString).lastPathComponent == "Contents",
              bundle.lowercased().hasSuffix(".app") else { return nil }
        return bundle
    }

    /// A bundle inside another bundle (a helper, or an app shipped inside another app).
    static func isNested(_ bundlePath: String) -> Bool {
        appBundles(onPath: bundlePath).count > 1
    }
}

/// What Bin Man will never list or offer to quit, whatever asks. Checked when the census is built
/// and again by `QuitDesk` before anything is sent to a process.
public enum MemoryExclusions {
    /// Parts of macOS that run as the user but are the Mac itself, by bundle id. (Most live under
    /// /System/Library and are caught by `protectedPrefixes` too; this list doesn't rely on paths.)
    public static let bundleIDs: Set<String> = [
        "com.apple.finder",               // Finder: quitting it just relaunches it, and the desktop blinks
        "com.apple.dock",                 // the Dock, Mission Control, Launchpad
        "com.apple.loginwindow",          // the login session itself: quitting it logs you out
        "com.apple.WindowServer",         // draws every window (runs as _windowserver anyway)
        "com.apple.systemuiserver",       // menu bar extras
        "com.apple.controlcenter",        // Control Center and the menu bar's right-hand side
        "com.apple.notificationcenterui", // notifications and widgets
        "com.apple.Spotlight",
        "com.apple.WindowManager",        // Stage Manager
        "com.apple.coreservices.uiagent",
    ]

    /// Bin Man itself, every flavour (the app, the update test build).
    public static let ownBundleIDPrefix = "uk.co.stevenmckinnon.binman"

    /// Where macOS keeps its own agents and services. Apps the user opens from /System/Applications
    /// (Mail, Music, Safari's cryptex) are deliberately not in here.
    public static let protectedPrefixes = [
        "/System/Library/",
        "/System/Volumes/Preboot/Cryptexes/OS/",
        "/System/Cryptexes/OS/",
        "/Library/Apple/",
        "/usr/",
        "/bin/",
        "/sbin/",
    ]

    /// Why this app may not be listed or quit; nil when it may.
    public static func reason(bundlePath: String, bundleID: String?, pids: [Int32], selfPID: Int32,
                              ownBundlePath: String?) -> String? {
        if pids.contains(selfPID) { return "That's me." }
        if let ownBundlePath, bundlePath == ownBundlePath { return "That's me." }
        if let id = bundleID {
            if id.hasPrefix(ownBundleIDPrefix) { return "That's me." }
            if bundleIDs.contains(id) { return "That's part of macOS." }
        }
        if protectedPrefixes.contains(where: { bundlePath.hasPrefix($0) }) { return "That's part of macOS." }
        guard bundlePath.lowercased().hasSuffix(".app") else { return "That isn't an app." }
        return nil
    }

    public static func reason(for app: AppMemory, selfPID: Int32, ownBundlePath: String?) -> String? {
        reason(bundlePath: app.bundlePath, bundleID: app.bundleID, pids: [app.pid], selfPID: selfPID,
               ownBundlePath: ownBundlePath)
    }
}
