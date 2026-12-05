import Foundation

/// Collection: takes what's on the kerb to the Trash through `Collector`, and writes up the haul.
///
/// Split in three so the app can do the slow part off the main actor and still use exactly the
/// code the tests use: `KerbStore.validate`, then `run` (touches the disk), then `apply`.
/// `collect` does all three in one go.
public struct Lorry: Sendable {
    public struct Failure: Sendable, Equatable {
        public let item: KerbItem
        public let reason: String
        /// The fixed code and the underlying error.
        public let problem: CollectProblem

        public init(item: KerbItem, reason: String, problem: CollectProblem? = nil) {
            self.item = item
            self.reason = reason
            self.problem = problem ?? CollectProblem(code: .refused, message: reason)
        }

        public init(item: KerbItem, problem: CollectProblem) {
            self.init(item: item, reason: problem.message, problem: problem)
        }
    }

    /// What one trip did.
    public struct Trip: Sendable {
        /// Nil when nothing was collected.
        public let haul: Haul?
        public let collected: [KerbItem]
        /// Still on the kerb.
        public let failed: [Failure]
        public var collectedBytes: Int64 { collected.reduce(0) { $0 + $1.bytes } }

        public init(haul: Haul?, collected: [KerbItem], failed: [Failure]) {
            self.haul = haul
            self.collected = collected
            self.failed = failed
        }
    }

    public struct Summary: Sendable {
        public let trip: Trip
        /// Taken off the kerb by validation before the lorry set off.
        public let dropped: [KerbDrop]

        public init(trip: Trip, dropped: [KerbDrop]) {
            self.trip = trip
            self.dropped = dropped
        }

        public var haul: Haul? { trip.haul }
        public var collected: [KerbItem] { trip.collected }
        public var failed: [Failure] { trip.failed }
    }

    public let collector: Collector
    public let bins: [CleanupCategory]

    public init(collector: Collector, bins: [CleanupCategory]) {
        self.collector = collector
        self.bins = bins
    }

