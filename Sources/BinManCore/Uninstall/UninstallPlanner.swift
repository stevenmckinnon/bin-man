import Foundation

/// The kinds of things an app leaves around the house, in the order the card lists them.
public enum LeftoverKind: String, Codable, Sendable, CaseIterable {
    case applicationSupport
    case caches
    case preferences
    case savedState
    case logs
    case webData
    case containers
    case groupContainers
    case crashReports
    case launchAgents
    case scripts

    public var title: String {
        switch self {
        case .applicationSupport: "Application Support"
        case .caches: "Caches"
        case .preferences: "Preferences"
        case .savedState: "Saved Application State"
        case .logs: "Logs"
        case .webData: "HTTP storage and WebKit data"
        case .containers: "Containers"
        case .groupContainers: "Group Containers"
        case .crashReports: "Crash reports"
        case .launchAgents: "Launch agents"
        case .scripts: "Application Scripts"
        }
    }

    /// What the user made or set up in the app: documents, databases, libraries, scripts. Never
    /// ticked without a deliberate act ("Also remove its data", or a tick by hand), however
    /// confidently it matched: Docker's container is the user's images and volumes.
    public var isData: Bool { [.applicationSupport, .containers, .groupContainers, .scripts].contains(self) }

    /// Ticked by default when confidently matched, for an uninstall: what the app makes for itself
    /// and remakes (caches, logs, saved windows, crash reports, web data), its preferences (small,
    /// and an uninstalled app doesn't need them), and its own launch agents (they'd start a missing
    /// program).
    public var tickedOnUninstall: Bool { !isData }

    /// Ticked by default in a leftovers-only tidy (the app stays installed and in use): only what
    /// it remakes by itself. Its preferences and launch agents stay unticked: clearing them resets
    /// or breaks an app that's still there.
    public var tickedWhenAppStays: Bool { [.caches, .logs, .savedState, .crashReports, .webData].contains(self) }

    init(_ place: AppLeftovers.Place) {
        switch place {
        case .applicationSupport: self = .applicationSupport
        case .caches: self = .caches
        case .preferences, .preferencesByHost: self = .preferences
        case .savedState: self = .savedState
        case .logs: self = .logs
        case .httpStorages, .webKit: self = .webData
        case .applicationScripts: self = .scripts
        case .containers: self = .containers
        case .groupContainers: self = .groupContainers
        case .launchAgents: self = .launchAgents
        case .crashReports: self = .crashReports
        }
    }
}

public struct Leftover: Sendable, Equatable, Identifiable, Codable {
    public enum Confidence: String, Sendable, Codable {
        /// Matched by bundle id (or a group it's entitled to): ticked.
        case confident
        /// Matched by name only: shown, unticked, "might be this app's".
        case possible
    }

    public var id: String { path }
    public let path: String
    public let kind: LeftoverKind
    public let confidence: Confidence
    /// How it was matched, for the card and the probe.
    public let evidence: String
    public var bytes: Int64
    /// Matched, but this user can't move it (it belongs to the system, or macOS guards it): shown,
    /// never ticked, never put out.
    public var hold: HoldReason?

    public init(path: String, kind: LeftoverKind, confidence: Confidence, evidence: String, bytes: Int64, hold: HoldReason? = nil) {
        self.path = path
        self.kind = kind
        self.confidence = confidence
        self.evidence = evidence
        self.bytes = bytes
        self.hold = hold
    }

    public var name: String { (path as NSString).lastPathComponent }
}

/// Something that matched but is left alone, and why.
public struct LeftAlone: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let kind: LeftoverKind
    public let why: String
    /// Left because another installed app uses it too.
    public let shared: Bool

    public init(path: String, kind: LeftoverKind, why: String, shared: Bool) {
        self.path = path
        self.kind = kind
        self.why = why
        self.shared = shared
    }
}

