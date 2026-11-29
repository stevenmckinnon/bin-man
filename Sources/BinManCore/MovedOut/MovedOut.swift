import Foundation

/// What can be said about a leftover from its path alone: which place it's in, whose id it carries,
/// what kind of thing it is, and whether that id is one the "Moved out" bin may ever list. Pure, so
/// the kerb, its validation and the collector ask exactly what the finder asked.
public enum MovedOutRules {
    /// Nothing of an app's may have changed for this long.
    public static let quietDays = 60
    /// Fewer apps than this outside /System and the index isn't believed.
    public static let fewestApps = 5

    /// Where the bin looks. Never Group Containers (shared between apps), launch agents (a sign of
    /// life, not a leftover) or crash reports.
    public static let places: [AppLeftovers.Place] = [
        .caches, .logs, .savedState, .httpStorages, .webKit, .applicationSupport, .containers, .preferences, .applicationScripts,
    ]

    /// The exact bundle id a ~/Library child is named after, or nil. Only the suffix its place uses
    /// is taken off, and what's left must be a reverse-DNS id and nothing else.
    public static func bundleID(of name: String, in place: AppLeftovers.Place) -> String? {
        var owner = name
        func dropping(_ suffix: String) -> Bool {
            guard owner.lowercased().hasSuffix(suffix) else { return false }
            owner = String(owner.dropLast(suffix.count))
            return true
        }
        switch place {
        case .preferences: guard dropping(".plist") else { return nil }
        case .savedState: guard dropping(".savedstate") else { return nil }
        case .httpStorages: _ = dropping(".binarycookies")
        case .caches, .logs, .webKit, .applicationSupport, .containers, .applicationScripts: break
        case .preferencesByHost, .groupContainers, .launchAgents, .crashReports: return nil
        }
        return isExactID(owner) ? owner : nil
    }

    /// First parts a real app's id starts with. A folder called `my.app.data` isn't an app.
    static let topLevels: Set<String> = [
        "com", "org", "net", "io", "co", "app", "dev", "me", "us", "uk", "de", "fr", "jp", "ru", "cc", "tv", "ai", "sh", "ch", "eu",
        "it", "es", "nl", "se", "no", "fi", "dk", "pl", "cz", "at", "be", "ca", "au", "nz", "in", "cn", "kr", "br", "xyz", "info",
        "biz", "tech", "cloud", "software", "design", "studio", "tools", "gg", "to", "so", "im", "is", "la", "ly", "fm", "am", "li",
        "sk", "hu", "ro", "gr", "pt", "ie", "il", "tr", "ua", "games", "live", "run", "pro", "company", "email", "ink", "space",
    ]

    /// Last parts that mean a file, not an app.
    private static let fileWords: Set<String> = [
        "db", "sqlite", "sqlite3", "json", "log", "txt", "xml", "plist", "lock", "lockfile", "tmp", "bak", "cache", "data", "old",
    ]

    /// Three parts or more, each a plain word, starting the way reverse-DNS ids start, and not a
    /// file name or a generated one.
    static func isExactID(_ owner: String) -> Bool {
        let parts = owner.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (3...8).contains(parts.count), topLevels.contains(parts[0].lowercased()) else { return false }
        for part in parts {
            guard let first = part.unicodeScalars.first, part.unicodeScalars.allSatisfy({ allowed.contains($0) }),
                  alphanumeric.contains(first) else { return false }
        }
        guard let last = parts.last, !fileWords.contains(last.lowercased()), UUID(uuidString: last) == nil,
              !last.allSatisfy(\.isNumber) else { return false }
        return true
    }

    private static let alphanumeric = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    private static let allowed = alphanumeric.union(CharacterSet(charactersIn: "-_"))

    /// `com.microsoft.VSCode` → `com.microsoft`. Two-part ids are their own maker.
    static func maker(of id: String) -> String? {
        let parts = id.lowercased().split(separator: ".")
        guard parts.count >= 2 else { return nil }
        return parts.prefix(2).joined(separator: ".")
    }

