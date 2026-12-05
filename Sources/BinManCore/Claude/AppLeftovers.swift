import Foundation

/// Finds what removed apps left behind in ~/Library. Deliberately timid: a false "this app is gone"
/// costs someone their settings, so anything that might still belong to something installed is
/// left out, and what's reported carries the evidence for Claude (and the user) to weigh.
///
/// The places, owner names, Apple and system exclusions and the index of installed apps here are
/// the one implementation shared with uninstalling (`UninstallPlanner`), which asks the opposite
/// question: what in ~/Library belongs to *this* installed app.
public struct AppLeftovers {
    let environment: ToolEnvironment

    /// What's installed, as lowercased bundle ids and squashed names.
    public struct Installed: Sendable {
        /// One per app bundle found, for the uninstall planner (which needs to know *which* app).
        var apps: [InstalledApp] = []
        var bundleIDs: Set<String> = []
        /// `"visual studio code"` → `"visualstudiocode"`, plus executable names.
        var names: Set<String> = []
        /// The vendor part of each bundle id (`com.microsoft`), for helper ids that don't match exactly.
        var vendors: Set<String> = []
        var commands: Set<String> = []
        /// First two parts of every id, two-part ids included (`com.microsoft`).
        var makers: Set<String> = []
        /// Why this can't be trusted to say something *isn't* installed (a folder that couldn't be
        /// read). The uninstall planner only asks what *is*, so it doesn't mind.
        public internal(set) var problem: String?
    }

    /// ~/Library folders where apps leave things, and how a child's name maps to an owner.
    public enum Place: String, CaseIterable, Sendable, Hashable {
        case applicationSupport = "Application Support"
        case caches = "Caches"
        case preferences = "Preferences"
        case preferencesByHost = "Preferences/ByHost"
        case savedState = "Saved Application State"
        case logs = "Logs"
        case httpStorages = "HTTPStorages"
        case webKit = "WebKit"
        case applicationScripts = "Application Scripts"
        case containers = "Containers"
        case groupContainers = "Group Containers"
        case launchAgents = "LaunchAgents"
        case crashReports = "Logs/DiagnosticReports"

        /// Where `find_app_leftovers` looks for removed apps' things.
        static let removedAppPlaces: [Place] = [.applicationSupport, .caches, .preferences, .savedState, .logs,
                                                .httpStorages, .webKit, .applicationScripts, .containers]
    }

    /// Owned by macOS, or by tools that are commonly installed without an app. Lowercased.
    static let systemNames: Set<String> = [
        "addressbook", "callhistorydb", "callhistorytransactions", "crashreporter",
        "diagnosticreports", "dock", "filegroups", "fileprovider", "icdd", "icloud", "knowledge", "mobilesync",
        "networkserviceproxy", "syncservices", "ubiquity", "keychains", "clouddocs", "familycircle",
        "geoservices", "homekit", "identityservices", "locationaccessstoremigrated", "quicklook", "siri",
        "spotlight", "accounts", "animoji", "assistant", "dmd", "photos", "systemmigration", "videoconference",
        "cloudkit", "metadata", "audio", "screensaver", "tipkit", "voicetrigger", "assistants", "coreparsec",
        "sharedimagecache", "storeassetd", "tmp", "default", "binman", "bin man", "google", "microsoft",
        "jetbrains", "pip", "homebrew", "yarn", "npm", "node-gyp", "cocoapods", "typescript", "pnpm", "bun",
        "gradle", "ms-playwright", "puppeteer", "electron", "pypoetry", "pip-tools", "go-build", "deno",
        "rustup", "cargo", "swiftpm", "org.swift.swiftpm", "clang", "llvm", "nvm", "fnm", "vscode-cpptools",
        "claude", "claude-cli-nodejs", "anthropic", "codex", "orca", "cursor-compile-cache", "sentry",
        "crashpad", "temporaryitems", "exposure notifications", "group containers", "containers",
    ]

    static let staleAfterDays = 14.0