/// Everything the uninstall card shows for one app.
public struct UninstallPlan: Sendable {
    public let app: AppBundleInfo
    public var appBytes: Int64
    public var lastOpened: Date?
    /// Offered, grouped by kind on the card, biggest first within a kind.
    public var items: [Leftover]
    public var leftAlone: [LeftAlone]

    public init(app: AppBundleInfo, appBytes: Int64, lastOpened: Date?, items: [Leftover], leftAlone: [LeftAlone]) {
        self.app = app
        self.appBytes = appBytes
        self.lastOpened = lastOpened
        self.items = items
        self.leftAlone = leftAlone
    }

    public var confident: [Leftover] { items.filter { $0.confidence == .confident } }

    /// What's ticked when the card opens: confident matches of the kinds that default on.
    /// `appStays`: the leftovers-only tidy of an app Bin Man can't move.
    public func defaultTicks(appStays: Bool) -> Set<String> {
        Set(items.filter { $0.confidence == .confident && $0.hold == nil && (appStays ? $0.kind.tickedWhenAppStays : $0.kind.tickedOnUninstall) }.map(\.path))
    }

    /// "Its data": what "Also remove its data" ticks (the confident ones) and what stays otherwise.
    public var data: [Leftover] { items.filter(\.kind.isData) }
    public var dataBytes: Int64 { data.reduce(0) { $0 + $1.bytes } }
    public var sensitiveLeftAlone: [LeftAlone] { leftAlone.filter { !$0.shared } }

    /// The ids and group names whose containers belong to this app, recorded with each kerb item
    /// so collection can check a container against them again.
    public var owners: [String] {
        var out = [app.bundleID.lowercased()] + app.innerBundleIDs.map { $0.lowercased() }
        out += app.signing.appGroups.map { $0.lowercased() }
        // Containers matched by team prefix carry their own names.
        out += items.filter { $0.kind == .containers || $0.kind == .groupContainers }.map { $0.name.lowercased() }
        return Array(Set(out)).sorted()
    }
}

/// Works out what in ~/Library belongs to one installed app. Conservative on purpose: deleting
/// another app's settings because a name looked alike is the worst thing an uninstaller can do.
///
/// - Bundle id matches (`com.figma.Desktop`, `com.figma.Desktop.helper`, and the ids of the
///   helpers, login items and extensions inside the app) are confident: ticked.
/// - Group Containers match when the app is entitled to that group, or the name is its team
///   prefix plus its bundle id. Confident.
/// - Launch agents match by file name, or when the program they run is inside the app.
/// - Crash reports match by the program's name when that name is distinctive.
/// - A folder named exactly like the app (Info.plist names or the file name) is only possible:
///   shown unticked as "might be this app's", and never for short or generic names.
/// - When a match also fits another installed app better (a longer id: `com.foo.App.Pro` isn't
///   `com.foo.App`'s), it's theirs. When another installed app uses the same thing (the same
///   group, the same id, the maker's shared folder), it's left alone and the card says with whom.
/// - Nothing `PathPolicy` keeps out of, nothing that *holds* something it keeps out of (a
///   browser's `Application Support/Google` holds Chrome's profile), and nothing kept.
public struct UninstallPlanner: Sendable {
    public let policy: PathPolicy
    /// Folders holding installed apps (the Applications roots and their vendor folders).
    public let appFolders: [URL]
    public let signing: SigningReader

    public init(policy: PathPolicy, appFolders: [URL], signing: SigningReader = SystemSigningReader()) {
        self.policy = policy
        self.appFolders = appFolders
        self.signing = signing
    }