    /// Makers whose ids belong to many people (code hosts), to libraries other apps carry inside
    /// them, or to the system and command-line tools. An id like that says nothing about which app
    /// left it, so nothing of theirs is ever listed.
    static let sharedMakers: Set<String> = [
        // Code hosts, frameworks and templates.
        "com.github", "io.github", "com.gitlab", "io.gitlab", "com.googlecode", "net.sourceforge", "org.sourceforge", "com.electron",
        "org.electron", "com.electronjs", "com.yourcompany", "com.mycompany", "com.todesktop", "com.install4j", "com.jetbrains", "org.qt-project", "com.trolltech", "com.macromedia",
        "com.unity", "com.unity3d", "com.epicgames", "org.wxwidgets", "org.eclipse", "com.adobe", "com.microsoft", "com.google",
        // Libraries that write under their own name from inside other apps.
        "org.sparkle-project", "com.hackemist", "com.onevcat", "com.alamofire", "com.crashlytics", "com.plausiblelabs", "com.segment",
        "com.mixpanel", "com.amplitude", "com.bugsnag", "io.sentry", "com.firebase", "com.facebook", "com.appsflyer", "com.squareup",
        "com.pusher", "com.launchdarkly", "com.optimizely", "com.intercom", "io.intercom", "com.zendesk", "io.branch", "com.adjust",
        "com.newrelic", "com.datadoghq", "com.instabug", "com.rollbar", "com.revenuecat", "com.onesignal", "com.braze", "com.posthog",
        "com.paddle", "com.devmate", "com.countly", "com.raygun", "com.tencent", "com.umeng", "com.airbnb", "com.pinterest",
        // The system's and tools'.
        "com.apple", "is.workflow", "org.cups", "org.swift", "org.carthage", "org.cocoapods", "org.python", "org.nodejs", "org.gnu",
        "org.x", "org.macosforge", "com.oracle", "net.java", "org.openjdk", "com.azul", "com.openssh", "org.openssh", "org.webkit",
        "com.vercel", "com.heroku", "com.supabase", "com.cloudflare", "com.amazonaws", "com.docker", "sh.brew", "com.hashicorp",
        "com.nvidia", "com.intel", "com.logitech", "com.logi", "com.wacom", "com.parallels", "com.vmware",
        // Bin Man's own (and every other uk.co maker, which the first two parts can't tell apart).
        "uk.co", "com.binman",
        // Country second levels: the first two parts aren't a maker.
        "co.uk", "com.au", "co.jp", "co.nz", "com.br", "au.com", "nz.co", "jp.co", "br.com", "cn.com", "com.cn", "tr.com", "kr.co",
        "in.co", "pl.com", "za.co",
    ]

    /// Parts that mean a command-line tool, a daemon or a library rather than an app.
    private static let toolWords: Set<String> = ["cli", "cmd", "sdk", "daemon", "lib", "framework", "sparkle", "shipit"]

    /// Why an id is never the bin's business, whatever's installed. Nil when it may be.
    static func reserved(_ id: String) -> String? {
        let lower = id.lowercased()
        let parts = lower.split(separator: ".").map(String.init)
        if AppLeftovers.isApple(lower) || lower.contains("com.apple.") { return "it's Apple's" }
        if lower.contains("binman") || lower.contains("bin-man") { return "it's Bin Man's own" }
        if AppLeftovers.systemNames.contains(lower) { return "it's the system's" }
        if let maker = maker(of: lower), sharedMakers.contains(maker) { return "its maker's name is shared" }
        if parts.contains(where: toolWords.contains) { return "it's a tool's or a library's" }
        if let why = PathPolicy.privateApp(lower) { return "it's \(why)" }
        return nil
    }

    /// Kinds an app makes for itself and makes again: "Put the crumbs out" covers these and nothing else.
    /// WebKit data and cookies aren't: they hold sign-ins, and what web pages saved for the user.
    public static func isRebuildable(_ place: AppLeftovers.Place, name: String) -> Bool {
        switch place {
        case .caches, .logs, .savedState: return true
        case .httpStorages: return !name.lowercased().hasSuffix(".binarycookies")
        default: return false
        }
    }

    /// The place, name and id of a path, when it's a direct child of one of the bin's places, named
    /// after an id the bin may list. `relative` is below home.
    static func locate(relative: String) -> (place: AppLeftovers.Place, name: String, id: String)? {
        let parts = relative.split(separator: "/").map(String.init)
        guard parts.count == 3, parts[0].lowercased() == "library",
              let place = places.first(where: { $0.rawValue.lowercased() == parts[1].lowercased() }),
              let id = bundleID(of: parts[2], in: place), reserved(id) == nil else { return nil }
        return (place, parts[2], id)
    }

