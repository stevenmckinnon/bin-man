import Foundation

extension CleanupCategory {
    /// The street, in order, for the current user, with the default settings.
    public static var all: [CleanupCategory] {
        catalog(home: AppPaths.home)
    }

    public static let droppedID = "dropped"
    public static let droppedSourceID = "dropped.home"

    /// Where things dragged onto Bin Man, or put out from head office's card, go when no bin looks in
    /// their folder. Never scanned and never one of the street's bins (its bags are the extras pile
    /// at the right end, see `StreetKerb`): it exists so each has a bin to be collected from, checked
    /// and put back like anything else. Its one source is the home folder, so `PathPolicy` and
    /// the collector's "is it still inside its folder" check both still apply.
    public static func dropped(home: URL) -> CleanupCategory {
        CleanupCategory(
            id: droppedID, name: "Extras", shortName: "Extras",
            detail: "Things you dropped on Bin Man, or put out from head office's list, that no bin on the street looks after.",
            quip: Voice.Quip.dropped, symbol: "hand.point.down", safety: .review,
            sources: [CleanupSource(id: droppedSourceID, name: "Extras", root: home, strategy: .handPicked)])
    }

    /// Where an uninstall's things sit on the kerb. Never scanned, never on the street (its
    /// bags go in a crate of their own). Its items are checked by `AppBundlePolicy` and
    /// `LeftoverPolicy`, never by this bin's folder.
    public static func uninstall(home: URL) -> CleanupCategory {
        CleanupCategory(
            id: KerbStore.uninstallBinID, name: "Uninstalled apps", shortName: "Uninstall",
            detail: "Apps you dropped on Bin Man to uninstall, and what went with them.",
            quip: Voice.Quip.dropped, symbol: "shippingbox", safety: .review,
            sources: [CleanupSource(id: KerbStore.uninstallLeftoverSource, name: "Uninstalled apps", root: home, strategy: .handPicked)])
    }

    /// The bins on the street and in scans: the catalog without the ones switched off.
    public static func street(home: URL, scan: ScanSettings = ScanSettings()) -> [CleanupCategory] {
        catalog(home: home, scan: scan).filter { scan.isEnabled($0.id) }
    }

    /// Every bin a kerb item can belong to: the whole catalog (switched off or not, so turning a bin
    /// off never quietly drops what was already put out) and the dropped-on-me bin.
    public static func kerbBins(home: URL, scan: ScanSettings = ScanSettings()) -> [CleanupCategory] {
        catalog(home: home, scan: scan) + [dropped(home: home), uninstall(home: home)]
    }

    public static let projectsID = "projects"

    /// The "Old projects" bin's sources: one per project folder searched (see `ProjectFinder.roots`).
    /// Ids are the folder's path, so a kerb item stays tied to its folder across launches.
    public static func projectSources(home: URL, scan: ScanSettings) -> [CleanupSource] {
        let homePath = PathPolicy.realPath(home.path) ?? home.path
        return ProjectFinder.roots(home: home, extra: scan.projectFolders, policy: PathPolicy(home: home)).map { root in
            let shown = root.path.hasPrefix(homePath + "/") ? "~/" + root.path.dropFirst(homePath.count + 1) : root.path
            return CleanupSource(id: "projects:" + root.path, name: shown, root: root,
                                 strategy: .oldProjects(olderThanDays: scan.projectsAgeDays))
        }
    }

    public static let movedOutID = "leftovers"

    /// The "Moved out" bin's sources: one per place in ~/Library it looks in.
    static func movedOutSources(home: URL) -> [CleanupSource] {
        MovedOutRules.places.map { place in
            CleanupSource(id: "leftovers." + place.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"),
                          name: place.rawValue, root: home.appendingPathComponent("Library/" + place.rawValue, isDirectory: true),
                          strategy: .movedOut(place))
        }
    }

