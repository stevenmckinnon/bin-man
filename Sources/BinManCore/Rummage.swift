import Foundation

public enum RummageFrequency: String, Codable, Sendable, CaseIterable {
    case often, sometimes, never

    public var label: String {
        switch self {
        case .often: "Often"
        case .sometimes: "Sometimes"
        case .never: "Never"
        }
    }
}

/// Every so often he holds one thing up from the scan: "Found this in the porch pile from 2021.
/// Keep it?" Only things that are genuinely interesting, only from the bins that hold people's own
/// stuff, never anything already on the kerb, kept, or in the Trash, and never the same thing twice.
public struct RummageFind: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// An installer for an app that's already in /Applications.
        case installerForInstalledApp(String)
        /// A name that tells a story ("final FINAL v2 (1).docx").
        case funnyName
        /// The oldest thing in the porch pile (Downloads).
        case oldest
        /// The single biggest file on the street.
        case biggest
    }

    public let item: ScanItem
    public let binID: String
    public let reason: Reason

    public init(item: ScanItem, binID: String, reason: Reason) {
        self.item = item
        self.binID = binID
        self.reason = reason
    }
}

public enum Rummage {
    /// Bins with people's own things in. Caches and logs aren't interesting to hold up.
    public static let bins: Set<String> = ["downloads", "bigfiles", "backups"]
    /// Downloads have to be at least this old to count as the "oldest thing".
    public static let oldestMinDays = 365
    /// The biggest file has to be at least this big to be worth a fuss.
    public static let biggestMinBytes: Int64 = 1_000_000_000

    /// Whether to look for a find at all this time.
    /// - often: once a session; sometimes: once a session, no more than every 3 days; never: never.
    public static func shouldOffer(_ frequency: RummageFrequency, lastOffered: Date?, offeredThisSession: Bool,
                                   now: Date = Date()) -> Bool {
        guard !offeredThisSession else { return false }
        switch frequency {
        case .never: return false
        case .often: return true
        case .sometimes:
            guard let lastOffered else { return true }
            return now.timeIntervalSince(lastOffered) >= 3 * 86_400
        }
    }

    /// Every interesting thing, best first.
    public static func candidates(in results: [ScanResult], installedApps: Set<String>, seen: Set<String>,
                                  isOut: (URL) -> Bool, now: Date = Date()) -> [RummageFind] {
        var pool: [(ScanItem, String)] = []
        for result in results where bins.contains(result.id) && !result.category.isTrash {
            for item in result.items where !seen.contains(item.url.path) && !isOut(item.url) && item.modelName == nil {
                pool.append((item, result.id))
            }
        }
        guard !pool.isEmpty else { return [] }
        let apps = Set(installedApps.map(normalizedAppName).filter { $0.count >= 3 })

        var finds: [RummageFind] = []
        var used = Set<String>()
        func add(_ item: ScanItem, _ bin: String, _ reason: RummageFind.Reason) {
            guard used.insert(item.url.path).inserted else { return }
            finds.append(RummageFind(item: item, binID: bin, reason: reason))
        }

        for (item, bin) in pool.sorted(by: { $0.0.bytes > $1.0.bytes }) {
            if let app = installedApp(for: item.name, apps: apps, original: installedApps) {
                add(item, bin, .installerForInstalledApp(app))
            }
        }
        for (item, bin) in pool.sorted(by: { $0.0.bytes > $1.0.bytes }) where hasFunnyName(item.name) {
            add(item, bin, .funnyName)
        }
        let old = pool.filter { $0.1 == "downloads" && ($0.0.modified.map { now.timeIntervalSince($0) >= Double(oldestMinDays) * 86_400 } ?? false) }
        if let oldest = old.min(by: { ($0.0.modified ?? now) < ($1.0.modified ?? now) }) {
            add(oldest.0, oldest.1, .oldest)
        }
        if let biggest = pool.max(by: { $0.0.bytes < $1.0.bytes }), biggest.0.bytes >= biggestMinBytes {
            add(biggest.0, biggest.1, .biggest)
        }
        return finds
    }

    /// One find, rotating through the kinds so it isn't always the installer.
    public static func pick(in results: [ScanResult], installedApps: Set<String>, seen: Set<String>,
                            isOut: (URL) -> Bool, now: Date = Date(), turn: Int = 0) -> RummageFind? {
        let all = candidates(in: results, installedApps: installedApps, seen: seen, isOut: isOut, now: now)
        guard !all.isEmpty else { return nil }
        // Group by kind, in priority order, then take the turn-th kind that has something.
        var kinds: [[RummageFind]] = []
        for find in all {
            if let i = kinds.firstIndex(where: { sameKind($0[0].reason, find.reason) }) { kinds[i].append(find) } else { kinds.append([find]) }
        }
        return kinds[abs(turn) % kinds.count].first
    }

    static func sameKind(_ a: RummageFind.Reason, _ b: RummageFind.Reason) -> Bool {
        switch (a, b) {
        case (.installerForInstalledApp, .installerForInstalledApp), (.funnyName, .funnyName), (.oldest, .oldest), (.biggest, .biggest): true
        default: false
        }
    }

    // MARK: Funny names

    /// Names with a story: copies of copies, finals that weren't, keyboard mashing.
    public static func hasFunnyName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let stem = (lower as NSString).deletingPathExtension
        if stem.components(separatedBy: "final").count - 1 >= 2 { return true }
        let phrases = ["final final", "final_final", "final-final", "finalfinal", "final v", "final2", "final 2", "(final)",
                       "copy of copy", "copy copy", "untitled", "new folder", "asdf", "qwerty", "delete me", "deleteme",
                       "do not delete", "dont delete", "don't delete",
                       "test123", "aaaa", "old old", "backup of backup", "really final", "use this one"]
        if phrases.contains(where: { lower.contains($0) }) { return true }
        // "report (3).pdf" and up: downloaded more than twice.
        if let range = stem.range(of: #"\((\d+)\)$"#, options: .regularExpression),
           let n = Int(stem[range].dropFirst().dropLast()), n >= 3 { return true }
        return false
    }

    // MARK: Installers

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "zip", "xip"]

    /// "Firefox 120.0.dmg" → "firefox"; "Visual Studio Code.app" → "visualstudiocode".
    public static func normalizedAppName(_ name: String) -> String {
        var stem = name
        if stem.lowercased().hasSuffix(".app") { stem = String(stem.dropLast(4)) }
        return stem.lowercased().filter { $0.isLetter }
    }

    /// The installed app this installer is for, if any.
    public static func installedApp(for fileName: String, apps: Set<String>, original: Set<String>) -> String? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard installerExtensions.contains(ext) else { return nil }
        // Up to the first digit, then without the usual installer words.
        var stem = (fileName as NSString).deletingPathExtension
        if let digit = stem.firstIndex(where: { $0.isNumber }) { stem = String(stem[..<digit]) }
        var key = stem.lowercased()
        for word in ["installer", "install", "setup", "universal", "arm64", "x64", "intel", "macos", "osx", "mac", "-", "_", "."] {
            key = key.replacingOccurrences(of: word, with: " ")
        }
        key = key.filter { $0.isLetter }
        guard key.count >= 4, apps.contains(key) else { return nil }
        return original.first { normalizedAppName($0) == key }.map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
    }

    /// Names of apps in /Applications and ~/Applications (top level only; quick).
    public static func installedApps(home: URL = AppPaths.home) -> Set<String> {
        var names = Set<String>()
        for dir in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
            let children = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for child in children where child.hasSuffix(".app") { names.insert(String(child.dropLast(4))) }
        }
        return names
    }
}