    func find() -> MCPTools.Outcome {
        let env = environment, policy = env.policy
        let format = ToolFormat(home: env.home, now: env.now())
        let installed = Self.installed(in: env.world)
        // The "Moved out" bin's own answer, from the same index: what it lists is marked, so head
        // office can point at the bin instead of proposing it again.
        let movedOut = MovedOutFinder(policy: policy, world: env.world, now: env.now()).search(installed: installed)
        let inBin = Set(movedOut.apps.flatMap(\.items).map(\.path))
        let library = policy.home.appendingPathComponent("Library", isDirectory: true).path
        let recent = env.now().addingTimeInterval(-Self.staleAfterDays * 86_400)
        let deadline = Deadline(seconds: env.timeBudget)

        struct Candidate { let path: String; let owner: String; let place: Place; let evidence: [String]; let confidence: String; let modified: Date? }
        var candidates: [Candidate] = []
        var skippedRecent = 0

        for place in Place.removedAppPlaces {
            let folder = (library as NSString).appendingPathComponent(place.rawValue)
            guard Self.isOwnFolder(folder, policy: policy), let names = try? QuietFolder.names(folder) else { continue }
            for name in names {
                guard !name.hasPrefix(".") else { continue }
                let path = (folder as NSString).appendingPathComponent(name)
                guard let owner = Self.owner(of: name, in: place), !Self.isApple(owner) else { continue }
                if Self.systemNames.contains(owner.lowercased()) { continue }
                if Self.match(owner, installed: installed) != nil { continue }
                // A container's own data is off limits; only what's inside its caches can go, so
                // those are what's reported.
                var targets = [path]
                if place == .containers {
                    // Only a caches folder that really is inside the container: a link anywhere on
                    // the way (the container, Data, Library or Caches) could lead into a private
                    // place or out of home, and its names would go to head office.
                    let caches = (path as NSString).appendingPathComponent("Data/Library/Caches")
                    guard Self.isOwnFolder(caches, policy: policy) else { continue }
                    targets = ((try? QuietFolder.names(caches)) ?? [])
                        .filter { !$0.hasPrefix(".") }.map { (caches as NSString).appendingPathComponent($0) }
                        .filter { !KerbStore.isSymlink($0) }
                }
                for target in targets {
                    guard policy.mayListResolved(target) else { continue }
                    let modified = Entry.at(target)?.modified
                    if let modified, modified > recent { skippedRecent += 1; continue }

                    var evidence: [String] = []
                    let looksLikeID = Self.looksLikeBundleID(owner)
                    if looksLikeID {
                        evidence.append("no installed app has the bundle id \(owner)")
                        let vendor = Self.vendor(of: owner.lowercased())
                        if let vendor, !installed.vendors.contains(vendor) {
                            evidence.append("no installed app from \(vendor) either")
                        } else if let vendor {
                            evidence.append("another app from \(vendor) is installed, so this could be one of its helpers")
                        }
                    } else {
                        evidence.append("no installed app or command is called \(owner)")
                    }
                    if let modified { evidence.append("last modified \(format.ago(modified))") }
                    let vendorInstalled = Self.vendor(of: owner.lowercased()).map { installed.vendors.contains($0) } ?? false
                    let old = modified.map { $0 < env.now().addingTimeInterval(-180 * 86_400) } ?? false
                    let confidence: String
                    if looksLikeID, !vendorInstalled, old { confidence = "high" }
                    else if looksLikeID, !vendorInstalled { confidence = "medium" }
                    else { confidence = "low" }
                    candidates.append(Candidate(path: target, owner: owner, place: place, evidence: evidence,
                                                confidence: confidence, modified: modified))
                }
            }
        }

        var rows: [(fields: [String: JSONValue], bytes: Int64)] = []
        var timedOut = 0
        let decisions = env.decisions
        for c in candidates {
            let m = deadline.expired ? nil : BulkSizer.measure(atPath: c.path, policy: policy, threads: 4, cancel: deadline.flag)
            let bytes = m?.complete == true ? m?.bytes : nil
            if bytes == nil { timedOut += 1 }
            var f: [String: JSONValue] = [
                "path": .string(format.display(c.path)), "owner": .string(c.owner), "place": .string(c.place.rawValue),
                "evidence": .array(c.evidence.map { .string($0) }), "confidence": .string(c.confidence),
            ]
            f.merge(format.sizeFields(m)) { a, _ in a }
            f.merge(format.dateFields(c.modified)) { a, _ in a }
            if policy.keep.entry(coveringResolved: c.path) != nil { f["kept"] = true }
            f.merge(format.turnedDownFields(c.path, in: decisions)) { a, _ in a }
            if inBin.contains(c.path) { f["in_moved_out_bin"] = true }
            rows.append((f, bytes ?? -1))
        }
        // The bin's own list is always reported, whatever this hunt's looser matching made of it.
        let reported = Set(candidates.map(\.path))
        for app in movedOut.apps {
            for item in app.items where !reported.contains(item.path) && item.hold == nil && policy.mayBin(URL(fileURLWithPath: item.path)).isAllowed {
                let m = deadline.expired ? nil : BulkSizer.measure(atPath: item.path, policy: policy, threads: 4, cancel: deadline.flag)
                let bytes = m?.complete == true ? m?.bytes : nil
                if bytes == nil { timedOut += 1 }
                var f: [String: JSONValue] = [
                    "path": .string(format.display(item.path)), "owner": .string(item.id), "place": .string(item.place.rawValue),
                    "evidence": .array([.string("no installed app has the bundle id \(item.id)")]), "confidence": "high",
                    "in_moved_out_bin": true,
                ]
                f.merge(format.sizeFields(m)) { a, _ in a }
                f.merge(format.dateFields(item.lastChanged)) { a, _ in a }
                f.merge(format.turnedDownFields(item.path, in: decisions)) { a, _ in a }
                rows.append((f, bytes ?? -1))
            }
        }
        rows.sort { $0.bytes > $1.bytes }
        let limit = 40
        let shown = rows.prefix(limit)
        let total = rows.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        var out: [String: JSONValue] = [
            "installed_apps_checked": .int(Int64(installed.bundleIDs.count)),
            "found": .int(Int64(rows.count)), "shown": .int(Int64(shown.count)), "truncated": .bool(shown.count < rows.count),
            "total_size": .string(ToolFormat.size(total)), "total_bytes": .int(total),
            "skipped_recently_modified": .int(Int64(skippedRecent)),
            "items": .array(shown.map { .object($0.fields) }),
            "headline": .string("Checked for leftovers of removed apps · \(rows.count) found"),
        ]
        var bin: [String: JSONValue] = ["apps": .array(movedOut.apps.prefix(40).map { app in
            ["id": .string(app.id), "name": .string(app.name), "things": .int(Int64(app.items.count))]
        })]
        if let problem = movedOut.problem { bin["lists_nothing_because"] = .string(problem.reason) }
        out["moved_out_bin"] = .object(bin)
        if timedOut > 0 { out["note"] = .string("Ran out of time measuring \(timedOut) of them.") }
        return MCPTools.success(out)
    }

