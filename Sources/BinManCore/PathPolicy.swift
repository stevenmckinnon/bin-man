import Foundation

/// The one place that decides what the Bin Man may look at and what he may bin.
///
/// Every check works on the path's real location: symlinks resolved and `..` collapsed by the
/// kernel (`realpath`), so a link or a `../..` can't smuggle something past the rules.
/// Paths that don't exist are refused: there's nothing to list or bin, and an unresolvable path
/// can't be proven safe.
///
/// The keep list is consulted here too, so nothing the user asked to keep can be proposed or binned.
/// It's a value type and cheap to copy: the scanner asks it about every item it finds.
public struct PathPolicy: Sendable {
    public enum Verdict: Sendable, Equatable {
        /// Allowed. Carries the resolved location, which is what callers should act on.
        case allowed(URL)
        case denied(String)

        public var isAllowed: Bool { if case .allowed = self { true } else { false } }
        public var reason: String? { if case .denied(let reason) = self { reason } else { nil } }
        public var resolvedURL: URL? { if case .allowed(let url) = self { url } else { nil } }
    }

    /// The user's home, resolved.
    public let home: URL
    private let homePath: String
    /// What the user never wants suggested.
    public var keep: KeepList
    /// Whether this user can actually move things (ownership, flags, macOS's container guard).
    public var moveFacts: any MoveFacts

    public init(home: URL = AppPaths.home, keep: KeepList = KeepList(), moveFacts: (any MoveFacts)? = nil) {
        let resolved = Self.realPath(home.path) ?? home.standardizedFileURL.path
        self.homePath = resolved
        self.home = URL(fileURLWithPath: resolved, isDirectory: true)
        self.keep = keep
        self.moveFacts = moveFacts ?? MoveFactsOverride.current ?? SystemMoveFacts()
    }

    /// Why this user can't move it, or nil when they can. Separate from `mayBin` (which is about
    /// what Bin Man is allowed to suggest): something can pass every rule and still belong to the
    /// system. Every place that offers, puts out or collects asks both.
    public func hold(_ url: URL) -> HoldReason? {
        moveFacts.hold(for: Self.realPath(url.path) ?? url.standardizedFileURL.path)
    }

    // MARK: Rules

    /// Places that are nobody's business: never listed, never binned, nor anything inside them.
    /// Paths are relative to home and compared case-insensitively (APFS is usually case-insensitive).
    static let sensitive: [(path: String, why: String)] = [
        // Keys and credentials. Losing these locks people out of servers and accounts.
        (".ssh", "SSH keys"),
        (".gnupg", "GPG keys"),
        (".aws", "cloud credentials"),
        (".azure", "cloud credentials"),
        (".kube", "cluster credentials"),
        (".docker", "registry credentials"),
        (".config/gcloud", "cloud credentials"),
        (".config/gh", "GitHub credentials"),
        (".password-store", "a password store"),
        (".netrc", "saved passwords"),
        ("Library/Keychains", "the keychain"),
        // Synced storage: binning here deletes the file on every device and in the cloud too.
        ("Library/Mobile Documents", "iCloud Drive (deleting syncs everywhere)"),
        ("Library/CloudStorage", "cloud-synced storage (deleting syncs everywhere)"),
        // Personal data stores that look like app data but are people's lives.
        ("Library/Mail", "your mail"),
        ("Library/Messages", "your messages"),
        ("Library/Calendars", "your calendars"),
        ("Library/Application Support/AddressBook", "your contacts"),
        ("Library/Safari", "Safari's history and bookmarks"),
        ("Library/Cookies", "sign-in cookies"),
        ("Library/Accounts", "account settings"),
        ("Library/IdentityServices", "iMessage and FaceTime identity"),
        ("Library/Application Support/com.apple.TCC", "privacy permissions"),
        // Browser profiles: passwords, history, sign-ins. Their caches live in ~/Library/Caches instead.
        ("Library/Application Support/Google/Chrome", "a browser profile"),
        ("Library/Application Support/Firefox", "a browser profile"),
        ("Library/Application Support/BraveSoftware", "a browser profile"),
        ("Library/Application Support/Microsoft Edge", "a browser profile"),
        ("Library/Application Support/Arc", "a browser profile"),
        ("Library/Application Support/Vivaldi", "a browser profile"),
        ("Library/Application Support/com.operasoftware.Opera", "a browser profile"),
        // Password managers.
        ("Library/Application Support/1Password", "a password manager"),
        ("Library/Application Support/Bitwarden", "a password manager"),
        ("Library/Application Support/KeePassXC", "a password manager"),
        ("Library/Group Containers/2BUA8C4S2C.com.1password", "a password manager"),
        ("Library/Containers/com.bitwarden.desktop", "a password manager"),
        // Our own records (kerb, history, last scan): binning them would lose track of what was binned.
        ("Library/Application Support/BinMan", "Bin Man's own records"),
    ]

