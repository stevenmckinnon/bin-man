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
    /// so collection can check a container against them again. A record is not authority: the
    /// lorry works these out again from the app itself (`UninstallPlanner.containerOwners`) and
    /// only what both say counts.
    public var owners: [String] {
        var out = UninstallPlanner.containerOwners(of: app)
        // Containers matched by team prefix carry their own names.
        out.formUnion(items.filter { $0.kind == .containers || $0.kind == .groupContainers }.map { $0.name.lowercased() })
        return out.sorted()
    }
}

/// Works out what in ~/Library belongs to one installed app. Conservative on purpose: deleting
/// another app's settings because a name looked alike is the worst thing an uninstaller can do.
///
/// - A bundle id is the app's own claim, not proof. Things named after the app's id, or after the
///   ids of the helpers, login items and extensions inside it, are confident: ticked. Something
///   that only *starts* with an id counts only when the id is specific (three parts or more:
///   `com.figma.Desktop.helper` for `com.figma.Desktop`); a two-part id matches only exactly, a
///   one-word id (`Signal`) only as a name, and Apple's namespace never, however it's spelled.
/// - Group Containers match when the app is entitled to that group, or the name is its team
///   prefix plus one of its ids. A team names the maker, not the app, and a Developer ID vouches
///   for the team alone: confident only when the signature checks out and what follows the team
///   is one of the app's own ids or under a specific one (`TEAMID.com.vendor.app.widgets`,
///   `teamGroupID`), or, for an App Store app (the only signing that binds an app's names to its
///   team), a `group.` named for the app or its maker. Anything else it's entitled to is possible.
/// - Launch agents match by file name, or when the program they run is inside the app. One named
///   for the app that runs something outside it is only possible; one running something inside
///   another app is that app's.
/// - Crash reports match by the program's name when that name is distinctive.
/// - A folder named exactly like the app (Info.plist names or the file name) is only possible:
///   shown unticked as "might be this app's", and never for short or generic names.
/// - Anything else installed claims ids too: other apps and what's inside them, background items
///   and helper tools in /Library, plug-ins, and copies LaunchServices knows about elsewhere. When
///   a match fits one of those better (a longer id: `com.foo.App.Pro` isn't `com.foo.App`'s), it's
///   theirs. When one of them claims the same thing (the same id, the same group, the maker's
///   short id or shared folder), it's left alone and the card says with whom.
/// - Nothing `PathPolicy` keeps out of, nothing that *holds* something it keeps out of (a
///   browser's `Application Support/Google` holds Chrome's profile), and nothing kept.
public struct UninstallPlanner: Sendable {
    public let policy: PathPolicy
    /// Folders holding installed apps (the Applications roots and their vendor folders).
    public let appFolders: [URL]
    public let signing: SigningReader
    /// Where else installed software shows itself: background items and helper tools outside home,
    /// plug-ins, and what LaunchServices knows. Anything there claiming one of the app's ids makes
    /// it shared. Nil: only the Applications folders are asked (tests, isolated runs).
    public let world: InstalledWorld?