    /// Names never matched on their own: too short or too common to mean one app.
    static let genericNames: Set<String> = [
        "notes", "mail", "music", "photos", "news", "maps", "books", "calendar", "contacts", "messages", "reminders",
        "preview", "safari", "home", "files", "app", "apps", "data", "cache", "caches", "logs", "log", "settings",
        "config", "default", "shared", "support", "helper", "update", "updater", "launcher", "installer", "agent",
        "electron", "chromium", "browser", "player", "editor", "studio", "code", "terminal", "console", "desktop",
        "client", "server", "service", "sync", "backup", "media", "video", "audio", "camera", "screen", "tools",
        "utility", "utilities", "plugin", "plugins", "extensions", "documents", "downloads", "temp", "tmp", "local",
        "user", "users", "web", "webkit", "http", "network", "cloud", "drive", "store", "games", "game", "chat",
    ]

    /// Folders makers share between their apps: never one app's to take.
    static let vendorFolders: Set<String> = [
        "adobe", "microsoft", "google", "jetbrains", "autodesk", "corel", "mozilla", "apple", "omnigroup",
        "thebrowsercompany", "setapp", "steam", "valve", "epicgames", "blizzard", "logitech", "elgato", "nvidia",
        "intel", "amd", "oracle", "vmware", "parallels", "docker", "github", "atlassian", "zoom", "slack",
        "macpaw", "rogueamoeba", "panic", "objectivedevelopment", "eltima", "wacom", "canon", "epson", "hp", "brother",
    ]

    /// The roots and the plain folders one level down in them (vendor folders hold apps too):
    /// everywhere the index of installed apps should look.
    public static func appFolders(roots: [URL]) -> [URL] {
        roots + roots.flatMap { root -> [URL] in
            ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
                .filter { !$0.hasPrefix(".") && !$0.lowercased().hasSuffix(".app") }
                .map { root.appendingPathComponent($0, isDirectory: true) }
                .filter { Entry.at($0.path)?.kind == .folder }
        }
    }