    /// Apps whose own data is private whatever folder it's in: password managers and browsers.
    /// Uninstalling one never offers its support files, containers, group containers or web data
    /// (vaults, profiles, sign-ins), only things like its caches and logs. Matched by bundle id prefix.
    public static let sensitiveApps: [(prefix: String, why: String)] = [
        ("com.1password", "a password manager"), ("com.agilebits", "a password manager"),
        ("com.bitwarden", "a password manager"), ("org.keepassxc", "a password manager"),
        ("com.dashlane", "a password manager"), ("com.lastpass", "a password manager"),
        ("com.enpass", "a password manager"), ("in.sinew.enpass", "a password manager"), ("com.nordpass", "a password manager"),
        ("com.google.chrome", "a browser"), ("org.mozilla", "a browser"), ("com.brave.browser", "a browser"),
        ("com.microsoft.edgemac", "a browser"), ("company.thebrowser", "a browser"), ("com.vivaldi", "a browser"),
        ("com.operasoftware", "a browser"), ("org.chromium", "a browser"), ("app.zen-browser", "a browser"),
        ("com.kagi.kagimacos", "a browser"), ("org.torproject", "a browser"),
    ]

    public static func sensitiveApp(_ bundleID: String) -> String? {
        let lower = bundleID.lowercased()
        return sensitiveApps.first { lower == $0.prefix || lower.hasPrefix($0.prefix + ".") || lower.hasPrefix($0.prefix) }?.why
    }

    /// Libraries that are bundles of someone's memories. Matched by extension anywhere in the path.
    static let sensitiveExtensions: [String: String] = [
        "photoslibrary": "a Photos library",
        "photolibrary": "a Photos library",
        "musiclibrary": "a Music library",
        "tvlibrary": "a TV library",
        "keychain": "a keychain",
        "keychain-db": "a keychain",
    ]

    // MARK: Questions

    /// May we list this folder or measure it? Anywhere in home (home itself included), except the sensitive spots.
    public func mayList(_ url: URL) -> Verdict {
        guard let resolved = Self.realPath(url.path) else { return .denied("It isn't there.") }
        guard let relative = relativeToHome(resolved) else { return .denied("It's outside your home folder.") }
        if let why = sensitiveReason(relative) { return .denied("That's \(why). Bin Man keeps out.") }
        return .allowed(URL(fileURLWithPath: resolved))
    }