    /// May this be put out from the "Moved out" bin, or collected? Everything `PathPolicy.mayBin`
    /// demands, and it must be one of the bin's own things by its path; plus the one exception the
    /// bin needs, the same one uninstalling has: a removed app's whole container, named exactly after
    /// it. Nothing that is, or holds, something private.
    public static func mayBin(_ url: URL, policy: PathPolicy) -> PathPolicy.Verdict {
        let listing = policy.mayList(url)
        guard case .allowed(let resolved) = listing else { return listing }
        guard let relative = policy.relativeToHome(resolved.path) else { return .denied("It's outside your home folder.") }
        guard let found = locate(relative: relative) else { return .denied("It isn't something a removed app left.") }
        // Something inside it was kept: taking the whole would take that too.
        let inside = resolved.path.lowercased() + "/"
        if policy.keep.entries.contains(where: { $0.path.lowercased().hasPrefix(inside) }) {
            return .denied("It holds something you asked Bin Man to keep.")
        }
        return LeftoverPolicy.mayBin(url, owners: found.place == .containers ? [found.id] : [], policy: policy)
    }

    private static let plainWords: Set<String> = [
        "app", "mac", "macos", "osx", "desktop", "client", "macapp", "ios", "main", "release", "production", "prod", "stable", "free",
        "launcher", "helper", "agent", "installer", "updater", "daemon", "service", "gui", "application",
    ]

    /// "com.acme.SketchPad" → "SketchPad"; "com.acme.sketchpad.mac" → "Sketchpad". The id itself when
    /// nothing in it reads like a name.
    public static func friendlyName(_ id: String) -> String {
        let parts = id.split(separator: ".").map(String.init)
        guard let word = parts.dropFirst().last(where: { !plainWords.contains($0.lowercased()) && $0.contains(where: \.isLetter) }) else { return id }
        let spaced = word.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return spaced == spaced.lowercased() ? spaced.prefix(1).uppercased() + spaced.dropFirst() : spaced
    }
}

extension AppLeftovers.Installed {
    /// For the probe.
    public var summary: String { "\(AppLeftovers.ownApps(self)) apps outside /System, \(bundleIDs.count) ids, \(makers.count) makers, \(commands.count) commands" + (problem.map { ", PROBLEM: \($0)" } ?? "") }

    /// What on this Mac an id could belong to, in plain words, or nil when nothing could: the exact
    /// id, a longer or shorter one of the same app, anything from the same maker, or an app or
    /// command with one of the id's own words for a name. Always errs towards "somebody's".
    func claim(on id: String) -> String? {
        let lower = id.lowercased()
        if bundleIDs.contains(lower) { return "something with that id is installed" }
        for other in bundleIDs where lower.hasPrefix(other + ".") || other.hasPrefix(lower + ".") {
            return "part of it (\(other)) is installed"
        }
        if let maker = MovedOutRules.maker(of: lower), makers.contains(maker) { return "something else from \(maker) is installed" }
        for part in lower.split(separator: ".").dropFirst() {
            let word = AppLeftovers.squash(String(part))
            guard word.count >= 3 else { continue }
            if names.contains(word) { return "an app called \(part) is installed" }
            if commands.contains(word) || commands.contains(String(part)) { return "a command called \(part) is installed" }
        }
        return nil
    }
}

/// One thing a removed app left.
public struct MovedOutItem: Sendable, Equatable {
    public let path: String
    public let place: AppLeftovers.Place
    /// The id it's named after (an extension's may be longer than its app's).
    public let id: String
    public let kind: LeftoverKind
    public let rebuildable: Bool
    /// The newest change in it. For a guarded container, only its own folder's date.
    public let lastChanged: Date?
    public let hold: HoldReason?
}

/// Everything one removed app left.
public struct MovedOutApp: Sendable, Equatable {
    /// The shortest of its ids: a removed app's extensions are listed under it.
    public let id: String
    public var items: [MovedOutItem]
    public var name: String { MovedOutRules.friendlyName(id) }
}

public struct MovedOutSearch: Sendable {
    /// Why nothing is listed at all.
    public enum Problem: Sendable, Equatable {
        /// Something that says what's installed couldn't be read.
        case unreadable(String)
        case tooFewApps(Int)