    /// Moves each item to the Trash. Touches the disk; nothing else changes.
    ///
    /// Uninstall groups go first, each through its own entry: the app (`Collector.trashApp`),
    /// then, only if the app went, its leftovers (`Collector.trashLeftover`). An app that's open
    /// again or has changed stays on the kerb with the reason, and so does everything of its
    /// group, so nobody is left with an installed app whose settings were binned. A whole container
    /// or group container goes only when the app itself says it's its own (as it was checked just
    /// before it went; as it is in the Trash, when it went on an earlier trip in `earlier`; or as
    /// it is, for a leftovers-only tidy), and no other installed app uses the group; the owners
    /// recorded on the kerb only narrow that. Can't tell: it stays, and says what to do.
    public func run(_ items: [KerbItem], trigger: Haul.Trigger, now: Date = Date(), earlier: [Haul] = []) -> Trip {
        var targets: [Collector.Target] = []
        var failed: [Failure] = []
        var collected: [KerbItem] = []
        var haulItems: [Haul.Item] = []
        let uninstalls = items.filter { $0.uninstall != nil }
        var appGone: [String: Bool] = [:]
        // Whose containers a group may take, worked out from the app itself: as it was checked
        // right before it went; as it is in the Trash, if it went on an earlier trip; or, for a
        // leftovers-only tidy, as it is now. What the kerb recorded only narrows this: a record on
        // disk is not authority.
        var appInfo: [String: AppBundleInfo] = [:]
        var underivable = Set<String>()
        func appNow(_ tag: UninstallTag) -> AppBundleInfo? {
            if let found = appInfo[tag.group] { return found }
            guard !underivable.contains(tag.group), let found = tag.isLeftoversOnly ? installedApp(tag) : trashedApp(tag, earlier: earlier) else {
                underivable.insert(tag.group)
                return nil
            }
            appInfo[tag.group] = found
            return found
        }
        // What the apps still installed claim (their ids, their parts' ids, and, only if a group
        // container is going, their groups), looked up once and only when a container is going.
        var installedApps: [InstalledApp]?
        var idClaims: [(app: InstalledApp, ids: Set<String>)]?
        var groupClaims: [(app: InstalledApp, groups: Set<String>)]?
        func apps() -> [InstalledApp] {
            if let installedApps { return installedApps }
            let roots = (collector.apps?.roots ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
            let found = AppLeftovers.installed(appFolders: UninstallPlanner.appFolders(roots: roots), commandFolders: []).apps
            installedApps = found
            return found
        }
        func claimedByAnother(_ owner: String, group: Bool, besides appPath: String?) -> Bool {
            func other(_ app: InstalledApp) -> Bool { appPath.map { !PathPolicy.samePath($0, app.path) } ?? true }
            if group {
                if groupClaims == nil { groupClaims = UninstallPlanner.groupClaims(of: apps(), signing: collector.apps?.signing ?? NoSigningReader()) }
                return groupClaims?.contains { other($0.app) && $0.groups.contains(owner) } == true
            }
            if idClaims == nil { idClaims = UninstallPlanner.idClaims(of: apps()) }
            return idClaims?.contains { other($0.app) && $0.ids.contains(owner) } == true
        }
        for item in uninstalls where item.uninstall?.role == .app {
            guard let tag = item.uninstall, let approved = tag.approved else { continue }
            let report = collector.trashAppReport(approved)
            switch report.outcome {
            case .trashed(let to):
                appGone[tag.group] = true
                if let info = report.app { appInfo[tag.group] = info }
                collected.append(item)
                haulItems.append(Haul.Item(originalPath: item.path, bytes: item.bytes, trashPath: to?.path, binID: item.binID,
                                           uninstall: Haul.Uninstall(tag)))
            case .deleted:
                appGone[tag.group] = true
                if let info = report.app { appInfo[tag.group] = info }
                collected.append(item)
            case .refused(let why), .failed(let why):
                appGone[tag.group] = false
                failed.append(Failure(item: item, reason: why, problem: report.problem))
            }
        }
        for item in uninstalls where item.uninstall?.role == .leftover {
            guard let tag = item.uninstall else { continue }
            // A group whose app isn't on the kerb any more (taken in, or gone) still collects
            // what's left of it; one whose app was refused just now waits for it.
            if appGone[tag.group] == false {
                failed.append(Failure(item: item, problem: CollectProblem(code: .waiting, message: "Waiting for \(tag.app) to go first.")))
                continue
            }
            // The app isn't in this trip, but it's still there (taken back in on its own, put back, or
            // installed again): an uninstall's leftovers don't go without it.
            if !tag.isLeftoversOnly, appGone[tag.group] == nil, let appPath = tag.appPath, somethingExists(atPath: appPath) {
                failed.append(Failure(item: item, problem: CollectProblem(code: .waiting, message: "\(tag.app) is still installed. Its things only go with it.")))
                continue
            }
            // A leftovers-only tidy: the app is still installed, so its files only go while it's closed.
            if tag.isLeftoversOnly, let appPath = tag.appPath, !collector.running.processes(inside: appPath).isEmpty {
                failed.append(Failure(item: item, problem: CollectProblem(code: .running, message: "\(tag.app) is open. Quit it, then collect again.")))
                continue
            }
            var owners: [String] = []
            if LeftoverPolicy.isContainer(item.url, policy: collector.policy) {
                guard let app = appNow(tag) else {
                    let message = tag.isLeftoversOnly
                        ? "\(tag.app) isn't the app this went out with, so Bin Man can't check this is its own. Take it back in."
                        : "\(tag.app) isn't in the Trash as it went, so Bin Man can't check this is its own. Take it back in."
                    failed.append(Failure(item: item, problem: CollectProblem(code: .refused, message: message)))
                    continue
                }
                owners = tag.owners.map { $0.lowercased() }.filter { UninstallPlanner.isContainerOwner($0, of: app) }
                // An id or group another installed app claims too isn't this one's to take, whatever
                // was recorded.
                let group = item.url.deletingLastPathComponent().lastPathComponent.lowercased() == "group containers"
                owners = owners.filter { !claimedByAnother($0, group: group, besides: tag.isLeftoversOnly ? tag.appPath : nil) }
            }
            let report = collector.trashLeftoverReport(item.url, owners: owners)
            switch report.outcome {
            case .trashed(let to):
                collected.append(item)
                haulItems.append(Haul.Item(originalPath: item.path, bytes: item.bytes, trashPath: to?.path, binID: item.binID,
                                           uninstall: Haul.Uninstall(tag)))
            case .deleted:
                collected.append(item)
            case .refused(let why), .failed(let why):
                failed.append(Failure(item: item, reason: why, problem: report.problem))
            }
        }
        for item in items where item.uninstall == nil {
            guard let bin = bins.first(where: { $0.id == item.binID }) else {
                failed.append(Failure(item: item, problem: CollectProblem(code: .noBin, message: "It doesn't belong to any bin now.")))
                continue
            }
            let scanItem = ScanItem(url: item.url, bytes: item.bytes, modified: nil, sourceID: item.sourceID)
            targets.append(Collector.Target(item: scanItem, bin: bin))
        }
        let byPath = Dictionary(items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        for report in collector.moveToTrash(targets) {
            guard let item = byPath[report.item.url.path] else { continue }
            switch report.outcome {
            case .trashed(let to):
                collected.append(item)
                haulItems.append(Haul.Item(originalPath: item.path, bytes: item.bytes, trashPath: to?.path, binID: item.binID,
                                           fromProposal: item.isFromProposal ? true : nil))
            case .deleted:
                // moveToTrash never deletes; if it ever did, it's still gone from the kerb.
                collected.append(item)
                haulItems.append(Haul.Item(originalPath: item.path, bytes: item.bytes, trashPath: nil, binID: item.binID,
                                           fromProposal: item.isFromProposal ? true : nil))
            case .refused(let why), .failed(let why):
                failed.append(Failure(item: item, reason: why, problem: report.problem))
            }
        }
        var haul = haulItems.isEmpty ? nil : Haul(date: now, trigger: trigger, items: haulItems)
        // A partly-failed collection keeps what stayed, and why, with the haul.
        if !failed.isEmpty { haul?.failures = failed.map { Haul.Failure(path: $0.item.path, problem: $0.problem) } }
        return Trip(haul: haul, collected: collected, failed: failed)
    }

    /// A leftovers-only tidy's app, read again the way the collector reads apps (`AppBundlePolicy.inspect`:
    /// in an Applications folder, not Apple's, not kept), and only if it's still the one approved.
    private func installedApp(_ tag: UninstallTag) -> AppBundleInfo? {
        guard let apps = collector.apps, let appPath = tag.appPath,
              case .success(let found) = apps.inspect(URL(fileURLWithPath: appPath)), found.info.bundleID == tag.bundleID else { return nil }
        if let approved = tag.approved, !Self.same(found.info, as: approved) { return nil }
        return found.info
    }

    /// An uninstalled app that went on an earlier trip, read where that haul put it in the Trash:
    /// only while it's still there, not through a link, and still exactly the one approved (same
    /// id, same folder: the Trash moves it, it doesn't copy it).
    private func trashedApp(_ tag: UninstallTag, earlier: [Haul]) -> AppBundleInfo? {
        guard let approved = tag.approved, let signing = collector.apps?.signing else { return nil }
        let records = earlier.flatMap(\.items).filter { $0.uninstall?.group == tag.group && $0.uninstall?.role == .app && !$0.restored }
        for record in records {
            guard let trashPath = record.trashPath, PutBack.isInTrash(trashPath),
                  let real = PathPolicy.realPath(trashPath), PathPolicy.samePath(real, trashPath),
                  case .success(let info) = AppBundleReader.read(trashPath, signing: signing), Self.same(info, as: approved),
                  !AppLeftovers.isAppleID(info.bundleID), !info.signing.isApple else { continue }
            return info
        }
        return nil
    }

    private static func same(_ info: AppBundleInfo, as approved: ApprovedApp) -> Bool {
        info.bundleID == approved.bundleID && info.device == approved.device && info.inode == approved.inode
    }

    /// Takes what was collected off the kerb and records the haul. Failed items stay out.
    public static func apply(_ trip: Trip, kerb: inout KerbStore, history: inout HaulHistory) {
        kerb.remove(paths: trip.collected.map(\.path))
        // What stayed keeps its reason until it goes or is taken in.
        for failure in trip.failed { kerb.setProblem(failure.problem, path: failure.item.path) }
        if let haul = trip.haul { history.record(haul) }
    }

    /// Validate, collect, write up. The caller saves both stores afterwards.
    public func collect(kerb: inout KerbStore, history: inout HaulHistory, trigger: Haul.Trigger,
                        now: Date = Date()) -> Summary {
        let dropped = kerb.validate(bins: bins, policy: collector.policy, apps: collector.apps)
        let trip = run(kerb.items, trigger: trigger, now: now, earlier: history.hauls)
        Self.apply(trip, kerb: &kerb, history: &history)
        return Summary(trip: trip, dropped: dropped)
    }
}

// MARK: - Put back

/// Moves files around for put-back. Abstracted so tests never go near the real Trash.
public protocol FileMover: Sendable {
    func itemExists(at url: URL) -> Bool
    /// Must fail rather than replace anything already at `destination`.
    func moveItem(at source: URL, to destination: URL) throws
}

public struct SystemFileMover: FileMover {
    public init() {}
    public func itemExists(at url: URL) -> Bool { somethingExists(atPath: url.path) }
    public func moveItem(at source: URL, to destination: URL) throws {
        // FileManager.moveItem refuses to overwrite, which is what we want.
        try FileManager.default.moveItem(at: source, to: destination)
    }
}

/// Undoes a haul while its things are still in the Trash: each goes back from where the Trash put
/// it to where it came from. Never overwrites: if something's at the original path now, that item
/// is skipped and reported.
public struct PutBack: Sendable {
    public enum Outcome: Sendable, Equatable {
        case restored
        case alreadyBack
        /// Something is at the original path now.
        case occupied
        /// It's not in the Trash any more (emptied, or moved).
        case notInTrash
        /// The Trash never said where it went.
        case noTrashRecord
        /// The folder it came from isn't there any more.
        case folderGone
        case refused(String)
        case failed(String)

        public var succeeded: Bool { self == .restored }

        public var explanation: String {
            switch self {
            case .restored: "Put back."
            case .alreadyBack: "Already put back."
            case .occupied: "Something else is there now, so it was left in the Trash."
            case .notInTrash: "It isn't in the Trash any more."
            case .noTrashRecord: "The Trash didn't say where it went."
            case .folderGone: "The folder it came from isn't there any more."
            case .refused(let why): why
            case .failed(let why): why
            }
        }
    }

    public struct Report: Sendable, Equatable {
        public let item: Haul.Item
        public let outcome: Outcome
    }

    public enum Result: Sendable, Equatable {
        case all
        case some
        case none
    }

    public let policy: PathPolicy
    /// For an uninstalled app: the mirror image of the permission that let it go (back into the
    /// same Applications folder only). Nil: apps aren't put back.
    public let apps: AppBundlePolicy?
    private let mover: any FileMover

    public init(policy: PathPolicy = PathPolicy(), mover: any FileMover = SystemFileMover(), apps: AppBundlePolicy? = nil) {
        self.policy = policy
        self.mover = mover
        self.apps = apps
    }

    /// Can anything in this haul still be put back? (Something not yet restored is still in the
    /// Trash.) Cheap enough to call when the window comes forward.
    public func canPutBack(_ haul: Haul) -> Bool {
        haul.items.contains { item in
            guard !item.restored, let trash = item.trashPath else { return false }
            return mover.itemExists(at: URL(fileURLWithPath: trash))
        }
    }

    /// `group`: only that uninstall's items (the Hauls list puts an uninstall back on its own).
    /// An uninstalled app goes back before its leftovers.
    public func run(_ haul: Haul, group: String? = nil) -> [Report] {
        let chosen = haul.items.filter { group == nil || $0.uninstall?.group == group }
        let ordered = chosen.filter { $0.uninstall?.role == .app } + chosen.filter { $0.uninstall?.role != .app }
        return ordered.map { Report(item: $0, outcome: putBack($0)) }
    }

    /// Marks what came back in the history.
    public static func apply(_ reports: [Report], haulID: UUID, history: inout HaulHistory) {
        let back = Set(reports.filter(\.outcome.succeeded).map(\.item.originalPath))
        history.markRestored(haulID: haulID, originalPaths: back)
    }

    public static func result(of reports: [Report]) -> Result {
        let attempted = reports.filter { $0.outcome != .alreadyBack }
        let restored = attempted.filter(\.outcome.succeeded).count
        if restored == 0 { return .none }
        return restored == attempted.count ? .all : .some
    }

    /// `~/.Trash/…`, or a volume's `/.Trashes/<uid>/…`.
    static func isInTrash(_ path: String) -> Bool {
        let parts = (path as NSString).standardizingPath.split(separator: "/")
        return parts.dropLast().contains { $0 == ".Trash" || $0 == ".Trashes" } && !path.contains("/../")
    }

    private func putBack(_ item: Haul.Item) -> Outcome {
        if item.restored { return .alreadyBack }
        guard let trashPath = item.trashPath else { return .noTrashRecord }
        let source = URL(fileURLWithPath: trashPath)
        let destination = URL(fileURLWithPath: item.originalPath)
        // Only ever out of a Trash, whatever the history file says: a hand-edited record mustn't
        // turn put-back into "move anything anywhere".
        guard Self.isInTrash(trashPath) else { return .refused("The record says it's somewhere other than the Trash.") }
        guard mover.itemExists(at: source) else { return .notInTrash }
        if mover.itemExists(at: destination) { return .occupied }
        let parent = destination.deletingLastPathComponent()
        guard PathPolicy.realPath(parent.path) != nil else { return .folderGone }
        if let uninstall = item.uninstall, uninstall.role == .app {
            // The one way back out of home: an uninstalled app, into the Applications folder it
            // came from, checked by the policy that let it go.
            guard let apps else { return .refused("Bin Man can't put apps back from here.") }
            if let why = apps.mayPutBack(original: item.originalPath, bundleID: uninstall.bundleID, from: trashPath) {
                return .refused(why)
            }
        } else if case .denied(let why) = policy.mayList(parent) {
            // Everything else: only ever back into the home folder, and never into somewhere Bin
            // Man keeps out of, whatever the history file says.
            return .refused(why)
        }
        do {
            try mover.moveItem(at: source, to: destination)
            return .restored
        } catch {
            // Lost a race with something new appearing there: still not overwritten.
            if mover.itemExists(at: source), mover.itemExists(at: destination) { return .occupied }
            return .failed(error.localizedDescription)
        }
    }
}