    public func plan(for app: AppBundleInfo, measure: Bool = true, now: Date = Date()) -> UninstallPlan {
        let installed = AppLeftovers.installed(appFolders: appFolders, commandFolders: [])
        // Everyone else: other bundles, by canonical path. Another copy of the same app counts.
        // (A vendor folder is seen from its root and on its own, so the same app can be indexed twice.)
        var seenPaths = Set<String>()
        let others = installed.apps.filter { !PathPolicy.samePath($0.path, app.path) && seenPaths.insert($0.path.lowercased()).inserted }
        let ownIDs = Self.ownIDs(app, others: others)
        let otherIDs = others.compactMap { $0.bundleID?.lowercased() }
        let sameAppElsewhere = others.filter { $0.bundleID?.lowercased() == app.bundleID.lowercased() }
        let teamPrefix = app.teamID.map { $0.lowercased() + "." }
        let library = policy.home.appendingPathComponent("Library", isDirectory: true).path
        let squashedNames = Set(app.names.map(AppLeftovers.squash).filter { $0.count >= 4 && !Self.genericNames.contains($0) })
        let otherNames = Set(others.flatMap { $0.names.map(AppLeftovers.squash) })
        let vendor = AppLeftovers.vendor(of: app.bundleID.lowercased())
        let vendorWord = vendor.flatMap { $0.split(separator: ".").last.map(String.init) }
        let sameVendor = others.filter { other in
            guard let id = other.bundleID?.lowercased(), let vendor else { return false }
            return AppLeftovers.vendor(of: id) == vendor && !id.hasPrefix("com.apple.")
        }
        // Groups another installed app is entitled to: only read when this app has groups at all.
        var groupUsers: [String: [String]] = [:]
        if !app.signing.appGroups.isEmpty {
            for other in others {
                for group in signing.signing(ofBundleAt: other.path).appGroups {
                    if groupUsers[group.lowercased()]?.contains(Self.name(other)) != true {
                        groupUsers[group.lowercased(), default: []].append(Self.name(other))
                    }
                }
            }
        }

        var items: [Leftover] = []
        var leftAlone: [LeftAlone] = []
        let privateApp = PathPolicy.sensitiveApp(app.bundleID)

        func consider(_ path: String, _ kind: LeftoverKind, _ confidence: Leftover.Confidence, _ evidence: String) {
            if items.contains(where: { $0.path == path }) || leftAlone.contains(where: { $0.path == path }) { return }
            if let privateApp, [.applicationSupport, .containers, .groupContainers, .webData].contains(kind) {
                leftAlone.append(LeftAlone(path: path, kind: kind,
                                           why: "It's \(privateApp)'s own data (vaults, profiles, sign-ins). Bin Man leaves it alone.",
                                           shared: false))
                return
            }
            let relative = policy.relativeToHome(path) ?? path
            if let why = policy.sensitiveReason(relative) {
                leftAlone.append(LeftAlone(path: path, kind: kind, why: "That's \(why). Bin Man leaves it alone.", shared: false))
                return
            }
            if let why = PathPolicy.holdsSensitive(relative) {
                leftAlone.append(LeftAlone(path: path, kind: kind, why: "It holds \(why). Bin Man leaves it alone.", shared: false))
                return
            }
            if policy.keep.entry(coveringResolved: path) != nil {
                leftAlone.append(LeftAlone(path: path, kind: kind, why: PathPolicy.keptReason, shared: false))
                return
            }
            if let entry = policy.keep.entry(insideResolved: path) {
                leftAlone.append(LeftAlone(path: path, kind: kind, why: PathPolicy.holdsKept(entry), shared: false))
                return
            }
            if !sameAppElsewhere.isEmpty, confidence == .confident {
                leftAlone.append(LeftAlone(path: path, kind: kind,
                                           why: "Shared with \(sameAppElsewhere.map(Self.name).joined(separator: ", ")) (another copy of this app).",
                                           shared: true))
                return
            }
            items.append(Leftover(path: path, kind: kind, confidence: confidence, evidence: evidence, bytes: 0,
                                  hold: policy.hold(URL(fileURLWithPath: path))))
        }

        /// Which of this app's ids an owner name belongs to, unless another app's id fits it better.
        func ownID(for owner: String) -> String? {
            var lower = owner.lowercased()
            if let teamPrefix, lower.hasPrefix(teamPrefix) { lower = String(lower.dropFirst(teamPrefix.count)) }
            guard let mine = ownIDs.filter({ lower == $0 || lower.hasPrefix($0 + ".") }).max(by: { $0.count < $1.count }) else { return nil }
            if otherIDs.contains(where: { ($0 == lower || lower.hasPrefix($0 + ".")) && $0.count > mine.count }) { return nil }
            return mine
        }

        for place in AppLeftovers.Place.allCases {
            let folder = (library as NSString).appendingPathComponent(place.rawValue)
            guard let names = try? QuietFolder.names(folder) else { continue }
            let kind = LeftoverKind(place)
            for name in names.sorted() where !name.hasPrefix(".") {
                let path = (folder as NSString).appendingPathComponent(name)
                if place == .crashReports {
                    if let exe = app.executable, Self.isCrashReport(name, of: exe), Self.distinctive(exe, others: others) {
                        consider(path, kind, .confident, "a crash report filed under \(exe), the app's program")
                    }
                    continue
                }
                guard let owner = AppLeftovers.owner(of: name, in: place) else { continue }
                if AppLeftovers.isApple(owner) && !app.bundleID.lowercased().hasPrefix("com.apple") { continue }

                if place == .groupContainers {
                    let lower = owner.lowercased()
                    let entitled = app.signing.appGroups.contains { $0.lowercased() == lower }
                    let teamMatch = teamPrefix.map { lower.hasPrefix($0) } == true && ownID(for: owner) != nil
                    guard entitled || teamMatch else { continue }
                    if let users = groupUsers[lower], !users.isEmpty {
                        leftAlone.append(LeftAlone(path: path, kind: kind, why: "Shared with \(users.joined(separator: ", ")).", shared: true))
                        continue
                    }
                    consider(path, kind, .confident, entitled ? "the app is entitled to the group \(owner)" : "its team and bundle id")
                    continue
                }

                if let id = ownID(for: owner) {
                    let evidence = id == app.bundleID.lowercased() ? "named after its bundle id (\(app.bundleID))"
                        : "named after \(id), a part of the app"
                    consider(path, kind, .confident, evidence)
                    continue
                }

                if place == .launchAgents {
                    if let program = Self.launchAgentProgram(path), program.lowercased().hasPrefix(app.path.lowercased() + "/") {
                        consider(path, kind, .confident, "it starts a program inside the app")
                    }
                    continue
                }

                // The maker's own short id (`com.figma`) or folder (`Adobe`): shared when the maker
                // has other apps here, otherwise only possibly this one's.
                let squashed = AppLeftovers.squash(owner)
                let isVendorID = vendor.map { owner.lowercased() == $0 } == true
                let isVendorFolder = vendorWord.map { squashed == AppLeftovers.squash($0) } == true && squashed.count >= 4
                if isVendorID || isVendorFolder || Self.vendorFolders.contains(squashed) {
                    guard isVendorID || isVendorFolder else { continue } // someone else's maker
                    if Self.vendorFolders.contains(squashed), !isVendorID {
                        // A suite maker's folder (Microsoft, Adobe, Google…) is shared by its other
                        // products, installed here or not: never one app's to take.
                        leftAlone.append(LeftAlone(path: path, kind: kind,
                                                   why: "It's \(owner)'s shared folder, used by its other apps too.", shared: true))
                    } else if !sameVendor.isEmpty {
                        leftAlone.append(LeftAlone(path: path, kind: kind,
                                                   why: "Shared with \(sameVendor.prefix(3).map(Self.name).joined(separator: ", ")) (same maker).",
                                                   shared: true))
                    } else if [.applicationSupport, .caches, .logs].contains(place) {
                        consider(path, kind, .possible, "it's its maker's folder (\(owner))")
                    }
                    continue
                }

                // Name only: possible, and only somewhere apps name folders after themselves.
                guard [.applicationSupport, .caches, .logs, .webKit, .httpStorages].contains(place),
                      !AppLeftovers.looksLikeBundleID(owner), squashedNames.contains(squashed) else { continue }
                if otherNames.contains(squashed) {
                    continue // another installed app has that name too: not ours to guess at
                }
                consider(path, kind, .possible, "it has the app's name")
            }
        }

        if measure {
            var offered: [Leftover] = []
            for var item in items {
                let look = ItemSize.look(URL(fileURLWithPath: item.path), policy: policy)
                if look.hold == .holdsPrivate {
                    leftAlone.append(LeftAlone(path: item.path, kind: item.kind,
                                               why: "There's something private inside, like a Photos library or a keychain. Bin Man leaves it alone.", shared: false))
                    continue
                }
                item.bytes = look.bytes
                item.hold = item.hold ?? look.hold
                offered.append(item)
            }
            items = offered
        }
        let order = Dictionary(uniqueKeysWithValues: LeftoverKind.allCases.enumerated().map { ($1, $0) })
        items.sort { (order[$0.kind] ?? 0, -$0.bytes, $0.path) < (order[$1.kind] ?? 0, -$1.bytes, $1.path) }
        return UninstallPlan(app: app, appBytes: measure ? ItemSize.look(app.url, policy: policy, isApp: true).bytes : 0,
                             lastOpened: AppBundleReader.lastOpened(app.path), items: items, leftAlone: leftAlone)
    }