        public var reason: String {
            switch self {
            case .unreadable(let what): "He couldn't tell what's installed: \(what)."
            case .tooFewApps(let n): "He only found \(n) app\(n == 1 ? "" : "s") installed, which can't be the whole story."
            }
        }
    }

    public var apps: [MovedOutApp] = []
    public var problem: Problem?
    /// Candidate ids left alone: somebody installed could own them.
    public var claimed = 0
    /// …something of theirs, or their maker's, changed lately or couldn't be checked.
    public var recent = 0
    public var kept = 0
    /// For the probe: each id left alone and why.
    public var leftAlone: [String: String] = [:]

    public init() {}
}

/// Finds what removed apps left in ~/Library, for the "Moved out" bin and (as the answer it marks
/// as certain) head office's `find_app_leftovers`. Read-only. Anything unsure is left out.
public struct MovedOutFinder: Sendable {
    public struct Limits: Sendable {
        /// How deep inside each thing changes are looked for, and how many entries.
        public var depth = 6
        public var entries = 40_000
        public var seconds: TimeInterval = 3
        public init() {}
    }

    public let policy: PathPolicy
    public let world: InstalledWorld
    public var limits = Limits()
    private let now: Date

    public init(policy: PathPolicy, world: InstalledWorld, now: Date = Date()) {
        self.policy = policy
        self.world = world
        self.now = now
    }

    private var cutoff: Date { now.addingTimeInterval(-Double(MovedOutRules.quietDays) * 86_400) }

    /// `installed`: an index already built from this world.
    public func search(installed given: AppLeftovers.Installed? = nil, cancel: CancellationFlag = CancellationFlag()) -> MovedOutSearch {
        var out = MovedOutSearch()
        let installed = given ?? world.index()
        if let problem = Self.problem(installed) { out.problem = problem; return out }

        let library = policy.home.appendingPathComponent("Library", isDirectory: true).path
        struct Found { let path: String; let name: String; let place: AppLeftovers.Place; let id: String }
        var found: [Found] = []
        /// Makers with a sign of life anywhere, and what it was.
        var alive: [String: String] = [:]

        for place in MovedOutRules.places {
            let folder = (library as NSString).appendingPathComponent(place.rawValue)
            // The place itself must be where it says: a Caches folder that's a link is left alone.
            guard let real = PathPolicy.realPath(folder), PathPolicy.samePath(real, folder),
                  let names = try? QuietFolder.names(folder) else { continue }
            for name in names.sorted() where !name.hasPrefix(".") {
                if cancel.isCancelled { return MovedOutSearch() }
                guard let id = MovedOutRules.bundleID(of: name, in: place), MovedOutRules.reserved(id) == nil else { continue }
                let path = (folder as NSString).appendingPathComponent(name)
                guard let entry = Self.stamp(path) else { continue }
                // A preferences file or a cookie jar is a file; everything else is a folder. Links never.
                let wantsFile = place == .preferences || (place == .httpStorages && name.lowercased().hasSuffix(".binarycookies"))
                guard entry.type == (wantsFile ? S_IFREG : S_IFDIR) else { continue }
                found.append(Found(path: path, name: name, place: place, id: id))
            }
        }

        // Who's claimed: cheap checks first, then LaunchServices for what's left.
        var verdicts: [String: String?] = [:]
        for item in found where verdicts[item.id.lowercased()] == nil {
            verdicts[item.id.lowercased()] = Self.claim(on: item.id, installed: installed, facts: world.facts)
        }
        for (id, why) in verdicts { if let why { out.claimed += 1; out.leftAlone[id] = why } }
        let free = found.filter { (verdicts[$0.id.lowercased()] ?? nil) == nil }

        // Signs of life in places the bin never lists from: a whole maker is left alone for one.
        for (place, name, modified) in signsOfLife(in: library) where modified > cutoff {
            let lower = name.lowercased()
            for item in free {
                guard let maker = MovedOutRules.maker(of: item.id) else { continue }
                if lower == maker || lower.hasPrefix(maker + ".") || lower.contains("." + maker + ".") {
                    alive[maker] = "\(place)/\(name) changed lately"
                }
            }
        }

        var checked: [(Found, MovedOutItem)] = []
        for item in free {
            if cancel.isCancelled { return MovedOutSearch() }
            guard let maker = MovedOutRules.maker(of: item.id) else { continue }
            let url = URL(fileURLWithPath: item.path)
            let hold = policy.hold(url)
            let changed: Date?
            if hold == .needsFullDiskAccess {
                // Looking inside isn't allowed either. Its folder's own date is all there is; it's
                // only ever shown, and checked properly once it can be.
                let own = Self.stamp(item.path)?.modified
                changed = own
                if own == nil || own! > cutoff { alive[maker] = alive[maker] ?? "\(item.name) changed lately"; continue }
            } else {
                switch Self.lastChange(in: item.path, cutoff: cutoff, limits: limits, cancel: cancel) {
                case .quiet(let date): changed = date
                case .recent: alive[maker] = alive[maker] ?? "\(item.name) changed lately"; continue
                case .unknown: alive[maker] = alive[maker] ?? "\(item.name) couldn't be checked"; continue
                }
            }
            checked.append((item, MovedOutItem(path: item.path, place: item.place, id: item.id, kind: LeftoverKind(item.place),
                                               rebuildable: MovedOutRules.isRebuildable(item.place, name: item.name),
                                               lastChanged: changed, hold: hold)))
        }

        var recentIDs = Set<String>()
        var byApp: [String: MovedOutApp] = [:]
        let ids = Set(checked.map { $0.0.id.lowercased() })
        for item in free {
            if let maker = MovedOutRules.maker(of: item.id), let why = alive[maker] {
                recentIDs.insert(item.id.lowercased())
                out.leftAlone[item.id.lowercased()] = why
            }
        }
        for (item, leftover) in checked where !recentIDs.contains(item.id.lowercased()) {
            // Kept, or not something that may be binned: left out.
            if policy.keep.entry(coveringResolved: item.path) != nil { out.kept += 1; continue }
            guard MovedOutRules.mayBin(URL(fileURLWithPath: item.path), policy: policy).isAllowed else { continue }
            let lower = item.id.lowercased()
            let root = ids.filter { lower.hasPrefix($0 + ".") }.min { $0.count < $1.count } ?? lower
            if byApp[root] == nil {
                let spelled = checked.first { $0.0.id.lowercased() == root }?.0.id ?? item.id
                byApp[root] = MovedOutApp(id: spelled, items: [])
            }
            byApp[root]?.items.append(leftover)
        }
        out.recent = recentIDs.count
        // A preferences file alone could be a library's or an installer's: only an app has the rest.
        for (root, app) in byApp where app.items.allSatisfy({ $0.place == .preferences }) {
            byApp[root] = nil
            out.leftAlone[root] = "only a preferences file, which isn't enough to say it was an app"
        }
        out.apps = byApp.values.sorted { $0.id.lowercased() < $1.id.lowercased() }
        return out
    }

