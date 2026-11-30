import AppKit
import Foundation

/// The installed app a folder named after a bundle id belongs to. Only for showing: everything that
/// decides, moves, saves or sends goes by path.
public struct AppName: Sendable, Equatable {
    /// "Paintbox", or "Paintbox (updater)".
    public let title: String
    /// The app, for its icon.
    public let appPath: String

    public init(title: String, appPath: String) {
        self.title = title
        self.appPath = appPath
    }
}

/// Names the app behind `com.example.Paintbox`. Exact or not at all: the folder's name is the id of an
/// app that's installed, or of something inside one. Never by resemblance, and no list of apps.
public struct AppNamer: Sendable {
    /// Where an app has to be to count as installed. Anywhere else (a disk image, a build folder, the
    /// Trash) LaunchServices may know it too, and it isn't.
    let roots: [String]
    /// Paths of apps with this id.
    let locate: @Sendable (String) -> [String]

    public init(roots: [URL], locate: @escaping @Sendable (String) -> [String]) {
        self.roots = roots.map { PathPolicy.realPath($0.path) ?? $0.path }
        self.locate = locate
    }

    /// The same Applications folders as everything else that asks what's installed, through
    /// LaunchServices one id at a time: no index is built.
    public static func live(_ world: InstalledWorld, home: URL = AppPaths.home, isolated: Bool = AppPaths.isIsolated) -> AppNamer {
        let roots = world.appFolders
        guard isolated else { return AppNamer(roots: roots, locate: launchServices) }
        // LaunchServices doesn't know a stand-in home's apps.
        let pretend = byFolder([home.appendingPathComponent("Applications")])
        return AppNamer(roots: roots) { pretend($0) + launchServices($0) }
    }