    // MARK: Helpers

    static func name(_ app: InstalledApp) -> String { app.names.first ?? (app.path as NSString).lastPathComponent }

    /// The app's id and the ids of bundles inside it that are clearly its own: under its id, or
    /// from the same maker and not another installed app's. (Electron's generic
    /// `com.github.Electron.helper` is neither, so it's never this app's.)
    static func ownIDs(_ app: AppBundleInfo, others: [InstalledApp]) -> [String] {
        let id = app.bundleID.lowercased()
        let vendor = AppLeftovers.vendor(of: id)
        let otherIDs = Set(others.compactMap { $0.bundleID?.lowercased() })
        var out = [id]
        for inner in app.innerBundleIDs.map({ $0.lowercased() }) where !out.contains(inner) && !otherIDs.contains(inner) {
            if inner.hasPrefix(id + ".") || (vendor != nil && AppLeftovers.vendor(of: inner) == vendor && !inner.hasPrefix("com.apple.")) {
                out.append(inner)
            }
        }
        return out
    }

    /// `Figma-2026-01-02-101010.ips`, `Figma_2026-01-02-101010_Mac.crash`, `.diag`, `.hang`, `.spin`.
    static func isCrashReport(_ file: String, of executable: String) -> Bool {
        let lower = file.lowercased(), exe = executable.lowercased()
        guard ["ips", "crash", "diag", "hang", "spin"].contains((lower as NSString).pathExtension) else { return false }
        for separator in ["-", "_"] where lower.hasPrefix(exe + separator) {
            let rest = lower.dropFirst(exe.count + 1)
            if rest.prefix(4).allSatisfy(\.isNumber), rest.count > 4 { return true }
        }
        return false
    }