    // MARK: Matching

    /// The owner a ~/Library child names: its bundle id or app name, without `.plist`, `.savedState`
    /// and the like. Nil for things that don't name an owner.
    static func owner(of name: String, in place: Place) -> String? {
        var owner = name
        for suffix in [".plist", ".savedState", ".binarycookies", ".lockfile"] where owner.hasSuffix(suffix) {
            owner = String(owner.dropLast(suffix.count))
        }
        if place == .preferences || place == .preferencesByHost || place == .launchAgents,
           !name.hasSuffix(".plist") { return nil } // ByHost and other folders
        owner = owner.trimmingCharacters(in: .whitespaces)
        return owner.isEmpty ? nil : owner
    }

    static func isApple(_ owner: String) -> Bool {
        let lower = owner.lowercased()
        if lower.hasPrefix("com.apple") || lower.hasPrefix("apple") || lower.hasPrefix("group.com.apple")
            || lower.hasPrefix("systemgroup.") || lower.hasPrefix(".globalpreferences") || lower == "loginwindow" { return true }
        // However it's spelled (`com..apple`, `COM.Apple.`), and behind a team and a `group` or
        // `groups` part (`ABCDE12345.com.apple.foo`, `243LU875E5.groups.com.apple.podcasts`), the
        // team in either case (owners are recorded lowercased). Erring this way only leaves more alone.
        if isAppleID(owner) || isAppleID(plainID(owner.uppercased())) { return true }
        let plain = withoutTeam(owner)
        return plain != owner && isApple(plain)
    }

    /// `ABCDE12345.com.foo.App` → `com.foo.App`: a group container's name without its team.
    static func withoutTeam(_ owner: String) -> String {
        let parts = owner.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, isTeamID(String(parts[0])) else { return owner }
        return parts.dropFirst().joined(separator: ".")
    }

    /// The id a ~/Library name stands for, for asking whose it is: no team, no `group.` or
    /// `groups.`, lowercased.
    static func plainID(_ owner: String) -> String {
        var parts = idParts(withoutTeam(owner))
        if parts.count >= 3, parts[0] == "group" || parts[0] == "groups" { parts.removeFirst() }
        return parts.joined(separator: ".")
    }