    private static let launchServices: @Sendable (String) -> [String] = {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0).map(\.path)
    }

    /// From the apps in these folders alone.
    public static func byFolder(_ folders: [URL]) -> @Sendable (String) -> [String] {
        var byID: [String: [String]] = [:]
        for app in AppLeftovers.installed(appFolders: folders, commandFolders: []).apps {
            if let id = app.bundleID { byID[id.lowercased(), default: []].append(app.path) }
        }
        let known = byID
        return { known[$0.lowercased()] ?? [] }
    }

    /// Never more names than this are looked at in one bin: a folder of 50,000 logs isn't 50,000 apps.
    public static let looked = 2_000

    /// The apps behind these folder names, by lowercased name. Off the main thread.
    public func names(for folders: some Sequence<String>) -> [String: AppName] {
        var out: [String: AppName] = [:]
        var seen = Set<String>()
        var embedded: [String: Set<String>] = [:]
        for folder in folders {
            guard seen.count < Self.looked else { break }
            guard Self.couldBeID(folder), seen.insert(folder.lowercased()).inserted else { continue }
            if let found = name(of: folder, embedded: &embedded) { out[folder.lowercased()] = found }
        }
        return out
    }

    private func name(of id: String, embedded: inout [String: Set<String>]) -> AppName? {
        if let app = app(withID: id) {
            // An app inside another (a helper, an updater) goes by the one people know.
            return Self.displayName(app).map { AppName(title: $0, appPath: app) }
        }
        // A helper that isn't an app itself: an app's id and more, and really inside that app.
        var shorter = id.split(separator: ".", omittingEmptySubsequences: false).dropLast()
        while shorter.count >= 2 {
            let parent = shorter.joined(separator: ".")
            shorter = shorter.dropLast()
            guard let app = app(withID: parent) else { continue }
            guard let name = Self.displayName(app) else { return nil }
            // Squirrel, which keeps its downloads under the app's id and "ShipIt".
            if id.lowercased() == parent.lowercased() + ".shipit" {
                let squirrel = somethingExists(atPath: app + "/Contents/Frameworks/Squirrel.framework")
                return squirrel ? AppName(title: "\(name) (updater)", appPath: app) : nil
            }
            let inside: Set<String>
            if let known = embedded[app] {
                inside = known
            } else {
                var budget = 600
                inside = Set(BundleIndex.embedded(in: app, budget: &budget).map { $0.lowercased() })
                embedded[app] = inside
            }
            return inside.contains(id.lowercased()) ? AppName(title: name, appPath: app) : nil
        }
        return nil
    }

    /// The outermost installed app that is, or holds, the app with this id.
    private func app(withID id: String) -> String? {
        let found = locate(id).compactMap { path -> (root: Int, path: String, inside: Bool)? in
            guard let real = PathPolicy.realPath(path),
                  let root = roots.firstIndex(where: { real.hasPrefix($0 + "/") }),
                  case .id(let actual) = BundleIndex.identifier(of: real), actual.lowercased() == id.lowercased() else { return nil }
            let rest = real.dropFirst(roots[root].count + 1).split(separator: "/")
            guard let outer = rest.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
            return (root, roots[root] + "/" + rest[...outer].joined(separator: "/"), outer < rest.count - 1)
        }
        // The same helper in two makers' apps is nobody's in particular.
        if found.allSatisfy(\.inside), Set(found.map(\.path)).count > 1 { return nil }
        return found.filter { !$0.inside || found.allSatisfy(\.inside) }.min { ($0.root, $0.path.count, $0.path) < ($1.root, $1.path.count, $1.path) }?.path
    }

    /// What Finder calls it, in the user's language.
    static func displayName(_ app: String) -> String? {
        var name = FileManager.default.displayName(atPath: app)
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        return clean(name)
    }

    /// A name fit to show: one line, nothing that hides or turns text round, not endless.
    static func clean(_ name: String) -> String? {
        let kept = name.unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: false
            default: true
            }
        }
        let text = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : String(text.prefix(60))
    }

    /// Worth asking about: dots, and only what an id may have in it.
    static func couldBeID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, name.utf8.count <= 155, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        guard parts.count > 2 || !plainFiles.contains(parts[1].lowercased()) else { return false }
        return name.unicodeScalars.allSatisfy { $0.isASCII && ($0 == "." || $0 == "-" || $0 == "_" || CharacterSet.alphanumerics.contains($0)) }
    }

    private static let plainFiles: Set<String> = ["log", "txt", "plist", "db", "gz", "zip", "json", "ips", "diag", "out", "err", "old"]

    /// What a few folders everyone has are, where that's certain. Said under the name, never instead of it.
    public static func plainly(_ folder: String, inBin binID: String) -> String? {
        switch binID {
        case "caches": plainCaches[folder]
        case "logs": plainLogs[folder]
        default: nil
        }
    }

    private static let plainCaches = [
        "GeoServices": "Maps and location", "com.apple.python": "Python's compiled files", "Homebrew": "Homebrew downloads",
        "pip": "Python packages", "pypoetry": "Poetry's Python packages", "node-gyp": "For building Node.js add-ons",
        "Yarn": "Yarn's packages", "CocoaPods": "CocoaPods' packages", "ms-playwright": "Playwright's browsers",
        "go-build": "Go's build cache", "org.swift.swiftpm": "Swift Package Manager",
    ]
    private static let plainLogs = ["DiagnosticReports": "Crash reports", "CoreSimulator": "Simulator logs"]
}

/// The names resolved so far, for the rows of App caches and Logs and wherever the same things show.
public struct AppNameBook: Sendable, Equatable {
    /// The folders whose children are named after ids, and each one's bin.
    private var bins: [String: String] = [:]
    /// By folder, then by lowercased child name.
    private var names: [String: [String: AppName]] = [:]

    public init() {}

    public static let binIDs: Set<String> = ["caches", "logs"]

    /// Replaces what's known about this bin's folders: an app that's gone loses its name.
    public mutating func set(_ found: [String: AppName], for bin: CleanupCategory) {
        guard Self.binIDs.contains(bin.id) else { return }
        for source in bin.sources {
            bins[source.root.path] = bin.id
            names[source.root.path] = found
        }
    }

    public func name(ofPath path: String) -> AppName? {
        guard let (folder, child) = Self.split(path) else { return nil }
        return names[folder]?[child.lowercased()]
    }

    /// Goes in the caption of something with no app behind it.
    public func plainly(path: String) -> String? {
        guard let (folder, child) = Self.split(path), let bin = bins[folder] else { return nil }
        return AppNamer.plainly(child, inBin: bin)
    }

    /// "Paintbox, com.example.Paintbox": what VoiceOver reads, and anything that looks for a row by name.
    public func spoken(_ name: String, path: String) -> String {
        self.name(ofPath: path).map { "\($0.title), \(name)" } ?? name
    }

    private static func split(_ path: String) -> (String, String)? {
        guard let slash = path.lastIndex(of: "/"), slash > path.startIndex else { return nil }
        return (String(path[..<slash]), String(path[path.index(after: slash)...]))
    }
}