    public init(policy: PathPolicy, appFolders: [URL], signing: SigningReader = SystemSigningReader(), world: InstalledWorld? = nil) {
        self.policy = policy
        self.appFolders = appFolders
        self.signing = signing
        self.world = world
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

    /// How a ~/Library name stands with this app's ids.
    enum Claim: Equatable {
        /// One of its ids, and nothing else installed fits it as well.
        case mine(String)
        /// Its id, but something else installed claims the same: left alone, naming them.
        case shared([String])
    }

    public func plan(for app: AppBundleInfo, measure: Bool = true, now: Date = Date()) -> UninstallPlan {
        let installed = AppLeftovers.installed(appFolders: appFolders, commandFolders: [])
        // Everyone else: other bundles, by canonical path. Another copy of the same app counts.
        // (A vendor folder is seen from its root and on its own, so the same app can be indexed twice.)
        var seenPaths = Set<String>()
        let others = installed.apps.filter { !PathPolicy.samePath($0.path, app.path) && seenPaths.insert($0.path.lowercased()).inserted }
        let mainID = AppLeftovers.idParts(app.bundleID).joined(separator: ".")
        let ownIDs = Self.ownIDs(app)
        var claims = Self.claims(app: app, others: others, world: world, home: policy.home.path)
        var sameAppElsewhere = others.filter { $0.bundleID.map(AppLeftovers.idParts)?.joined(separator: ".") == mainID }.map(\.path)
        // What LaunchServices knows by the app's own ids, anywhere else: a copy on another disk, or
        // another program altogether that says it's the same id.
        if let facts = world?.facts {
            let inside = app.path.lowercased() + "/"
            for id in ownIDs.prefix(40) {
                for path in facts.appPaths(withID: id) {
                    let lower = path.lowercased()
                    guard !PathPolicy.samePath(path, app.path), !lower.hasPrefix(inside), !PutBack.isInTrash(path), somethingExists(atPath: path),
                          !others.contains(where: { PathPolicy.samePath($0.path, path) || lower.hasPrefix($0.path.lowercased() + "/") }) else { continue }
                    let who = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                    if id == mainID {
                        if !sameAppElsewhere.contains(where: { PathPolicy.samePath($0, path) }) { sameAppElsewhere.append(path) }
                    } else if claims[id]?.contains(who) != true {
                        claims[id, default: []].append(who)
                    }
                }
            }
        }
        // A two-part id is shared with anything else from that maker (`com.vendor` and `com.vendor.Other`).
        var claimedMakers: [String: [String]] = [:]
        for (id, who) in claims where AppLeftovers.idParts(id).count >= 3 {
            guard let maker = MovedOutRules.maker(of: id) else { continue }
            for name in who where claimedMakers[maker]?.contains(name) != true { claimedMakers[maker, default: []].append(name) }
        }
        // Only a verified signature's team counts (anyone can write any team into one nothing vouches for).
        let teamPrefix = app.signing.verified ? app.teamID.map { $0.lowercased() + "." } : nil
        let library = policy.home.appendingPathComponent("Library", isDirectory: true).path
        let squashedNames = Set(app.names.map(AppLeftovers.squash).filter { $0.count >= 4 && !Self.genericNames.contains($0) })
        let otherNames = Set(others.flatMap { $0.names.map(AppLeftovers.squash) })
        let maker = AppLeftovers.vendor(of: mainID)
        // A maker many people share (code hosts, suites, libraries) says nothing about whose a
        // thing is: its short id and folder are only ever left alone, and nothing joins this app
        // for being from it.
        let makerShared = maker.map { MovedOutRules.sharedMakers.contains($0) || AppLeftovers.isAppleID($0) } == true
        let vendor = makerShared ? nil : maker
        let vendorWord = maker.flatMap { $0.split(separator: ".").last.map(String.init) }
        let sameVendor = others.filter { other in
            guard let id = other.bundleID?.lowercased(), let maker else { return false }
            return AppLeftovers.vendor(of: id) == maker && !AppLeftovers.isAppleID(id)
        }
        // Groups another installed app, or anything inside one, says it uses: read the first time a
        // group container could be this app's.
        var groupUsersFound: [String: [String]]?
        func groupUsers() -> [String: [String]] {
            if let groupUsersFound { return groupUsersFound }
            let found = Self.groupUsers(of: others, signing: signing, world: world, besides: app.path, home: policy.home.path)
            groupUsersFound = found
            return found
        }

        var items: [Leftover] = []
        var leftAlone: [LeftAlone] = []
        let privateApp = PathPolicy.sensitiveApp(app.bundleID)

        func seen(_ path: String) -> Bool {
            items.contains(where: { $0.path == path }) || leftAlone.contains(where: { $0.path == path })
        }

        func leaveShared(_ path: String, _ kind: LeftoverKind, with who: [String]) {
            guard !seen(path) else { return }
            leftAlone.append(LeftAlone(path: path, kind: kind, why: "Shared with \(who.prefix(3).joined(separator: ", ")).", shared: true))
        }

        func consider(_ path: String, _ kind: LeftoverKind, _ confidence: Leftover.Confidence, _ evidence: String, owner: String? = nil) {
            if seen(path) { return }
            // The app's own privacy, or that of whoever the name belongs to.
            if let privateOwner = privateApp ?? owner.flatMap({ PathPolicy.sensitiveApp(AppLeftovers.plainID($0)) }),
               [.applicationSupport, .containers, .groupContainers, .webData].contains(kind) {
                leftAlone.append(LeftAlone(path: path, kind: kind,
                                           why: "It's \(privateOwner)'s own data (vaults, profiles, sign-ins). Bin Man leaves it alone.",
                                           shared: false))
                return
            }
            let relative = policy.relativeToHome(path) ?? path
            if let why = policy.sensitiveReason(relative) {
                leftAlone.append(LeftAlone(path: path, kind: kind, why: "That's \(why). Bin Man leaves it alone.", shared: false))
                return
            }
            if let why = policy.holdsPrivate(relative) {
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
                let copies = sameAppElsewhere.prefix(3).map { Self.shortened($0, home: policy.home.path) }
                leftAlone.append(LeftAlone(path: path, kind: kind,
                                           why: "Shared with another copy of this app, at \(copies.joined(separator: " and ")).",
                                           shared: true))
                return
            }
            items.append(Leftover(path: path, kind: kind, confidence: confidence, evidence: evidence, bytes: 0,
                                  hold: policy.hold(URL(fileURLWithPath: path))))
        }

        /// The longest id something else installed claims that this name is, or starts with (only a
        /// specific id counts for "starts with"). A lookup per dot, so a big Library stays quick.
        func claimant(_ lower: String) -> (id: String, who: [String])? {
            var candidate = lower
            while true {
                if let who = claims[candidate], candidate == lower || AppLeftovers.isSpecificID(candidate) { return (candidate, who) }
                guard let dot = candidate.lastIndex(of: ".") else { return nil }
                candidate = String(candidate[..<dot])
            }
        }

        /// Which of this app's ids an owner name belongs to, unless something else fits it better
        /// (theirs: nil) or claims it too (shared).
        func ownMatch(_ owner: String) -> Claim? {
            var lower = AppLeftovers.idParts(owner).joined(separator: ".")
            if let teamPrefix, lower.hasPrefix(teamPrefix) { lower = String(lower.dropFirst(teamPrefix.count)) }
            guard let mine = ownIDs.filter({ lower == $0 || (AppLeftovers.isSpecificID($0) && lower.hasPrefix($0 + ".")) })
                .max(by: { $0.count < $1.count }) else { return nil }
            if let theirs = claimant(lower) {
                if theirs.id.count > mine.count { return nil }
                if theirs.id == mine { return .shared(theirs.who) }
            }
            if !AppLeftovers.isSpecificID(mine), let who = claimedMakers[mine] { return .shared(who) }
            return .mine(mine)
        }

        /// A `group.` named for this app or its maker (`group.<its id>…`, `group.<its maker>.…`).
        /// Only the App Store ties such a name to the app; anyone else can pick it.
        func namedForApp(_ group: String) -> Bool {
            guard group.hasPrefix("group.") else { return false }
            let rest = String(group.dropFirst("group.".count))
            if case .mine = ownMatch(rest) { return true }
            if let vendor, MovedOutRules.maker(of: rest) == vendor { return true }
            return false
        }

        for place in AppLeftovers.Place.allCases {
            let folder = (library as NSString).appendingPathComponent(place.rawValue)
            // Never through a link: the names would be somewhere else's.
            guard AppLeftovers.isOwnFolder(folder, policy: policy), let names = try? QuietFolder.names(folder) else { continue }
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
                // Apple's things are nobody else's, and Apple's apps are never uninstalled.
                if AppLeftovers.isApple(owner) { continue }

                if place == .groupContainers {
                    let lower = AppLeftovers.idParts(owner).joined(separator: ".")
                    let entitled = app.signing.appGroups.contains { AppLeftovers.idParts($0).joined(separator: ".") == lower }
                    var teamMatch = false
                    if Self.teamGroupID(lower, of: app, ownIDs: ownIDs) != nil {
                        switch ownMatch(owner) {
                        case .mine: teamMatch = true
                        case .shared(let who): leaveShared(path, kind, with: who); continue
                        case nil: break
                        }
                    }
                    guard entitled || teamMatch else { continue }
                    if let users = groupUsers()[lower], !users.isEmpty {
                        leaveShared(path, kind, with: users)
                        continue
                    }
                    if teamMatch {
                        consider(path, kind, .confident, "its team and bundle id", owner: owner)
                    } else if app.signing.appStore, namedForApp(lower) {
                        consider(path, kind, .confident, "the App Store vouches for its group \(owner)", owner: owner)
                    } else {
                        // The app's word alone, its maker's, or a group named for someone else:
                        // shown, never ticked.
                        let why = !app.signing.verified ? "but its signature doesn't vouch for that"
                            : teamPrefix.map({ lower.hasPrefix($0) }) == true ? "which is its maker's, not named after the app"
                            : namedForApp(lower) ? "but outside the App Store nothing ties that name to it"
                            : "which isn't named after it"
                        consider(path, kind, .possible, "the app says it uses the group \(owner), \(why)", owner: owner)
                    }
                    continue
                }

                switch ownMatch(owner) {
                case .shared(let who):
                    leaveShared(path, kind, with: who)
                    continue
                case .mine(let id):
                    let evidence = id == mainID ? "named after its bundle id (\(app.bundleID))" : "named after \(id), a part of the app"
                    if place == .launchAgents, let program = Self.launchAgentProgram(path),
                       !program.lowercased().hasPrefix(app.path.lowercased() + "/") {
                        // Named for the app, but it starts something that isn't in it.
                        if let other = Self.enclosingApp(program) {
                            leaveShared(path, kind, with: [other])
                            continue
                        }
                        if somethingExists(atPath: program) {
                            consider(path, kind, .possible, "\(evidence), but it starts \(program), which isn't inside the app", owner: owner)
                            continue
                        }
                    }
                    consider(path, kind, .confident, evidence, owner: owner)
                    continue
                case nil:
                    break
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
                let isVendorID = maker.map { owner.lowercased() == $0 } == true
                let isVendorFolder = vendorWord.map { squashed == AppLeftovers.squash($0) } == true && squashed.count >= 4
                if isVendorID || isVendorFolder || Self.vendorFolders.contains(squashed) {
                    guard isVendorID || isVendorFolder else { continue } // someone else's maker
                    if (Self.vendorFolders.contains(squashed) && !isVendorID) || makerShared {
                        // A suite maker's folder (Microsoft, Adobe, Google…) is shared by its other
                        // products, installed here or not: never one app's to take. Nor is the
                        // short id of a maker many people share.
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

    /// The app's id and the ids of bundles inside it that are clearly its own: under its id (an
    /// inner id is specific itself, so `mega.mac.MEGAShellExtFinder` is `mega.mac`'s however short
    /// that is), or from the same maker (when the maker isn't one many share). Lowercased. Another
    /// installed thing claiming one still makes it shared.
    /// A one-word id is a name, not an id; Apple's are nobody's here; and a two-part id that's a
    /// shared maker (`com.google`, `com.github`) is everybody's. (Electron's generic
    /// `com.github.Electron.helper` is neither, so it's never this app's.)
    static func ownIDs(_ app: AppBundleInfo) -> [String] {
        let parts = AppLeftovers.idParts(app.bundleID)
        let id = parts.joined(separator: ".")
        guard parts.count >= 2, !AppLeftovers.isAppleID(id), !MovedOutRules.sharedMakers.contains(id) else { return [] }
        let vendor = AppLeftovers.vendor(of: id).flatMap { MovedOutRules.sharedMakers.contains($0) ? nil : $0 }
        var out = [id]
        for inner in app.innerBundleIDs.map({ AppLeftovers.idParts($0).joined(separator: ".") })
        where !out.contains(inner) && AppLeftovers.isSpecificID(inner) {
            let underIt = inner.hasPrefix(id + ".")
            let sameMaker = vendor != nil && AppLeftovers.vendor(of: inner) == vendor
            if underIt || sameMaker { out.append(inner) }
        }
        return out
    }

    /// The names whose containers are this app's, from the app alone: its own ids, and, only when
    /// the signature checks out, its ids under its team and the groups it's entitled to that the
    /// signature binds to it (under its team; a `group.` only from the App Store). Groups under
    /// the team but past its own ids go through `teamGroupID` (`isContainerOwner`). The lorry works
    /// these out again from the app on disk, so a record can't widen them.
    public static func containerOwners(of app: AppBundleInfo) -> Set<String> {
        let ids = ownIDs(app)
        var out = Set(ids)
        guard app.signing.verified, let team = app.teamID, AppLeftovers.isTeamID(team) else { return out }
        let teamPrefix = team.lowercased() + "."
        out.formUnion(ids.map { teamPrefix + $0 })
        out.formUnion(app.signing.appGroups.map { AppLeftovers.idParts($0).joined(separator: ".") }.filter {
            !$0.isEmpty && !AppLeftovers.isApple($0) && ($0.hasPrefix(teamPrefix) || (app.signing.appStore && $0.hasPrefix("group.")))
        })
        return out
    }

    /// A group container named for the app under its team: the signature checks out for the team,
    /// and what follows it is one of the app's own ids or under a specific one
    /// (`W5W395V82Y.com.nordvpn.NordVPN.NetworkFilterGroup`). The own id it's under, or nil. A
    /// team alone names the maker (`S272Y5R93J.group.com.citrix.shared` is Citrix's, not one
    /// app's). The planner and the lorry both ask this, so they can't drift apart.
    static func teamGroupID(_ group: String, of app: AppBundleInfo, ownIDs: [String]) -> String? {
        guard app.signing.verified, let team = app.teamID, AppLeftovers.isTeamID(team) else { return nil }
        let lower = AppLeftovers.idParts(group).joined(separator: ".")
        let prefix = team.lowercased() + "."
        guard lower.hasPrefix(prefix) else { return nil }
        let rest = String(lower.dropFirst(prefix.count))
        return ownIDs.filter { rest == $0 || (AppLeftovers.isSpecificID($0) && rest.hasPrefix($0 + ".")) }.max { $0.count < $1.count }
    }

    /// Whether a container or group container of this name may be the app's, worked out from the
    /// app alone: `containerOwners`, or a group under its team and its own id (`teamGroupID`).
    public static func isContainerOwner(_ name: String, of app: AppBundleInfo) -> Bool {
        let lower = AppLeftovers.idParts(name).joined(separator: ".")
        if containerOwners(of: app).contains(lower) { return true }
        return !AppLeftovers.isApple(lower) && teamGroupID(lower, of: app, ownIDs: ownIDs(app)) != nil
    }

    /// `~/Downloads/Figma.app` for a path in home, otherwise as it is.
    static func shortened(_ path: String, home: String) -> String {
        if PathPolicy.samePath(path, home) { return "~" }
        guard PathText.isInside(path, home) else { return path }
        return "~/" + path.dropFirst(home.count).drop { $0 == "/" }
    }

    /// Who else says an id is theirs, by lowercased id: every other installed app (its own id and
    /// those of the bundles inside it), and, given a world, background items outside home whose
    /// program isn't inside this app, privileged helper tools, and plug-ins. (The user's own
    /// LaunchAgents are leftovers themselves, judged one by one.)
    static func claims(app: AppBundleInfo, others: [InstalledApp], world: InstalledWorld?, home: String) -> [String: [String]] {
        var claims: [String: [String]] = [:]
        func claim(_ id: String, _ who: String) {
            let key = AppLeftovers.idParts(id).joined(separator: ".")
            guard !key.isEmpty, claims[key]?.contains(who) != true else { return }
            claims[key, default: []].append(who)
        }
        for other in others {
            let who = name(other)
            if let id = other.bundleID { claim(id, who) }
            for inner in AppBundleReader.innerBundles(other.path) { claim(inner.id, who) }
        }
        guard let world else { return claims }
        let inside = app.path.lowercased() + "/"
        let found = elsewhere(world, home: home)
        for (folder, path) in found.background {
            if launchAgentProgram(path)?.lowercased().hasPrefix(inside) == true { continue }
            let who = "a background item in \(folder.path)"
            claim(String((path as NSString).lastPathComponent.dropLast(6)), who)
            if let label = launchAgentLabel(path) { claim(label, who) }
        }
        for (folder, path) in found.helpers { claim((path as NSString).lastPathComponent, "a helper tool in \(folder.path)") }
        for folder in world.pluginFolders {
            var names = Set<String>()
            for id in BundleIndex.pluginIDs(in: folder.path, names: &names) { claim(id, "a plug-in in \(folder.path)") }
        }
        return claims
    }

    /// The background items (LaunchAgents and LaunchDaemons plists) and privileged helper tools
    /// outside home, with the folder each is in: what's asked of the rest of the Mac. (The user's
    /// own LaunchAgents are leftovers themselves, judged one by one.)
    static func elsewhere(_ world: InstalledWorld, home: String) -> (background: [(folder: URL, path: String)], helpers: [(folder: URL, path: String)]) {
        let fm = FileManager.default
        var background: [(folder: URL, path: String)] = [], helpers: [(folder: URL, path: String)] = []
        for folder in world.launchFolders where !PathText.isInside(folder.path, home) && !PathPolicy.samePath(folder.path, home) {
            for file in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where file.lowercased().hasSuffix(".plist") {
                background.append((folder, folder.appendingPathComponent(file).path))
            }
        }
        for folder in world.helperFolders where !PathText.isInside(folder.path, home) && !PathPolicy.samePath(folder.path, home) {
            for file in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !file.hasPrefix(".") {
                helpers.append((folder, folder.appendingPathComponent(file).path))
            }
        }
        return (background, helpers)
    }

    /// The groups each other installed app says it uses, its extensions, login items and helpers
    /// included, by lowercased name. Claims, not proof: a claim is enough to leave a group alone.
    /// Given a world, also what the background items outside home start (the app they're in, and
    /// its parts, when they're in one: a maker's other programs in /Library/Application Support)
    /// and the privileged helper tools, unless they're inside `besides`.
    static func groupUsers(of apps: [InstalledApp], signing: SigningReader, world: InstalledWorld? = nil,
                           besides appPath: String? = nil, home: String) -> [String: [String]] {
        var users: [String: [String]] = [:]
        func use(_ groups: [String], _ who: String) {
            for group in groups {
                let key = AppLeftovers.idParts(group).joined(separator: ".")
                if !key.isEmpty, users[key]?.contains(who) != true { users[key, default: []].append(who) }
            }
        }
        for (app, groups) in groupClaims(of: apps, signing: signing) { use(Array(groups), name(app)) }
        guard let world else { return users }
        let inside = appPath.map { $0.lowercased() + "/" }
        let found = elsewhere(world, home: home)
        // Each bundle once: several agents can start the same app.
        var asked = Set<String>()
        func ask(_ path: String, _ who: String) {
            guard asked.insert(path.lowercased()).inserted, inside.map({ !(path.lowercased() + "/").hasPrefix($0) }) ?? true else { return }
            use(signing.appGroups(ofBundleAt: path), who)
            if path.lowercased().hasSuffix(".app") {
                for inner in AppBundleReader.innerBundles(path) { use(signing.appGroups(ofBundleAt: inner.path), who) }
            }
        }
        for (folder, plist) in found.background {
            guard let program = launchAgentProgram(plist), program.hasPrefix("/") else { continue }
            // The app it's in, if any, else the program itself.
            let parts = PathText.parts(program)
            if let index = parts.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) {
                ask("/" + parts[...index].joined(separator: "/"), (parts[index] as NSString).deletingPathExtension)
            } else {
                ask(program, "a background item in \(folder.path)")
            }
        }
        for (folder, path) in found.helpers { ask(path, "a helper tool in \(folder.path)") }
        return users
    }

    /// Each app and the ids it and the bundles inside it go by (lowercased).
    static func idClaims(of apps: [InstalledApp]) -> [(app: InstalledApp, ids: Set<String>)] {
        apps.map { app in
            var ids = Set(AppBundleReader.innerBundles(app.path).map { AppLeftovers.idParts($0.id).joined(separator: ".") })
            if let id = app.bundleID { ids.insert(AppLeftovers.idParts(id).joined(separator: ".")) }
            return (app, ids)
        }
    }

    /// Each app and the groups it, or anything inside it, says it uses (lowercased).
    static func groupClaims(of apps: [InstalledApp], signing: SigningReader) -> [(app: InstalledApp, groups: Set<String>)] {
        apps.map { app in
            var groups = Set<String>()
            for path in [app.path] + AppBundleReader.innerBundles(app.path).map(\.path) {
                for group in signing.appGroups(ofBundleAt: path) {
                    let key = AppLeftovers.idParts(group).joined(separator: ".")
                    if !key.isEmpty { groups.insert(key) }
                }
            }
            return (app, groups)
        }
    }

    /// The app a program is inside (`/Applications/Other.app/Contents/MacOS/x` → `Other`), if any.
    static func enclosingApp(_ program: String) -> String? {
        PathText.parts(program).first { $0.lowercased().hasSuffix(".app") }.map { ($0 as NSString).deletingPathExtension }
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
        guard let plist = launchPlist(path) else { return nil }
        if let program = plist["Program"] as? String { return program }
        return (plist["ProgramArguments"] as? [String])?.first
    }

    static func launchAgentLabel(_ path: String) -> String? {
        (launchPlist(path)?["Label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func launchPlist(_ path: String) -> [String: Any]? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size < 1_000_000,
              let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}

/// The one exception for leftovers, beside the app's own: a sandboxed app's whole container
/// (`~/Library/Containers/<its id>`) and its own Group Containers, which `PathPolicy.mayBin`
/// otherwise refuses. Only for a kerb item of an uninstall group, only when the container's name
/// is one of that app's recorded owners (its id, its parts' ids, its groups). Everything else an
/// uninstall puts out must pass `mayBin` like anything else, and nothing that holds something
/// private ever passes.
public enum LeftoverPolicy {
    /// A whole container or group container: the only leftovers that need the app's owners.
    public static func isContainer(_ url: URL, policy: PathPolicy) -> Bool {
        let path = url.standardizedFileURL.path
        guard let relative = policy.relativeToHome(PathPolicy.realPath(path) ?? path) else { return false }
        let parts = PathText.parts(relative).map { $0.lowercased() }
        return parts.count == 3 && parts[0] == "library" && ["containers", "group containers"].contains(parts[1])
    }

    public static func mayBin(_ url: URL, owners: [String], policy: PathPolicy) -> PathPolicy.Verdict {
        let listing = policy.mayList(url)
        guard case .allowed(let resolved) = listing else { return listing }
        guard let relative = policy.relativeToHome(resolved.path) else { return .denied("It's outside your home folder.") }
        if let why = policy.holdsPrivate(relative) { return .denied("It holds \(why). Bin Man keeps out.") }
        let normal = policy.mayBin(url)
        if normal.isAllowed { return normal }
        // The exception below never takes what's kept, or a container with something kept inside.
        if policy.keep.entry(coveringResolved: resolved.path) != nil { return normal }
        if let entry = policy.keep.entry(insideResolved: resolved.path) { return .denied(PathPolicy.holdsKept(entry)) }
        let parts = PathText.parts(relative).map { $0.lowercased() }
        guard parts.count == 3, parts[0] == "library" else { return normal }
        let name = parts[2], spelled = PathText.parts(relative)[2]
        // Never Apple's, and never a password manager's or browser's, whoever's owners say so.
        if AppLeftovers.isApple(spelled) || PathPolicy.sensitiveApp(AppLeftovers.plainID(spelled)) != nil { return normal }
        let lowerOwners = owners.map { $0.lowercased() }
        switch parts[1] {
        // Something that only starts with an owner counts only when that owner is a specific id.
        case "containers" where lowerOwners.contains(where: { name == $0 || (AppLeftovers.isSpecificID($0) && name.hasPrefix($0 + ".")) }):
            return listing
        case "group containers" where lowerOwners.contains(name):
            return listing
        default:
            return normal
        }
    }
}
