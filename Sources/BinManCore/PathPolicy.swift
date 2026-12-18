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
    /// Private places that are links to somewhere else in home (`~/.ssh` kept with someone's dotfiles):
    /// where they lead, below home and lowercased, is as private as they are.
    let linkedPrivate: [(path: String, why: String)]
    /// What a walk asks: the fixed places, and those.
    let privatePlaces: PrivatePlaces

    public init(home: URL = AppPaths.home, keep: KeepList = KeepList(), moveFacts: (any MoveFacts)? = nil) {
        let resolved = Self.realPath(home.path) ?? home.standardizedFileURL.path
        self.homePath = resolved
        self.home = URL(fileURLWithPath: resolved, isDirectory: true)
        self.keep = keep
        let linked = Self.linked(in: resolved)
        linkedPrivate = linked
        privatePlaces = linked.isEmpty ? .shared : PrivatePlaces(also: linked)
        self.moveFacts = moveFacts ?? MoveFactsOverride.current ?? SystemMoveFacts()
    }

    /// Why this user can't move it, or nil when they can. Separate from `mayBin` (which is about
    /// what Bin Man is allowed to suggest): something can pass every rule and still belong to the
    /// system. Every place that offers, puts out or collects asks both.
    public func hold(_ url: URL) -> HoldReason? {
        moveFacts.hold(for: Self.realPath(url.path) ?? url.standardizedFileURL.path)
    }

    /// Only names are looked at (`lstat`, and `realpath` for what's reached through a link).
    private static func linked(in home: String) -> [(path: String, why: String)] {
        var isLink: [String: Bool] = [:]
        func link(_ path: String) -> Bool {
            if let known = isLink[path] { return known }
            var st = stat()
            let answer = lstat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFLNK
            isLink[path] = answer
            return answer
        }
        var out: [(path: String, why: String)] = []
        for entry in sensitive {
            var path = home
            guard PathText.parts(entry.path).contains(where: { path += "/" + $0; return link(path) }),
                  let real = realPath(home + "/" + entry.path), PathText.isInside(real, home) else { continue }
            out.append((String(real.dropFirst(home.count + 1)).lowercased(), entry.why))
        }
        return out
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
        ("Library/Application Support/Google/Chrome Beta", "a browser profile"),
        ("Library/Application Support/Google/Chrome Dev", "a browser profile"),
        ("Library/Application Support/Google/Chrome Canary", "a browser profile"),
        ("Library/Application Support/Google/Chrome for Testing", "a browser profile"),
        ("Library/Application Support/Chromium", "a browser profile"),
        ("Library/Application Support/Microsoft Edge Beta", "a browser profile"),
        ("Library/Application Support/Microsoft Edge Dev", "a browser profile"),
        ("Library/Application Support/Microsoft Edge Canary", "a browser profile"),
        ("Library/Application Support/com.operasoftware.OperaGX", "a browser profile"),
        ("Library/Application Support/com.operasoftware.OperaNext", "a browser profile"),
        ("Library/Application Support/com.operasoftware.OperaDeveloper", "a browser profile"),
        ("Library/Application Support/Vivaldi Snapshot", "a browser profile"),
        ("Library/Application Support/Dia", "a browser profile"),
        ("Library/Application Support/company.thebrowser.Browser", "a browser profile"),
        ("Library/Application Support/company.thebrowser.dia", "a browser profile"),
        ("Library/Application Support/Comet", "a browser profile"),
        ("Library/Application Support/Aside", "a browser profile"),
        ("Library/Application Support/zen", "a browser profile"),
        ("Library/Application Support/Orion", "a browser profile"),
        ("Library/Application Support/Orion RC", "a browser profile"),
        ("Library/Application Support/TorBrowser-Data", "a browser profile"),
        ("Library/Application Support/Mullvad Browser", "a browser profile"),
        ("Library/Application Support/LibreWolf", "a browser profile"),
        ("Library/Application Support/Waterfox", "a browser profile"),
        ("Library/Application Support/Floorp", "a browser profile"),
        ("Library/Application Support/Yandex", "a browser profile"),
        ("Library/Application Support/SigmaOS", "a browser profile"),
        ("Library/Application Support/Thorium", "a browser profile"),
        ("Library/Containers/com.apple.Safari", "Safari's data"),
        ("Library/Containers/com.duckduckgo.macos.browser", "a browser profile"),
        // Password managers.
        ("Library/Application Support/Dashlane", "a password manager"),
        ("Library/Application Support/LastPass", "a password manager"),
        ("Library/Application Support/Enpass", "a password manager"),
        ("Library/Application Support/NordPass", "a password manager"),
        ("Library/Application Support/Proton Pass", "a password manager"),
        ("Library/Containers/in.sinew.Enpass-Desktop", "a password manager"),
        ("Library/Application Support/1Password", "a password manager"),
        ("Library/Application Support/Bitwarden", "a password manager"),
        ("Library/Application Support/KeePassXC", "a password manager"),
        ("Library/Group Containers/2BUA8C4S2C.com.1password", "a password manager"),
        ("Library/Containers/com.bitwarden.desktop", "a password manager"),
        // AI tools' sign-ins and keys, beside the models the Big files bin lists.
        (".cache/huggingface/token", "a sign-in token"),
        (".cache/huggingface/stored_tokens", "sign-in tokens"),
        (".huggingface/token", "a sign-in token"),
        (".ollama/id_ed25519", "Ollama's private key"),
        (".ollama/id_ed25519.pub", "Ollama's key"),
        (".lmstudio/credentials", "sign-in details"),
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

    /// More apps whose leftovers are never offered at all by the "Moved out" bin, which has only a
    /// bundle id to go on: mail, messages, VPNs, wallets, authenticators, backup and sync.
    static let privateApps: [(prefix: String, why: String)] = [
        ("com.keepersecurity", "a password manager"), ("com.callpod", "a password manager"), ("com.roboform", "a password manager"),
        ("com.siber", "a password manager"), ("com.outercorner.secrets", "a password manager"), ("com.selznick", "a password manager"),
        ("com.markmcguill.strongbox", "a password manager"), ("com.strongbox", "a password manager"), ("me.proton", "a private app"),
        ("ch.proton", "a private app"), ("com.proton", "a private app"), ("com.authy", "an authenticator"), ("com.yubico", "an authenticator"),
        ("com.duckduckgo", "a browser"), ("com.maxthon", "a browser"), ("com.colliderli", "a private app"), ("net.waterfox", "a browser"),
        ("org.waterfox", "a browser"), ("com.sigmaos", "a browser"), ("com.pushplaylabs", "a browser"), ("io.gitlab.librewolf", "a browser"),
        ("com.ledger", "a wallet"), ("com.exodus", "a wallet"), ("exodus", "a wallet"), ("io.exodus", "a wallet"), ("io.trezor", "a wallet"), ("org.electrum", "a wallet"),
        ("com.electrum", "a wallet"), ("org.bitcoin", "a wallet"), ("org.ethereum", "a wallet"), ("io.atomicwallet", "a wallet"),
        ("org.monero", "a wallet"), ("com.coinbase", "a wallet"), ("io.metamask", "a wallet"), ("app.phantom", "a wallet"), ("com.sparrow", "a wallet"),
        ("com.readdle.smartemail", "mail"), ("com.airmailapp", "mail"), ("it.bloop", "mail"), ("com.mimestream", "mail"), ("com.superhuman", "mail"),
        ("com.postbox", "mail"), ("com.freron", "mail"), ("com.canarymail", "mail"), ("io.canarymail", "mail"), ("com.edisonmail", "mail"),
        ("com.hey", "mail"), ("email.dove", "mail"), ("com.missiveapp", "mail"), ("com.sparkmailapp", "mail"), ("com.eudora", "mail"),
        ("org.whispersystems", "messages"), ("net.whatsapp", "messages"), ("desktop.whatsapp", "messages"), ("ru.keepcoder", "messages"),
        ("org.telegram", "messages"), ("com.tdesktop", "messages"), ("ch.threema", "messages"), ("com.wire", "messages"), ("com.viber", "messages"),
        ("com.automattic.beeper", "messages"), ("com.skype", "messages"), ("im.riot", "messages"), ("im.vector", "messages"), ("org.signal", "messages"),
        ("net.tunnelblick", "a VPN"), ("com.nordvpn", "a VPN"), ("com.expressvpn", "a VPN"), ("net.mullvad", "a VPN"),
        ("com.surfshark", "a VPN"), ("com.cisco", "a VPN"), ("com.viscosityvpn", "a VPN"), ("com.wireguard", "a VPN"), ("io.tailscale", "a VPN"),
        ("com.tailscale", "a VPN"), ("com.privateinternetaccess", "a VPN"), ("com.windscribe", "a VPN"), ("com.tunnelbear", "a VPN"),
        ("net.ivpn", "a VPN"), ("com.fortinet", "a VPN"), ("com.paloaltonetworks", "a VPN"), ("org.openvpn", "a VPN"), ("com.cloudflare.1dot1dot1dot1", "a VPN"),
        ("com.bombich", "a backup app"), ("com.shirt-pocket", "a backup app"), ("com.haystacksoftware", "a backup app"), ("com.arqbackup", "a backup app"),
        ("com.backblaze", "a backup app"), ("com.crashplan", "a backup app"), ("com.code42", "a backup app"), ("com.econtechnologies", "a backup app"),
        ("com.acronis", "a backup app"), ("com.carbonite", "a backup app"), ("com.duplicati", "a backup app"), ("com.imazing", "a backup app"),
        ("com.digidna", "a backup app"), ("com.getdropbox", "a sync app"), ("com.dropbox", "a sync app"), ("com.box", "a sync app"),
        ("com.pcloud", "a sync app"), ("mega", "a sync app"), ("nz.mega", "a sync app"), ("com.nextcloud", "a sync app"), ("com.owncloud", "a sync app"),
        ("com.resilio", "a sync app"), ("net.syncthing", "a sync app"), ("com.tresorit", "a sync app"), ("com.sync", "a sync app"),
        ("com.synology", "a sync app"), ("com.egnyte", "a sync app"), ("com.insynchq", "a sync app"), ("com.expandrive", "a sync app"),
        ("com.yandex.disk", "a sync app"), ("ru.yandex", "a sync app"), ("com.agiletortoise", "a notes app"),
    ]

    /// Words in an id that mean the same wherever they turn up.
    private static let privateWords: [(word: String, why: String)] = [
        ("password", "a password manager"), ("keychain", "a password manager"), ("vault", "a password manager"), ("keepass", "a password manager"),
        ("authenticator", "an authenticator"), ("2fa", "an authenticator"), ("totp", "an authenticator"),
        ("browser", "a browser"), ("firefox", "a browser"), ("chrom", "a browser"), ("safari", "a browser"),
        ("wallet", "a wallet"), ("bitcoin", "a wallet"), ("crypto", "a wallet"), ("ledger", "a wallet"), ("ethereum", "a wallet"),
        ("mail", "mail"), ("inbox", "mail"), ("outlook", "mail"), ("thunderbird", "mail"), ("messenger", "messages"), ("whatsapp", "messages"),
        ("telegram", "messages"), ("signal", "messages"), ("vpn", "a VPN"), ("wireguard", "a VPN"), ("backup", "a backup app"),
        ("timemachine", "a backup app"), ("sync", "a sync app"), ("dropbox", "a sync app"), ("onedrive", "a sync app"), ("gdrive", "a sync app"),
        ("googledrive", "a sync app"), ("drivefs", "a sync app"), ("nextcloud", "a sync app"),
    ]

    /// What kind of private app an id names, or nil.
    static func privateApp(_ bundleID: String) -> String? {
        if let why = sensitiveApp(bundleID) { return why }
        let lower = bundleID.lowercased()
        if let found = privateApps.first(where: { lower == $0.prefix || lower.hasPrefix($0.prefix) }) { return found.why }
        // Not the first part: `email.dove` is named above, and every `.email` address isn't mail.
        let words = lower.split(separator: ".").dropFirst().joined(separator: ".")
        return privateWords.first { words.contains($0.word) }?.why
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
    /// the keep list or hold anything that is, and it must be something specific: not home, not a top-level folder in home,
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
        // Taking a folder takes what's in it: `Library/Application Support/Google` holds Chrome's profile.
        // (What's private by its name, like a Photos library, is found when the folder's measured.)
        if !relative.isEmpty, let why = holdsPrivate(relative), relative.contains("/") {
            return .denied("It holds \(why). Bin Man keeps out.")
        }
        let parts = PathText.parts(relative)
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
        // Taking a folder takes what's kept in it.
        if let entry = keep.entry(insideResolved: resolved.path) { return .denied(Self.holdsKept(entry)) }
        let lower = parts.map { $0.lowercased() }
        if let why = ModelCaches.refusal(parts: lower) { return .denied(why) }
        if let why = AITools.refusal(resolved: resolved.path, home: homePath) { return .denied(why) }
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
    static func holdsKept(_ entry: KeepList.Entry) -> String { "It holds \(entry.name), which you asked Bin Man to keep." }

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
        // It, or a folder above it, is one of them (asked of every row, so a lookup each).
        if let why = privatePlaces.why(relative: lower) { return why }
        for folder in PathText.ancestors(of: lower) { if let why = privatePlaces.why(relative: folder) { return why } }
        for component in PathText.parts(lower) {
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

    /// The same, and where a private place that's a link leads.
    func holdsPrivate(_ relative: String) -> String? {
        let lower = relative.lowercased()
        guard privatePlaces.couldContain(lower) else { return nil }
        if let why = Self.holdsSensitive(relative) { return why }
        return linkedPrivate.first { PathText.isInside($0.path, lower) }?.why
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
