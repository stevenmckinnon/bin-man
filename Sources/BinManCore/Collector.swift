import Foundation
import os

/// Moves things to the Trash. Abstracted so tests can use a fake that never goes near the real one.
public protocol Trasher: Sendable {
    /// Moves the item to the Trash and returns where it ended up, if known.
    func trash(_ url: URL) throws -> URL?
}

/// Deletes things for good. Only ever used on items that are already in the Trash.
public protocol PermanentRemover: Sendable {
    func remove(_ url: URL) throws
}

public struct SystemTrasher: Trasher {
    public init() {}
    public func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }
}

public struct SystemRemover: PermanentRemover {
    public init() {}
    public func remove(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }
}

/// The only code that deletes anything. Every item is re-checked against `PathPolicy` and its own
/// source folder right before it's touched, whatever the caller thinks it's passing in.
public struct Collector: Sendable {
    public struct Target: Sendable {
        public let item: ScanItem
        public let bin: CleanupCategory
        public init(item: ScanItem, bin: CleanupCategory) {
            self.item = item
            self.bin = bin
        }
    }

    public enum Outcome: Sendable, Equatable {
        /// Moved to the Trash; carries where it landed when the system says.
        case trashed(to: URL?)
        /// Deleted for good (only for things that were already in the Trash).
        case deleted
        case refused(String)
        case failed(String)

        public var succeeded: Bool {
            switch self {
            case .trashed, .deleted: true
            case .refused, .failed: false
            }
        }
    }

    public struct Report: Sendable {
        public let item: ScanItem
        public let outcome: Outcome
    }

    public let policy: PathPolicy
    /// The one permission outside home: whole apps in an Applications folder. Nil: no app is
    /// ever moved.
    public let apps: AppBundlePolicy?
    /// What's running, so an app that's open again isn't pulled out from under itself.
    public let running: any RunningAppProbe
    private let trasher: any Trasher
    private let remover: any PermanentRemover
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "collector")

    public init(policy: PathPolicy = PathPolicy(), trasher: any Trasher = SystemTrasher(),
                remover: any PermanentRemover = SystemRemover(), apps: AppBundlePolicy? = nil,
                running: any RunningAppProbe = ProcessTableProbe()) {
        self.policy = policy
        self.trasher = trasher
        self.remover = remover
        self.apps = apps
        self.running = running
    }

    // MARK: Uninstalling

    /// Moves an approved app to the Trash: its own entry, separate from everything else here.
    /// Immediately before the move, the app is checked again by `AppBundlePolicy.revalidate`
    /// (the same app, in the same place, identity unchanged, still allowed) and must not be
    /// running. Nothing is ever force-quit here.
    public func trashApp(_ approved: ApprovedApp) -> Outcome {
        let outcome: Outcome
        if let apps {
            switch apps.revalidate(approved) {
            case .failure(let refusal):
                outcome = .refused(refusal.reason)
            case .success(let info):
                if !running.processes(inside: info.path).isEmpty {
                    outcome = .refused("It's open. Quit it, then collect again.")
                } else {
                    do { outcome = .trashed(to: try trasher.trash(info.url)) } catch { outcome = .failed(error.localizedDescription) }
                }
            }
        } else {
            outcome = .refused("Bin Man can't move apps from here.")
        }
        log(name: (approved.path as NSString).lastPathComponent, outcome)
        return outcome
    }

    /// Moves one of an uninstalled app's leftovers to the Trash, checked by `LeftoverPolicy`
    /// against the app's recorded owners. Not a link, and still resolving to itself.
    public func trashLeftover(_ url: URL, owners: [String]) -> Outcome {
        let outcome: Outcome
        if KerbStore.isSymlink(url.path) {
            outcome = .refused("It's a link, not the real thing.")
        } else {
            switch LeftoverPolicy.mayBin(url, owners: owners, policy: policy) {
            case .denied(let why):
                outcome = .refused(why)
            case .allowed(let resolved):
                if !PathPolicy.samePath(resolved.path, url.standardizedFileURL.path) {
                    outcome = .refused("It's moved since it went on the kerb.")
                } else {
                    do { outcome = .trashed(to: try trasher.trash(resolved)) } catch { outcome = .failed(error.localizedDescription) }
                }
            }
        }
        log(name: url.lastPathComponent, outcome)
        return outcome
    }

    /// Moves each item to the Trash. Refuses anything from the Trash bin: that has its own,
    /// explicit path below.
    public func moveToTrash(_ targets: [Target]) -> [Report] {
        targets.map { target in
            let outcome: Outcome
            if target.bin.isTrash {
                outcome = .refused("It's already in the Trash.")
            } else {
                switch check(target) {
                case .denied(let reason): outcome = .refused(reason)
                case .allowed(let url):
                    do { outcome = .trashed(to: try trasher.trash(url)) } catch { outcome = .failed(error.localizedDescription) }
                }
            }
            log(target, outcome)
            return Report(item: target.item, outcome: outcome)
        }
    }

    /// Deletes items for good. Only things in the Trash bin, inside the Trash folder, are accepted.
    /// The caller must have had the user confirm this specifically.
    public func deleteFromTrash(_ targets: [Target]) -> [Report] {
        targets.map { target in
            let outcome: Outcome
            if !target.bin.isTrash {
                outcome = .refused("Only things already in the Trash can be deleted for good.")
            } else {
                switch check(target) {
                case .denied(let reason): outcome = .refused(reason)
                case .allowed(let url):
                    do { try remover.remove(url); outcome = .deleted } catch { outcome = .failed(error.localizedDescription) }
                }
            }
            log(target, outcome)
            return Report(item: target.item, outcome: outcome)
        }
    }

    /// The item must be allowed by policy, must not be a link, and must sit inside the source
    /// it was found in (or be that source's folder, for sources that bin the whole folder).
    func check(_ target: Target) -> PathPolicy.Verdict {
        let item = target.item
        guard let source = target.bin.source(id: item.sourceID) else {
            return .denied("It doesn't belong to any of this bin's folders.")
        }
        // A link would be trashed instead of what it points at, or vice versa; neither is what was ticked.
        if let values = try? item.url.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            return .denied("It's a link, not the real thing.")
        }
        let verdict = policy.mayBin(item.url)
        guard case .allowed(let resolved) = verdict else { return verdict }
        // The path must still lead straight to the thing that was put out. If it now resolves
        // somewhere else, a folder on the way was swapped for a link after it went on the kerb.
        guard PathPolicy.samePath(resolved.path, item.url.standardizedFileURL.path) else {
            return .denied("It's moved since it went on the kerb.")
        }
        guard let root = PathPolicy.realPath(source.root.path) else {
            return .denied("Its folder isn't there any more.")
        }
        let path = resolved.path
        let inside = path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        let isWholeFolder = source.strategy == .wholeFolder && path == root
        guard inside || isWholeFolder else {
            return .denied("It isn't inside \(source.name) any more.")
        }
        return verdict
    }

    private func log(_ target: Target, _ outcome: Outcome) { log(name: target.item.name, outcome) }

    private func log(name: String, _ outcome: Outcome) {
        switch outcome {
        case .trashed: Self.log.info("Trashed \(name, privacy: .private)")
        case .deleted: Self.log.info("Deleted from Trash \(name, privacy: .private)")
        case .refused(let why): Self.log.notice("Refused \(name, privacy: .private): \(why, privacy: .private)")
        case .failed(let why): Self.log.error("Failed \(name, privacy: .private): \(why, privacy: .private)")
        }
    }
}
