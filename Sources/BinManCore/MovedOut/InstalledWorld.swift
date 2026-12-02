import AppKit
import CoreServices
import Foundation

/// What the system itself says is installed or running. Injectable, so tests can put an app on "an
/// external disk" or leave the answer out.
public protocol InstalledFacts: Sendable {
    /// LaunchServices knows an app with this bundle id, anywhere (an external disk included).
    func knowsApp(withID id: String) -> Bool
    /// Bundle ids of what's running now, helpers and extensions included.
    func runningIDs() -> Set<String>
    /// Bundle ids of every app Spotlight has indexed, wherever it is. Empty when Spotlight is off.
    func spotlightIDs() -> Set<String>
    /// False when the system's answers can't be trusted (LaunchServices doesn't even know Finder).
    var answers: Bool { get }
    /// Where LaunchServices knows apps with this bundle id, on any disk. Uninstalling asks this of
    /// the app's own ids: a copy, or another program, anywhere else means they're shared.
    func appPaths(withID id: String) -> [String]
}

extension InstalledFacts {
    public func appPaths(withID id: String) -> [String] { [] }
}

/// The real Mac.
public struct SystemInstalledFacts: InstalledFacts {
    public init() {}

    public func knowsApp(withID id: String) -> Bool {
        !NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).isEmpty
    }

    public var answers: Bool { knowsApp(withID: "com.apple.finder") }

    public func appPaths(withID id: String) -> [String] {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).map(\.path)
    }

    public func runningIDs() -> Set<String> {
        var ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        // Every bundle on each running program's path: an app anywhere, its helpers, its services.
        var seen = Set<String>()
        for process in SystemProcessTable().processes() {
            guard let path = process.path else { continue }
            ids.formUnion(BundleIndex.enclosingIDs(of: path, seen: &seen))
        }
        return ids
    }

    public func spotlightIDs() -> Set<String> {
        let wanted = "kMDItemContentType == 'com.apple.application-bundle'" as CFString
        guard let query = MDQueryCreate(kCFAllocatorDefault, wanted, nil, nil),
              MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        var ids = Set<String>()
        for i in 0..<MDQueryGetResultCount(query) {
            guard let raw = MDQueryGetResultAtIndex(query, i) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            if let id = MDItemCopyAttribute(item, kMDItemCFBundleIdentifier) as? String, !id.isEmpty { ids.insert(id) }
        }
        return ids
    }
}

/// Knows nothing and says nothing. For tests, and for tools that only have folders to go on.
public struct NoInstalledFacts: InstalledFacts {
    public init() {}
    public func knowsApp(withID id: String) -> Bool { false }
    public func runningIDs() -> Set<String> { [] }
    public func spotlightIDs() -> Set<String> { [] }
    public var answers: Bool { true }
}

/// Everywhere that shows an app, or a part of one, is still on this Mac. Read-only.
public struct InstalledWorld: Sendable {
    /// Applications folders (two levels are looked at) and Homebrew's caskrooms.
    public var appFolders: [URL]
    /// Folders of command-line tools.
    public var commandFolders: [URL]
    /// Folders of plug-ins, panes, savers, input methods, services, system extensions…
    public var pluginFolders: [URL]
    /// LaunchAgents and LaunchDaemons: each plist's name and label.
    public var launchFolders: [URL]
    /// Files named after their bundle id (PrivilegedHelperTools).
    public var helperFolders: [URL]
    /// Folders that must be readable, or nothing can be concluded about what's installed.
    public var requiredFolders: [URL]
    public var facts: any InstalledFacts

    public init(appFolders: [URL], commandFolders: [URL] = [], pluginFolders: [URL] = [], launchFolders: [URL] = [],
                helperFolders: [URL] = [], requiredFolders: [URL] = [], facts: any InstalledFacts = NoInstalledFacts()) {
        self.appFolders = appFolders
        self.commandFolders = commandFolders
        self.pluginFolders = pluginFolders
        self.launchFolders = launchFolders
        self.helperFolders = helperFolders
        self.requiredFolders = requiredFolders
        self.facts = facts
    }

    public func index() -> AppLeftovers.Installed { AppLeftovers.installed(in: self) }