    /// The parts of a bundle id, lowercased, with empty ones dropped: `COM..Apple.` is `com.apple`.
    static func idParts(_ id: String) -> [String] {
        id.lowercased().split(separator: ".").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Apple's namespace, however the id is spelled or cased: `com.apple`, `com.apple.Safari`,
    /// `COM.Apple.`, `com..apple`. Nothing in it is ever a third-party app's.
    static func isAppleID(_ id: String) -> Bool {
        let parts = idParts(id)
        return parts.count >= 2 && parts[0] == "com" && parts[1] == "apple"
    }

    /// An id is only the app's own claim. It's specific enough that whatever merely *starts* with it
    /// (`com.figma.Desktop.helper` for `com.figma.Desktop`) is the same app's when it has three parts
    /// or more and isn't Apple's. A two-part id (`com.vendor`) only ever matches exactly; one word
    /// (`Signal`) is a name, not an id, and matches nothing as an id.
    static func isSpecificID(_ id: String) -> Bool { idParts(id).count >= 3 && !isAppleID(id) }

    /// `ABCDE12345`: ten capitals and digits, the shape of a developer team id.
    static func isTeamID(_ part: String) -> Bool {
        part.unicodeScalars.count == 10 && part.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
    }

    /// A folder that is where it says it is (no link anywhere on the way: its real path is its own
    /// spelling) and somewhere Bin Man may look. Nothing is ever listed through a link.
    static func isOwnFolder(_ path: String, policy: PathPolicy) -> Bool {
        guard let real = PathPolicy.realPath(path), PathPolicy.samePath(real, path) else { return false }
        return policy.mayListResolved(real)
    }

    static func looksLikeBundleID(_ owner: String) -> Bool {
        let parts = owner.split(separator: ".")
        guard parts.count >= 3, let first = parts.first?.lowercased() else { return false }
        return ["com", "org", "net", "io", "co", "app", "dev", "de", "uk", "fr", "jp", "me", "us", "ru", "cc", "tv", "ai", "sh"].contains(first)
            && !owner.contains(" ")
    }

    /// `com.microsoft.VSCode` → `com.microsoft`.
    static func vendor(of lowerID: String) -> String? {
        let parts = lowerID.split(separator: ".")
        guard parts.count >= 3 else { return nil }
        return parts.prefix(2).joined(separator: ".")
    }

    static func squash(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// How an owner matches something installed, or nil when nothing does.
    static func match(_ owner: String, installed: Installed) -> String? {
        let lower = owner.lowercased()
        if installed.bundleIDs.contains(lower) { return "bundle id" }
        if looksLikeBundleID(owner) {
            // Helpers and extensions extend the app's id (com.foo.App.helper); some apps keep data
            // under a shorter id than their own (com.foo for com.foo.App).
            for id in installed.bundleIDs where lower.hasPrefix(id + ".") || id.hasPrefix(lower + ".") {
                return "bundle id prefix \(id)"
            }
            // The last part may be the app's name (com.vendor.AppName).
            if let last = owner.split(separator: ".").last, installed.names.contains(squash(String(last))) {
                return "name \(last)"
            }
            // Team-prefixed ids (ABCDE12345.com.foo.App).
            let parts = lower.split(separator: ".")
            if parts.count > 3, parts[0].count == 10, installed.bundleIDs.contains(parts.dropFirst().joined(separator: ".")) {
                return "team-prefixed bundle id"
            }
            return nil
        }
        let squashed = squash(owner)
        guard !squashed.isEmpty else { return "unnamed" }
        if installed.names.contains(squashed) { return "app name" }
        if installed.commands.contains(lower) || installed.commands.contains(squashed) { return "command" }
        // "Code" for "Visual Studio Code", "zoom.us" for "zoom.us.app": one inside the other, when long enough to mean it.
        if squashed.count >= 4, installed.names.contains(where: { $0.count >= 4 && ($0.contains(squashed) || squashed.contains($0)) }) {
            return "similar app name"
        }
        return nil
    }

    // MARK: What's installed

    static func installed(appFolders: [URL], commandFolders: [URL]) -> Installed {
        var result = Installed()
        var indexed = Set<String>()
        func addApp(_ url: URL) {
            // Utilities is seen from /Applications and as a folder of its own.
            guard indexed.insert(url.path.lowercased()).inserted else { return }
            let name = url.deletingPathExtension().lastPathComponent
            result.names.insert(squash(name))
            var app = InstalledApp(path: PathPolicy.realPath(url.path) ?? url.path, bundleID: nil, names: [name], executable: nil)
            defer { result.apps.append(app) }
            let plist = url.appendingPathComponent("Contents/Info.plist")
            // An iPhone app keeps its Info.plist elsewhere; one that can't be read could be anybody's.
            switch BundleIndex.identifier(of: url.path) {
            case .id(let id):
                result.bundleIDs.insert(id.lowercased())
                if let vendor = vendor(of: id.lowercased()) { result.vendors.insert(vendor) }
                app.bundleID = id
            case .unreadable: result.problem = result.problem ?? "\(name) couldn't be read"
            case .none: break
            }
            guard let data = try? Data(contentsOf: plist),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
            for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
                if let value = info[key] as? String, !value.isEmpty {
                    result.names.insert(squash(value))
                    if key == "CFBundleExecutable" { app.executable = value } else if !app.names.contains(value) { app.names.append(value) }
                }
            }
        }
        for folder in appFolders {
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
                if somethingExists(atPath: folder.path) { result.problem = result.problem ?? "\(folder.path) couldn't be read" }
                continue
            }
            let isCaskroom = folder.lastPathComponent == "Caskroom"
            for child in children where !child.hasPrefix(".") {
                let url = folder.appendingPathComponent(child)
                if isCaskroom {
                    result.names.insert(squash(child)); result.commands.insert(child.lowercased())
                    // Caskroom/<cask>/<version>/Some.app, usually a link to where the app was put.
                    for version in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] where !version.hasPrefix(".") {
                        let inside = url.appendingPathComponent(version)
                        for app in (try? FileManager.default.contentsOfDirectory(atPath: inside.path)) ?? [] where app.hasSuffix(".app") {
                            addApp(inside.appendingPathComponent(app))
                        }
                    }
                    continue
                }
                if child.hasSuffix(".app") {
                    addApp(url)
                } else if isFolderOrLinkToOne(url.path) {
                    // Vendor folders: /Applications/Adobe Photoshop 2025/Adobe Photoshop 2025.app
                    guard let inner = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
                        result.problem = result.problem ?? "\(url.path) couldn't be read"
                        continue
                    }
                    for app in inner where app.hasSuffix(".app") { addApp(url.appendingPathComponent(app)) }
                }
            }
        }
        for folder in commandFolders {
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for child in children where !child.hasPrefix(".") { result.commands.insert(child.lowercased()) }
        }
        return result
    }

    /// Also a link to a folder: apps kept on another disk are often linked into Applications.
    private static func isFolderOrLinkToOne(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    /// Everything above, plus everything that shows part of an app is still here: what's inside the
    /// apps, plug-ins, launch agents and helpers, what's running, and what Spotlight has indexed.
    static func installed(in world: InstalledWorld) -> Installed {
        var result = installed(appFolders: world.appFolders, commandFolders: world.commandFolders)
        let fm = FileManager.default
        for folder in world.requiredFolders where (try? fm.contentsOfDirectory(atPath: folder.path)) == nil {
            result.problem = result.problem ?? "\(folder.path) couldn't be read"
        }
        if !world.facts.answers { result.problem = result.problem ?? "macOS wouldn't say which apps it knows" }
        var ids = Set<String>()
        // Apple's own parts are nobody else's, and Apple's ids are never candidates.
        for app in result.apps where !app.path.hasPrefix("/System/") {
            var budget = 600
            ids.formUnion(BundleIndex.embedded(in: app.path, budget: &budget))
        }
        var pluginNames = Set<String>()
        for folder in world.pluginFolders { ids.formUnion(BundleIndex.pluginIDs(in: folder.path, names: &pluginNames)) }
        for folder in world.launchFolders { ids.formUnion(BundleIndex.launchIDs(in: folder.path)) }
        for folder in world.helperFolders { ids.formUnion((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []) }
        // A folder of plug-ins or agents that's there but shut hides who's installed.
        for folder in world.pluginFolders + world.launchFolders + world.helperFolders
        where somethingExists(atPath: folder.path) && isFolderOrLinkToOne(folder.path) && (try? fm.contentsOfDirectory(atPath: folder.path)) == nil {
            result.problem = result.problem ?? "\(folder.path) couldn't be read"
        }
        ids.formUnion(world.facts.runningIDs())
        ids.formUnion(world.facts.spotlightIDs())
        for id in ids {
            let lower = id.lowercased()
            result.bundleIDs.insert(lower)
            if let vendor = vendor(of: lower) { result.vendors.insert(vendor) }
        }
        result.names.formUnion(pluginNames.filter { $0.count >= 3 })
        result.makers = Set(result.bundleIDs.compactMap(MovedOutRules.maker(of:)))
        return result
    }

    /// Apps found outside /System: a Mac with hardly any isn't believed.
    static func ownApps(_ installed: Installed) -> Int {
        Set(installed.apps.filter { !$0.path.hasPrefix("/System/") }.map { $0.path.lowercased() }).count
    }
}

/// An installed app, as the index of installed apps knows it.
struct InstalledApp: Sendable, Equatable {
    var path: String
    var bundleID: String?
    /// File name first, then the Info.plist names.
    var names: [String]
    var executable: String?
    var displayName: String { names.last ?? names.first ?? (path as NSString).lastPathComponent }
}
