import Foundation

/// What AI coding tools leave that they'd fetch or make again: Claude Code builds it has stopped
/// using, and the caches a handful of editors keep outside ~/Library/Caches. Exactly those, by
/// name and place: nothing beside them (settings, sign-ins, chats, extensions) is ever offered.
public enum AITools {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        /// `<version>` files and `bundles/<version>@<id>` folders in Claude Code's `versions`.
        case claudeBuilds
        /// The cache folders, by exact name, straight inside an editor's Application Support folder.
        case editorCaches

        /// Is this path (resolved, as is `root`) shaped like one of this kind's things? Shape only:
        /// whether a build is still wanted is `AITools.problem`.
        public func isOne(_ path: String, root: String) -> Bool {
            let lower = path.lowercased(), prefix = root.lowercased() + "/"
            guard lower.hasPrefix(prefix) else { return false }
            let parts = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            switch self {
            case .claudeBuilds:
                if parts.count == 1 { return AITools.version(parts[0], bundle: false) != nil }
                return parts.count == 2 && parts[0] == "bundles" && AITools.version(parts[1], bundle: true) != nil
            case .editorCaches:
                return parts.count == 1 && AITools.cacheNames.contains(parts[0].lowercased())
            }
        }
    }

    /// Why a build stays where it is.
    public enum Problem: Sendable, Equatable {
        /// It's what the `claude` command starts.
        case inUse
        /// Nothing newer is here, whatever `claude` points at.
        case newest
        /// Something is still running from it (a session started before the last update).
        case running
        /// `claude` doesn't lead into this folder, so there's no saying which build matters.
        case cantTell

        public var message: String {
            switch self {
            case .inUse: "That's the Claude Code you're using."
            case .newest: "That's the newest Claude Code build here."
            case .running: "A Claude Code session is still running on it. It can go once that's finished."
            case .cantTell: "Bin Man can't tell which Claude Code build is in use."
            }
        }
    }

    public static let binID = "aitools"
    static let buildsSourceID = "aitools.claude-builds"

    /// Folder names (lowercased) that are caches in an Electron editor's own folder. Their
    /// neighbours (`User`, `Cookies`, `Local Storage`, `Partitions`…) are settings and sign-ins.
    static let cacheNames: Set<String> = ["cache", "cache.noindex", "code cache", "gpucache", "cacheddata", "cachedextensionvsixs"]

    /// The editors looked in: the folder each keeps in ~/Library/Application Support.
    static let editors: [(id: String, name: String, folder: String)] = [
        ("code", "VS Code", "Code"),
        ("code-insiders", "VS Code Insiders", "Code - Insiders"),
        ("vscodium", "VSCodium", "VSCodium"),
        ("cursor", "Cursor", "Cursor"),
        ("windsurf", "Windsurf", "Windsurf"),
        ("antigravity", "Antigravity", "Antigravity"),
        ("claude", "Claude", "Claude"),
    ]

    /// Below home, where the native installer keeps every build, and the command that starts one.
    static let versionsFolder = ".local/share/claude/versions"
    static let launcher = ".local/bin/claude"

    public static func sources(home: URL) -> [CleanupSource] {
        [CleanupSource(id: buildsSourceID, name: "Old Claude Code builds",
                       root: home.appendingPathComponent(versionsFolder, isDirectory: true), strategy: .aiTools(.claudeBuilds))]
        + editors.map { editor in
            CleanupSource(id: "aitools.cache." + editor.id, name: editor.name + " caches",
                          root: home.appendingPathComponent("Library/Application Support/" + editor.folder, isDirectory: true),
                          strategy: .aiTools(.editorCaches))
        }
    }

    /// "2.1.337" → [2, 1, 337]; "2.1.347@868551ef31b5.30613955" likewise when `bundle`. Nil for
    /// anything else, so a file Claude Code adds later under another name is never taken for a build.
    static func version(_ name: String, bundle: Bool) -> [Int]? {
        var number = name[...]
        if let at = name.firstIndex(of: "@") {
            guard bundle, name.index(after: at) != name.endIndex else { return nil }
            number = name[..<at]
        } else if bundle {
            return nil
        }
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.count <= 9 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    /// "Claude Code 2.1.337", from a build's path alone, or nil when it isn't one.
    public static func name(forPath path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let last = parts.last, parts.count >= 6 else { return nil }
        let inBundles = parts[parts.count - 2] == "bundles"
        let above = Array(parts.dropLast(inBundles ? 2 : 1).suffix(4))
        guard above == versionsFolder.split(separator: "/").map(String.init), let version = version(last, bundle: inBundles) else { return nil }
        return "Claude Code " + version.map(String.init).joined(separator: ".")
    }

    /// The things of this kind under a source's root, by shape. A root that's a link to somewhere
    /// else gives nothing. Links inside it are never candidates (each build has one beside it).
    public static func found(in root: URL, kind: Kind) -> [String] {
        guard let resolved = PathPolicy.realPath(root.path), PathPolicy.samePath(resolved, root.path),
              let names = try? QuietFolder.names(resolved) else { return [] }
        func type(_ path: String) -> mode_t? {
            var st = stat()
            return lstat(path, &st) == 0 ? st.st_mode & S_IFMT : nil
        }
        switch kind {
        case .editorCaches:
            return names.sorted().map { resolved + "/" + $0 }.filter { kind.isOne($0, root: resolved) && type($0) == S_IFDIR }
        case .claudeBuilds:
            var out = names.sorted().map { resolved + "/" + $0 }.filter { kind.isOne($0, root: resolved) && type($0) == S_IFREG }
            let bundles = resolved + "/bundles"
            if type(bundles) == S_IFDIR, let inside = try? QuietFolder.names(bundles) {
                out += inside.sorted().map { bundles + "/" + $0 }.filter { kind.isOne($0, root: resolved) && type($0) == S_IFDIR }
            }
            return out
        }
    }

    /// What `claude` starts, resolved through every link, when that's inside `root`.
    static func current(root: String) -> String? {
        // `root` is home's `.local/share/claude/versions`.
        let home = URL(fileURLWithPath: root).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().path
        guard let real = PathPolicy.realPath(home + "/" + launcher), PathText.isInside(real.lowercased(), root.lowercased()) else { return nil }
        return real
    }

    private static func holds(_ path: String, _ program: String) -> Bool {
        let path = path.lowercased(), program = program.lowercased()
        return program == path || program.hasPrefix(path + "/")
    }

    /// Why this thing (resolved, shaped right, under the resolved `root`) stays, or nil when it can
    /// go. Asked when it's found and again right before it's moved: a build that was old when it
    /// was ticked can be the one in use by bin day only if someone rolled back, but a session can
    /// start on it at any time.
    public static func problem(_ path: String, root: String, kind: Kind, running: any RunningAppProbe) -> Problem? {
        guard kind == .claudeBuilds else { return nil }
        guard let current = current(root: root) else { return .cantTell }
        if holds(path, current) { return .inUse }
        let name = (path as NSString).lastPathComponent
        let mine = version(name, bundle: name.contains("@"))
        let newest = found(in: URL(fileURLWithPath: root), kind: kind)
            .compactMap { other -> [Int]? in
                let name = (other as NSString).lastPathComponent
                return version(name, bundle: name.contains("@"))
            }
            .max { $0.lexicographicallyPrecedes($1) }
        if let mine, let newest, !mine.lexicographicallyPrecedes(newest) { return .newest }
        if !running.processes(runningFrom: path).isEmpty { return .running }
        return nil
    }

    /// Why something in Claude Code's own folder may not be binned, or nil when the rest of
    /// `PathPolicy` decides. Only builds can go, and never the one `claude` starts: head office
    /// runs on it, and so does whoever is asking. `resolved` and `home` are real paths.
    static func refusal(resolved: String, home: String) -> String? {
        let own = home + "/.local/share/claude"
        guard PathPolicy.samePath(resolved, own) || PathText.isInside(resolved.lowercased(), own.lowercased()) else { return nil }
        let root = home + "/" + versionsFolder
        guard Kind.claudeBuilds.isOne(resolved, root: root) else { return "That's Claude Code itself. Only its old builds can go." }
        if let current = current(root: root), holds(resolved, current) { return Problem.inUse.message }
        return nil
    }
}
