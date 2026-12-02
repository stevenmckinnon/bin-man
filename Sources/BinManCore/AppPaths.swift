import Foundation
import os

/// Where Bin Man keeps its records and preferences, and which home folder it works in. Decided
/// once, at the very top of launch, and frozen the moment anything reads it.
///
/// Normally: `~/Library/Application Support/BinMan`, the app's own `UserDefaults`, and the real
/// home folder. The developer flags `--data-dir <path>` (and, with it, `--home <path>`) point
/// every store at a throwaway folder instead: kerb, keep list, history, last scan, preferences,
/// character state and head office's working folder all live there, so nothing a test run does
/// can reach the user's real records.
///
/// Isolation can't be half-applied: `isolate` must run before the first read of any property,
/// and calling it afterwards stops the process rather than leave some stores pointing at the
/// real folder and some at the test one.
public enum AppPaths {
    public struct Isolation: Sendable, Equatable {
        public let dataDirectory: URL
        /// A stand-in home folder inside the real one, or nil for the real home.
        public let home: URL?
    }

    public enum IsolationError: Error, CustomStringConvertible, Equatable {
        case notAbsolute(String)
        case realDataDirectory
        case homeWithoutDataDirectory
        case homeNotInsideRealHome(String)
        case homeMissing(String)
        case homePrivate(String)
        case couldNotCreate(String)

        public var description: String {
            switch self {
            case .notAbsolute(let p): "--data-dir and --home need absolute paths (got \(p))."
            case .realDataDirectory: "--data-dir can't be Bin Man's real data folder; it exists to keep tests away from it."
            case .homeWithoutDataDirectory: "--home needs --data-dir too, so the real kerb is never checked against a pretend home."
            case .homeNotInsideRealHome(let p): "--home must be a folder inside your real home (got \(p))."
            case .homePrivate(let p): "--home can't be in ~/Library or anywhere private, or hold somewhere private (got \(p))."
            case .homeMissing(let p): "--home folder doesn't exist: \(p)"
            case .couldNotCreate(let p): "Couldn't create the data folder \(p)."
            }
        }
    }

    private struct State {
        var isolation: Isolation?
        var frozen = false
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "paths")

    // MARK: Reading

    /// The real data folder, whatever isolation says. For checks only; never write here from a dev flag.
    /// Built from the account's home, like everything else here (see `realHome`).
    public static var realDataDirectory: URL {
        realHome.appendingPathComponent("Library/Application Support/BinMan", isDirectory: true)
    }

    /// The user's real home folder, as the account database has it (`getpwuid`). Not Foundation's
    /// `homeDirectoryForCurrentUser`, `NSHomeDirectory()` or `HOME`: those follow `CFFIXED_USER_HOME`
    /// and `HOME` in the environment, which whoever starts Bin Man chooses, and a home moved
    /// somewhere else would move every private place `PathPolicy` keeps out of sight with it.
    /// The developer's stand-in home is `--home`, which `home` honours and this never does.
    public static var realHome: URL { accountHome }