    static func problem(_ installed: AppLeftovers.Installed) -> MovedOutSearch.Problem? {
        if let why = installed.problem { return .unreadable(why) }
        let apps = AppLeftovers.ownApps(installed)
        return apps < MovedOutRules.fewestApps ? .tooFewApps(apps) : nil
    }

    /// The index's answer, then LaunchServices': for the id and for each shorter id it extends
    /// (`com.foo.App` for `com.foo.App.Helper`).
    static func claim(on id: String, installed: AppLeftovers.Installed, facts: any InstalledFacts) -> String? {
        if let why = installed.claim(on: id) { return why }
        var parts = id.split(separator: ".")
        while parts.count >= 3 {
            let candidate = parts.joined(separator: ".")
            if facts.knowsApp(withID: candidate) { return "macOS knows an app with the id \(candidate)" }
            parts.removeLast()
        }
        return nil
    }

    /// Entries of the places the bin only watches, with their own dates.
    private func signsOfLife(in library: String) -> [(String, String, Date)] {
        var out: [(String, String, Date)] = []
        for place in [AppLeftovers.Place.preferencesByHost, .groupContainers, .launchAgents] {
            let folder = (library as NSString).appendingPathComponent(place.rawValue)
            for name in (try? QuietFolder.names(folder)) ?? [] where !name.hasPrefix(".") {
                guard let modified = Self.stamp((folder as NSString).appendingPathComponent(name))?.modified else { continue }
                out.append((place.rawValue, name, modified))
            }
        }
        return out
    }