    /// The real Mac.
    public static func live(home: URL = AppPaths.home) -> InstalledWorld {
        func dir(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }
        func inHome(_ path: String) -> URL { home.appendingPathComponent(path, isDirectory: true) }
        var commands: [URL] = [
            "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin", "/usr/bin", "/bin", "/usr/sbin",
            "/opt/local/bin", "/opt/homebrew/Cellar", "/usr/local/Cellar",
        ].map(dir)
        commands += [
            ".local/bin", "bin", ".cargo/bin", ".bun/bin", "go/bin", ".deno/bin", ".volta/bin", ".npm-global/bin", "Library/pnpm",
            ".local/share/mise/shims", ".asdf/shims", ".pyenv/shims", ".rbenv/shims", ".dotnet/tools", ".yarn/bin",
        ].map(inHome)
        let nvm = inHome(".nvm/versions/node")
        let nodes = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []
        for version in nodes where !version.hasPrefix(".") {
            commands.append(nvm.appendingPathComponent(version).appendingPathComponent("bin", isDirectory: true))
        }
        let plugins = [
            "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/CLAP", "Audio/Plug-Ins/HAL",
            "Audio/Plug-Ins/MAS", "Audio/MIDI Drivers", "QuickLook", "Spotlight", "PreferencePanes", "Screen Savers",
            "Input Methods", "Keyboard Layouts", "Services", "Internet Plug-Ins", "Automator", "ColorPickers",
            "Contextual Menu Items", "Widgets", "PDF Services", "Image Capture/Devices", "Components", "ScriptingAdditions",
            "Extensions", "SystemExtensions", "Frameworks", "StartupItems", "CoreMediaIO/Plug-Ins/DAL", "Address Book Plug-Ins",
            "DriverExtensions", "QuickTime", "Application Support/Avid/Audio/Plug-Ins", "Filesystems", "Bundles", "Workflows",
        ]
        var pluginFolders: [URL] = []
        for plugin in plugins { pluginFolders += [dir("/Library/" + plugin), inHome("Library/" + plugin)] }
        return InstalledWorld(
            appFolders: [
                dir("/Applications"), dir("/Applications/Utilities"), dir("/Applications/Setapp"),
                dir("/System/Applications"), dir("/System/Applications/Utilities"),
                inHome("Applications"), inHome("Applications/Setapp"),
                // Homebrew casks: the Caskroom keeps a folder per installed cask, named after the cask.
                dir("/opt/homebrew/Caskroom"), dir("/usr/local/Caskroom"),
            ],
            commandFolders: commands, pluginFolders: pluginFolders,
            launchFolders: [dir("/Library/LaunchAgents"), dir("/Library/LaunchDaemons"), inHome("Library/LaunchAgents")],
            helperFolders: [dir("/Library/PrivilegedHelperTools")],
            requiredFolders: [dir("/Applications"), dir("/System/Applications")],
            facts: SystemInstalledFacts())
    }
}

/// Reads bundle ids out of bundles. Only Info.plist and launch plists are read.
enum BundleIndex {
    enum Identifier: Equatable {
        case id(String)
        /// No Info.plist, or one without an id: a name is all there is.
        case none
        /// There's an Info.plist and it can't be read: whose this is can't be known.
        case unreadable
    }

    static let extensions: Set<String> = [
        "app", "appex", "xpc", "plugin", "bundle", "systemextension", "prefpane", "qlgenerator", "saver", "mdimporter", "kext",
        "component", "vst", "vst3", "clap", "driver", "dext", "workflow", "service", "action", "wdgt", "framework", "fs",
        "webplugin", "colorpicker", "osax", "aaxplugin", "dpm",
    ]

    static func isBundle(_ path: String) -> Bool { extensions.contains((path as NSString).pathExtension.lowercased()) }

    static func identifier(of bundle: String) -> Identifier {
        // macOS bundles, iPhone apps on Apple silicon, frameworks, and flat bundles.
        for place in ["Contents/Info.plist", "WrappedBundle/Info.plist", "Resources/Info.plist",
                      "Versions/Current/Resources/Info.plist", "Info.plist"] {
            let plist = (bundle as NSString).appendingPathComponent(place)
            var st = stat()
            if stat(plist, &st) != 0 {
                if errno == EACCES || errno == EPERM { return .unreadable }
                continue
            }
            guard (st.st_mode & S_IFMT) == S_IFREG, st.st_size < 8_000_000 else { continue }
            guard let data = FileManager.default.contents(atPath: plist) else { return .unreadable }
            guard let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let id = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { continue }
            return .id(id)
        }
        return .none
    }