    private static let accountHome: URL = {
        let environment = ProcessInfo.processInfo.environment
        guard let path = accountHomePath() else {
            // Not expected on a working Mac; Foundation's answer is better than none.
            let fallback = FileManager.default.homeDirectoryForCurrentUser
            log.fault("No home folder in the account database; using \(fallback.path, privacy: .private)")
            return fallback
        }
        for name in ["CFFIXED_USER_HOME", "HOME"] {
            if let value = environment[name], value != path, (value as NSString).standardizingPath != path {
                log.notice("Ignoring \(name, privacy: .public) from the environment; the account's home folder is used")
            }
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    /// `pw_dir` for this process's user, or nil if the account database has no usable answer.
    static func accountHomePath(uid: uid_t = getuid()) -> String? {
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var size = max(Int(sysconf(Int32(_SC_GETPW_R_SIZE_MAX))), 4096)
        while true {
            var buffer = [CChar](repeating: 0, count: size)
            // `pw_dir` points into the buffer, so it's read while the buffer is pinned.
            let (status, path): (Int32, String?) = buffer.withUnsafeMutableBufferPointer { buf in
                let status = getpwuid_r(uid, &entry, buf.baseAddress!, buf.count, &result)
                guard status == 0, result != nil, let dir = entry.pw_dir else { return (status, nil) }
                return (status, String(cString: dir))
            }
            if status == ERANGE, size < 1 << 20 { size *= 4; continue }
            guard let path, path.hasPrefix("/") else { return nil }
            return path
        }
    }

    /// `~` and `~/…` against the real home; anything else as given.
    static func expandingTilde(_ path: String) -> String {
        if path == "~" { return realHome.path }
        if path.hasPrefix("~/") { return realHome.appendingPathComponent(String(path.dropFirst(2))).path }
        return path
    }

    /// The current isolation, if any. Reading it freezes the configuration.
    public static var isolation: Isolation? {
        state.withLock { s in
            s.frozen = true
            return s.isolation
        }
    }

    public static var isIsolated: Bool { isolation != nil }

    /// Where the kerb, keep list, history and last scan live.
    public static var dataDirectory: URL { isolation?.dataDirectory ?? realDataDirectory }

    /// The home folder Bin Man scans and polices, resolved, so every path the scanner records is
    /// canonical (a home moved to another volume and linked from /Users still compares equal).
    public static var home: URL {
        if let home = isolation?.home { return home }
        return resolvedRealHome
    }

    private static let resolvedRealHome: URL = {
        let real = realHome
        return PathPolicy.realPath(real.path).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? real
    }()

    /// Preferences: the app's own defaults normally; a plist inside the data folder when isolated.
    /// Worked out on first use (which freezes the configuration) and shared after that.
    public nonisolated(unsafe) static let defaults: UserDefaults = {
        guard let isolation else { return .standard }
        let file = isolation.dataDirectory.appendingPathComponent("preferences.plist").path
        // An absolute path as the suite name keeps the plist exactly there, not in ~/Library/Preferences.
        guard let suite = UserDefaults(suiteName: file) else {
            fatalError("Couldn't open isolated preferences at \(file)")
        }
        return suite
    }()

    /// The arguments that hand this process's isolation on to a child (`BinMan --mcp`).
    /// The only extra shape `ToolServerCommandLine` accepts after `--mcp`.
    public static var childArguments: [String] {
        guard let isolation else { return [] }
        return Array(ToolServerCommandLine.arguments(dataDirectory: isolation.dataDirectory.path,
                                                     home: isolation.home?.path).dropFirst())
    }

    // MARK: Isolating

    /// Reads `--data-dir` and `--home` from the command line and applies them. Returns nil when
    /// neither is given. Throws (and applies nothing) when they're unusable.
    @discardableResult
    public static func applyCommandLine(_ args: [String]) throws -> Isolation? {
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        let data = value("--data-dir"), home = value("--home")
        guard data != nil || home != nil else { return nil }
        guard let data else { throw IsolationError.homeWithoutDataDirectory }
        let isolation = try validate(dataDirectory: data, home: home)
        isolate(isolation)
        return isolation
    }

    /// Checks the folders and creates the data folder. Changes nothing global.
    public static func validate(dataDirectory raw: String, home rawHome: String?) throws -> Isolation {
        let expanded = expandingTilde(raw)
        guard expanded.hasPrefix("/") else { throw IsolationError.notAbsolute(raw) }
        let dataURL = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        // Checked before anything is created: a refused path must leave no trace (the first
        // version made the folder, then refused it, inside the real data folder).
        func overlapsReal(_ path: String) -> Bool {
            let real = (PathPolicy.realPath(realDataDirectory.path) ?? realDataDirectory.standardizedFileURL.path).lowercased()
            let p = path.lowercased()
            return p == real || p.hasPrefix(real + "/") || real.hasPrefix(p + "/")
        }
        var probe = dataURL.path
        while PathPolicy.realPath(probe) == nil, probe != "/" { probe = (probe as NSString).deletingLastPathComponent }
        let resolvedPrefix = PathPolicy.realPath(probe) ?? probe
        let projected = resolvedPrefix + String(dataURL.path.dropFirst(probe.count))
        if overlapsReal(dataURL.path) || overlapsReal(projected) { throw IsolationError.realDataDirectory }
        do {
            try FileManager.default.createDirectory(at: dataURL, withIntermediateDirectories: true)
        } catch {
            throw IsolationError.couldNotCreate(dataURL.path)
        }
        let resolvedData = PathPolicy.realPath(dataURL.path) ?? dataURL.path
        let real = PathPolicy.realPath(realDataDirectory.path) ?? realDataDirectory.path
        let lower = resolvedData.lowercased(), realLower = real.lowercased()
        // Neither the real folder, nor inside it, nor a parent of it.
        if lower == realLower || lower.hasPrefix(realLower + "/") || realLower.hasPrefix(lower + "/") {
            throw IsolationError.realDataDirectory
        }
        var homeURL: URL?
        if let rawHome {
            let h = expandingTilde(rawHome)
            guard h.hasPrefix("/") else { throw IsolationError.notAbsolute(rawHome) }
            guard let resolved = PathPolicy.realPath(h) else { throw IsolationError.homeMissing(h) }
            let realHomePath = PathPolicy.realPath(realHome.path) ?? realHome.path
            guard resolved.hasPrefix(realHomePath + "/") else { throw IsolationError.homeNotInsideRealHome(resolved) }
            guard mayStandIn(resolved, realHome: realHomePath) else { throw IsolationError.homePrivate(resolved) }
            homeURL = URL(fileURLWithPath: resolved, isDirectory: true)
        }
        return Isolation(dataDirectory: URL(fileURLWithPath: resolvedData, isDirectory: true), home: homeURL)
    }

    /// `PathPolicy`'s private places are paths below home, so a stand-in home that is, is inside or
    /// holds one of the real home's would move them out of its sight. Both paths resolved.
    static func mayStandIn(_ path: String, realHome: String) -> Bool {
        let real = PathPolicy(home: URL(fileURLWithPath: realHome), moveFacts: AlwaysMovable())
        guard let relative = real.relativeToHome(path), !relative.isEmpty else { return false }
        let lower = relative.lowercased()
        return lower != "library" && !lower.hasPrefix("library/")
            && real.sensitiveReason(relative) == nil && PathPolicy.holdsSensitive(relative) == nil
    }

    /// Points everything at `isolation`. Must come before anything reads a path.
    public static func isolate(_ isolation: Isolation) {
        let applied: Bool = state.withLock { s in
            guard !s.frozen else { return false }
            s.isolation = isolation
            s.frozen = true
            return true
        }
        guard applied else {
            // Some store has already opened the real folder; carrying on would mix the two.
            fatalError("AppPaths.isolate called after paths were already in use")
        }
        log.notice("Isolated data folder: \(isolation.dataDirectory.path, privacy: .private)")
    }
}