    /// What a path is and when it changed, links not followed. (`Entry.at` also asks whether it's a
    /// package, which is slow for hundreds of folders with dots in their names.)
    static func stamp(_ path: String) -> (type: mode_t, modified: Date)? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return (st.st_mode & S_IFMT, Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9))
    }

    enum Change: Equatable {
        case quiet(Date)
        case recent
        /// Too big, too slow, or somewhere that couldn't be read: counts as recent.
        case unknown
    }

    /// The newest change to a thing or anything in it, folders included, to a bounded depth. Links
    /// are dated, never followed. Finder's own files don't count, but the folder they're in may.
    static func lastChange(in path: String, cutoff: Date, limits: Limits = Limits(), cancel: CancellationFlag = CancellationFlag()) -> Change {
        guard let top = stamp(path) else { return .unknown }
        var newest = top.modified
        if newest > cutoff { return .recent }
        guard top.type == S_IFDIR else { return .quiet(newest) }
        let started = Date()
        var seen = 0
        var stack: [(String, Int)] = [(path, 0)]
        while let (folder, depth) = stack.popLast() {
            guard let names = try? QuietFolder.names(folder) else { return .unknown }
            for name in names {
                seen += 1
                if seen > limits.entries { return .unknown }
                if seen % 256 == 0, cancel.isCancelled || Date().timeIntervalSince(started) > limits.seconds { return .unknown }
                if ProjectActivity.isJunk(name) { continue }
                // Something private in it: nothing to do with him, whatever its date.
                if PrivatePlaces.shared.why(name: name) != nil { return .unknown }
                let child = (folder as NSString).appendingPathComponent(name)
                guard let entry = stamp(child) else { return .unknown }
                if entry.modified > newest {
                    newest = entry.modified
                    if newest > cutoff { return .recent }
                }
                if entry.type == S_IFDIR, depth + 1 < limits.depth { stack.append((child, depth + 1)) }
            }
        }
        return .quiet(newest)
    }
}

/// Run once per scan, shared by the bin's sources and by Caches and Logs (which leave the bin's
/// things to it, so nothing is counted twice).
final class MovedOutOnce: Sendable {
    private let state: LockedSearch
    private let make: @Sendable (CancellationFlag) -> MovedOutSearch

    init(_ make: @escaping @Sendable (CancellationFlag) -> MovedOutSearch) {
        self.make = make
        state = LockedSearch()
    }

    func value(cancel: CancellationFlag) -> MovedOutSearch {
        state.get { make(cancel) }
    }

    private final class LockedSearch: @unchecked Sendable {
        private let lock = NSLock()
        private var search: MovedOutSearch?
        func get(_ make: () -> MovedOutSearch) -> MovedOutSearch {
            lock.lock()
            defer { lock.unlock() }
            if let search { return search }
            let made = make()
            search = made
            return made
        }
    }
}

/// Asked again at the moment of collection: has the app been installed since, or is something using
/// what it left? The index is built afresh for each collection.
public struct MovedOutGuard: Sendable {
    public let world: InstalledWorld
    private let now: @Sendable () -> Date

    public init(world: InstalledWorld, now: @escaping @Sendable () -> Date = { Date() }) {
        self.world = world
        self.now = now
    }

    /// Why this stays on the kerb, or nil. `installed`: the index built for this collection.
    func problem(with url: URL, installed: AppLeftovers.Installed, policy: PathPolicy) -> CollectProblem? {
        guard let relative = policy.relativeToHome(url.path), let found = MovedOutRules.locate(relative: relative) else {
            return CollectProblem(code: .refused, message: "It isn't something a removed app left.")
        }
        if let problem = MovedOutFinder.problem(installed) {
            return CollectProblem(code: .refused, message: "\(problem.reason) It stays until he can.")
        }
        if let why = MovedOutFinder.claim(on: found.id, installed: installed, facts: world.facts) {
            return CollectProblem(code: .changed, message: "It may be in use again: \(why). Left where it is.")
        }
        let cutoff = now().addingTimeInterval(-Double(MovedOutRules.quietDays) * 86_400)
        switch MovedOutFinder.lastChange(in: url.path, cutoff: cutoff) {
        case .quiet: return nil
        case .recent: return CollectProblem(code: .changed, message: "Something has changed it lately, so it may be in use. Left where it is.")
        case .unknown: return CollectProblem(code: .refused, message: "Bin Man couldn't check when it was last used. Left where it is.")
        }
    }
}