    /// The eleven bins on the street. Every path is relative to `home` so tests can point it at a fake one.
    ///
    /// Package cache locations are the tools' own macOS defaults (checked against each tool's docs);
    /// anyone who has moved theirs simply gets an empty source, never a wrong one.
    public static func catalog(home: URL, scan: ScanSettings = ScanSettings()) -> [CleanupCategory] {
        func p(_ path: String) -> URL { home.appendingPathComponent(path, isDirectory: true) }
        func source(_ id: String, _ name: String, _ path: String, _ strategy: CleanupSource.Strategy = .children,
                    excluding prefixes: [String] = []) -> CleanupSource {
            CleanupSource(id: id, name: name, root: p(path), strategy: strategy, excludedPrefixes: prefixes)
        }

        let oldDownloads = CleanupSource.Strategy.childrenOlderThan(days: scan.downloadsAgeDays)
        let bigOld = CleanupSource.Strategy.largeOldFiles(minBytes: scan.bigFileMinBytes, olderThanDays: scan.bigFileAgeDays)

        return [
            CleanupCategory(
                id: "caches", name: "App caches", shortName: "Caches",
                detail: "Temporary files apps keep to speed things up. They rebuild these when needed.",
                quip: Voice.Quip.caches, symbol: "shippingbox", safety: .safe,
                sources: [
                    // macOS's own caches and iCloud's are left alone. Children that another source
                    // owns (Homebrew, pip, Yarn…) are skipped by the scanner so nothing is counted twice.
                    source("caches.library", "App caches", "Library/Caches", excluding: ["com.apple.", "CloudKit"]),
                ]
            ),
            CleanupCategory(
                id: "logs", name: "Logs", shortName: "Logs",
                detail: "Old diagnostic logs from apps. Useful only when debugging a crash.",
                quip: Voice.Quip.logs, symbol: "doc.text", safety: .safe,
                sources: [source("logs.library", "Logs", "Library/Logs")]
            ),
            CleanupCategory(
                id: "xcode", name: "Xcode", shortName: "Xcode",
                detail: "Build products, device debug symbols and simulator caches. Xcode rebuilds or re-downloads them when needed.",
                quip: Voice.Quip.xcode, symbol: "hammer", safety: .safe,
                sources: [
                    source("xcode.deriveddata", "DerivedData", "Library/Developer/Xcode/DerivedData"),
                    source("xcode.ios-devicesupport", "iOS Device Support", "Library/Developer/Xcode/iOS DeviceSupport"),
                    source("xcode.watchos-devicesupport", "watchOS Device Support", "Library/Developer/Xcode/watchOS DeviceSupport"),
                    source("xcode.tvos-devicesupport", "tvOS Device Support", "Library/Developer/Xcode/tvOS DeviceSupport"),
                    source("xcode.visionos-devicesupport", "visionOS Device Support", "Library/Developer/Xcode/visionOS DeviceSupport"),
                    source("xcode.simulator-caches", "Simulator caches", "Library/Developer/CoreSimulator/Caches"),
                ]
            ),
            CleanupCategory(
                id: "packages", name: "Package caches", shortName: "Packages",
                detail: "Packages your developer tools have already downloaded once. They fetch them again on the next install.",
                quip: Voice.Quip.packages, symbol: "cube", safety: .safe,
                sources: [
                    // Each cache is one item: thousands of hashed folders mean nothing to a person.
                    source("packages.npm", "npm", ".npm/_cacache", .wholeFolder),
                    source("packages.pnpm", "pnpm store", "Library/pnpm/store", .wholeFolder),
                    source("packages.yarn", "Yarn", "Library/Caches/Yarn", .wholeFolder),
                    source("packages.yarn-berry", "Yarn (Berry)", ".yarn/berry/cache", .wholeFolder),
                    source("packages.bun", "Bun", ".bun/install/cache", .wholeFolder),
                    source("packages.gradle", "Gradle", ".gradle/caches", .wholeFolder),
                    source("packages.cargo", "Cargo", ".cargo/registry/cache", .wholeFolder),
                    source("packages.pip", "pip", "Library/Caches/pip", .wholeFolder),
                    source("packages.cocoapods", "CocoaPods", "Library/Caches/CocoaPods", .wholeFolder),
                    source("packages.homebrew", "Homebrew", "Library/Caches/Homebrew", .wholeFolder),
                ]
            ),
            CleanupCategory(
                id: AITools.binID, name: "AI tools", shortName: "AI tools",
                detail: "Claude Code builds it has stopped using, and the caches VS Code, Cursor, Windsurf and Claude keep. They're downloaded or made again when needed.",
                quip: Voice.Quip.aiTools, symbol: "sparkles", safety: .safe,
                sources: AITools.sources(home: home)
            ),
            CleanupCategory(
                id: projectsID, name: "Old projects", shortName: "Projects",
                detail: "Build and dependency folders in projects you haven't worked on for \(ScanSettings.ageWords(scan.projectsAgeDays)). Each one sits beside the file that makes it again.",
                quip: Voice.Quip.projects, symbol: "folder.badge.gearshape", safety: .review,
                sources: projectSources(home: home, scan: scan)
            ),
            CleanupCategory(
                id: movedOutID, name: "Moved out", shortName: "Moved out",
                detail: "What apps that aren't installed any more left in your Library. Anything that might still be in use isn't listed.",
                quip: Voice.Quip.movedOut, symbol: "shippingbox.and.arrow.backward", safety: .review,
                sources: movedOutSources(home: home)
            ),
            CleanupCategory(
                id: "downloads", name: "Old downloads", shortName: "Downloads",
                detail: "Things in Downloads you haven't touched in \(ScanSettings.ageWords(scan.downloadsAgeDays)). Installers, zips, forgotten PDFs.",
                quip: Voice.Quip.downloads, symbol: "arrow.down.circle", safety: .review,
                sources: [source("downloads.old", "Downloads", "Downloads", oldDownloads)]
            ),
            CleanupCategory(
                id: "bigfiles", name: "Big old files", shortName: "Big files",
                detail: "Files over \(scan.bigFileMinBytes.bytesString) you haven't changed in \(ScanSettings.ageWords(scan.bigFileAgeDays)), in Movies, Documents and Desktop. And downloaded AI models that size, however new: downloading one again takes a while.",
                quip: Voice.Quip.bigFiles, symbol: "externaldrive", safety: .review,
                sources: [
                    source("bigfiles.movies", "Movies", "Movies", bigOld),
                    source("bigfiles.documents", "Documents", "Documents", bigOld),
                    source("bigfiles.desktop", "Desktop", "Desktop", bigOld),
                ] + ModelCaches.sources(home: home, minBytes: scan.bigFileMinBytes)
            ),
            CleanupCategory(
                id: "backups", name: "Backups and archives", shortName: "Backups",
                detail: "Archived app builds, iPhone or iPad backups, and the update files downloaded for them. Keep any you might still need.",
                quip: Voice.Quip.backups, symbol: "archivebox", safety: .review,
                sources: [
                    source("backups.xcode-archives", "Xcode Archives", "Library/Developer/Xcode/Archives"),
                    source("backups.ios", "iPhone and iPad backups", "Library/Application Support/MobileSync/Backup"),
                    // Update files Finder downloaded to update or restore a device. It fetches them again.
                    source("backups.updates.iphone", "iPhone update files", "Library/iTunes/iPhone Software Updates"),
                    source("backups.updates.ipad", "iPad update files", "Library/iTunes/iPad Software Updates"),
                    source("backups.updates.ipod", "iPod update files", "Library/iTunes/iPod Software Updates"),
                ]
            ),
            CleanupCategory(
                id: "trash", name: "Trash", shortName: "Trash",
                detail: "Already in the bin. Emptying it deletes these for good.",
                quip: Voice.Quip.trash, symbol: "trash", safety: .caution,
                sources: [source("trash.user", "Trash", ".Trash")],
                isTrash: true
            ),
        ]
    }
}