    /// The ids of every bundle a file is inside.
    static func enclosingIDs(of path: String, seen: inout Set<String>) -> Set<String> {
        var ids = Set<String>()
        var bundle = path
        while bundle.count > 1 {
            if isBundle(bundle), seen.insert(bundle).inserted, case .id(let id) = identifier(of: bundle) { ids.insert(id) }
            let up = (bundle as NSString).deletingLastPathComponent
            if up == bundle { break }
            bundle = up
        }
        return ids
    }

    private static let innerPlaces = [
        "Contents/Library/LoginItems", "Contents/Library/LaunchServices", "Contents/Library/SystemExtensions",
        "Contents/Library/QuickLook", "Contents/Library/Spotlight", "Contents/Library/Automator", "Contents/Library/Screen Savers",
        "Contents/Helpers", "Contents/PlugIns", "Contents/Plugins", "Contents/Extensions", "Contents/XPCServices",
        "Contents/Frameworks", "Contents/Resources", "Contents/SharedSupport", "Contents/MacOS", "Contents/Applications",
        "Versions/Current/Helpers", "Versions/Current/XPCServices", "Versions/Current/Resources",
        "Helpers", "XPCServices", "Wrapper", "PlugIns",
    ]
    private static let launchPlaces = ["Contents/Library/LaunchAgents", "Contents/Library/LaunchDaemons"]

    /// Ids of everything inside a bundle that macOS knows by its own id: helpers, login items, XPC
    /// services, extensions, and theirs. Conventional places only, a few levels deep.
    static func embedded(in bundle: String, depth: Int = 0, budget: inout Int) -> Set<String> {
        var ids = Set<String>()
        guard depth < 4, budget > 0 else { return ids }
        for place in launchPlaces { ids.formUnion(launchIDs(in: (bundle as NSString).appendingPathComponent(place))) }
        for place in innerPlaces {
            let folder = (bundle as NSString).appendingPathComponent(place)
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for child in children where isBundle(child) {
                budget -= 1
                guard budget > 0 else { return ids }
                let path = (folder as NSString).appendingPathComponent(child)
                // A link inside a bundle points back into it or out of it; either way it's counted elsewhere.
                if KerbStore.isSymlink(path) { continue }
                if case .id(let id) = identifier(of: path) { ids.insert(id) }
                ids.formUnion(embedded(in: path, depth: depth + 1, budget: &budget))
            }
        }
        return ids
    }

    /// A launch folder's plists: each one's file name, its label, and the app its program is in.
    static func launchIDs(in folder: String) -> Set<String> {
        var ids = Set<String>()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for name in names where name.lowercased().hasSuffix(".plist") {
            ids.insert(String(name.dropLast(6)))
            let path = (folder as NSString).appendingPathComponent(name)
            guard let data = FileManager.default.contents(atPath: path), data.count < 1_000_000,
                  let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { continue }
            if let label = plist["Label"] as? String, !label.isEmpty { ids.insert(label) }
            let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [Any])?.first as? String
            if let program {
                var seen = Set<String>()
                ids.formUnion(enclosingIDs(of: program, seen: &seen))
            }
        }
        return ids
    }

    /// A plug-in folder's bundles, and those one folder down (makers keep theirs in a folder of their
    /// own, and system extensions sit in one named by a UUID).
    static func pluginIDs(in folder: String, names: inout Set<String>) -> Set<String> {
        var ids = Set<String>()
        func take(_ path: String, _ names: inout Set<String>) {
            names.insert(AppLeftovers.squash(((path as NSString).lastPathComponent as NSString).deletingPathExtension))
            if case .id(let id) = identifier(of: path) { ids.insert(id) }
            var budget = 200
            ids.formUnion(embedded(in: path, budget: &budget))
        }
        let children = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for child in children where !child.hasPrefix(".") {
            let path = (folder as NSString).appendingPathComponent(child)
            if isBundle(child) { take(path, &names); continue }
            names.insert(AppLeftovers.squash(child))
            for inner in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where isBundle(inner) {
                take((path as NSString).appendingPathComponent(inner), &names)
            }
        }
        return ids
    }
}