    /// May this be proposed for the bin, or binned? Everything `mayList` demands, it mustn't be on
    /// the keep list, and it must be something specific: not home, not a top-level folder in home,
    /// not a whole folder of ~/Library.
    ///
    /// (Kept things can still be listed: keeping ~/Downloads/Taxes shouldn't make all of Downloads
    /// look unreadable. They just can't be suggested.)
    public func mayBin(_ url: URL) -> Verdict {
        let listing = mayList(url)
        guard case .allowed(let resolved) = listing else { return listing }
        if let entry = keep.entry(coveringResolved: resolved.path) {
            return .denied(entry.path.lowercased() == resolved.path.lowercased()
                           ? Self.keptReason
                           : "It's inside \(entry.name), which you asked Bin Man to keep.")
        }
        guard let relative = relativeToHome(resolved.path) else { return .denied("It's outside your home folder.") }
        let parts = relative.split(separator: "/").map(String.init)
        switch parts.count {
        case 0:
            return .denied("That's your whole home folder.")
        case 1:
            return .denied("That's a whole folder in your home (\(parts[0])). Bin what's inside, not the folder.")
        case 2 where parts[0].caseInsensitiveCompare("Library") == .orderedSame:
            return .denied("That's one of macOS's own Library folders. Bin what's inside, not the folder.")
        default:
            break
        }
        let lower = parts.map { $0.lowercased() }
        // Group containers are shared app data (password managers, chat apps); none of it is rubbish to us.
        if lower[0] == "library", lower[1] == "group containers" {
            return .denied("That's shared app data in a Group Container.")
        }
        // A sandboxed app keeps its documents in its container; only the container's own caches are fair game.
        if lower[0] == "library", lower[1] == "containers" {
            let insideCaches = lower.count > 6 && lower[3] == "data" && lower[4] == "library" && lower[5] == "caches"
            if !insideCaches { return .denied("That's a sandboxed app's own data. Only its caches are fair game.") }
        }
        return listing
    }

    /// `mayList` for a path that is already real: one reached by walking a resolved folder without
    /// following links. Skips `realpath`, which matters when checking every folder in ~/Documents.
    func mayListResolved(_ path: String) -> Bool {
        guard let relative = relativeToHome(path) else { return false }
        return sensitiveReason(relative) == nil
    }

    static let keptReason = "You asked Bin Man to keep this."

    /// The keep-list entry covering this path, if any. Resolves the path.
    public func keptEntry(for url: URL) -> KeepList.Entry? {
        keep.isEmpty ? nil : keep.entry(coveringResolved: KeepList.normalize(url))
    }

    // MARK: Helpers

    /// The path below home, "" for home itself, or nil if it isn't inside home.
    func relativeToHome(_ resolvedPath: String) -> String? {
        if resolvedPath == homePath { return "" }
        let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        guard resolvedPath.hasPrefix(prefix) else { return nil }
        return String(resolvedPath.dropFirst(prefix.count))
    }

    func sensitiveReason(_ relative: String) -> String? {
        let lower = relative.lowercased()
        for entry in Self.sensitive {
            let key = entry.path.lowercased()
            if lower == key || lower.hasPrefix(key + "/") { return entry.why }
        }
        for component in lower.split(separator: "/") {
            if let dot = component.lastIndex(of: "."),
               let why = Self.sensitiveExtensions[String(component[component.index(after: dot)...])] {
                return why
            }
        }
        return nil
    }

    /// When something *inside* this path (relative to home) is one of the private spots: binning
    /// the folder would take that with it (`Library/Application Support/Google` holds Chrome's
    /// profile). Nil when nothing private is inside.
    public static func holdsSensitive(_ relative: String) -> String? {
        let lower = relative.lowercased()
        guard !lower.isEmpty else { return "your whole home folder" }
        for entry in sensitive where entry.path.lowercased().hasPrefix(lower + "/") { return entry.why }
        return nil
    }

    /// Whether two paths name the same place, allowing for case (APFS is usually case-insensitive)
    /// and the `/private` that `realpath` puts in front of `/var` and `/tmp`.
    public static func samePath(_ a: String, _ b: String) -> Bool {
        func canonical(_ p: String) -> String {
            var p = p.lowercased()
            while p.count > 1, p.hasSuffix("/") { p.removeLast() }
            return p.hasPrefix("/private/") ? String(p.dropFirst("/private".count)) : p
        }
        return canonical(a) == canonical(b)
    }

    /// The canonical path with every symlink and `..` resolved by the kernel, or nil if it doesn't exist.
    /// (`URL.resolvingSymlinksInPath` isn't used: it strips `/private` from paths, which breaks prefix checks.)
    public static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