    /// A program name that only this app uses and that means something on its own.
    static func distinctive(_ executable: String, others: [InstalledApp]) -> Bool {
        let squashed = AppLeftovers.squash(executable)
        guard squashed.count >= 4, !genericNames.contains(squashed) else { return false }
        return !others.contains { $0.executable.map(AppLeftovers.squash) == squashed }
    }

    /// The program a launch agent runs (`Program`, or the first of `ProgramArguments`).
    static func launchAgentProgram(_ path: String) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size < 1_000_000,
              let data = FileManager.default.contents(atPath: path),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return nil }
        if let program = plist["Program"] as? String { return program }
        return (plist["ProgramArguments"] as? [String])?.first
    }
}

/// The one exception for leftovers, beside the app's own: a sandboxed app's whole container
/// (`~/Library/Containers/<its id>`) and its own Group Containers, which `PathPolicy.mayBin`
/// otherwise refuses. Only for a kerb item of an uninstall group, only when the container's name
/// is one of that app's recorded owners (its id, its parts' ids, its groups). Everything else an
/// uninstall puts out must pass `mayBin` like anything else, and nothing that holds something
/// private ever passes.
public enum LeftoverPolicy {
    public static func mayBin(_ url: URL, owners: [String], policy: PathPolicy) -> PathPolicy.Verdict {
        let listing = policy.mayList(url)
        guard case .allowed(let resolved) = listing else { return listing }
        guard let relative = policy.relativeToHome(resolved.path) else { return .denied("It's outside your home folder.") }
        if let why = PathPolicy.holdsSensitive(relative) { return .denied("It holds \(why). Bin Man keeps out.") }
        let normal = policy.mayBin(url)
        if normal.isAllowed { return normal }
        // The exception below never takes what's kept, or a container with something kept inside.
        if policy.keep.entry(coveringResolved: resolved.path) != nil { return normal }
        if let entry = policy.keep.entry(insideResolved: resolved.path) { return .denied(PathPolicy.holdsKept(entry)) }
        let parts = relative.split(separator: "/").map { $0.lowercased() }
        guard parts.count == 3, parts[0] == "library" else { return normal }
        let name = parts[2]
        let lowerOwners = owners.map { $0.lowercased() }
        switch parts[1] {
        case "containers" where lowerOwners.contains(where: { name == $0 || name.hasPrefix($0 + ".") }):
            return listing
        case "group containers" where lowerOwners.contains(name):
            return listing
        default:
            return normal
        }
    }
}
