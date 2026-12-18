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
        /// Why it didn't go, with a fixed code and the underlying error. Nil when it went.
        public var problem: CollectProblem? = nil
        /// For an app: what it said about itself when it was checked, right before it went. Its
        /// leftovers' containers are matched against this, never against what the kerb recorded.
        public var app: AppBundleInfo? = nil
    }

    public let policy: PathPolicy
    /// The one permission outside home: whole apps in an Applications folder. Nil: no app is
    /// ever moved.
    public let apps: AppBundlePolicy?
    /// What's running, so an app that's open again isn't pulled out from under itself.
    public let running: any RunningAppProbe
    /// Asked about every "Moved out" thing right before it goes. Nil: none of them is ever moved.
    public let movedOut: MovedOutGuard?
    private let trasher: any Trasher
    private let remover: any PermanentRemover
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "collector")

    public init(policy: PathPolicy = PathPolicy(), trasher: any Trasher = SystemTrasher(),
                remover: any PermanentRemover = SystemRemover(), apps: AppBundlePolicy? = nil,
                running: any RunningAppProbe = ProcessTableProbe(), movedOut: MovedOutGuard? = nil) {
        self.policy = policy
        self.trasher = trasher
        self.remover = remover
        self.apps = apps
        self.running = running
        self.movedOut = movedOut
    }

    // MARK: Uninstalling

    /// Moves an approved app to the Trash: its own entry, separate from everything else here.
    /// Immediately before the move, the app is checked again by `AppBundlePolicy.revalidate`
    /// (the same app, in the same place, identity unchanged, still allowed) and must not be
    /// running. Nothing is ever force-quit here.
    public func trashApp(_ approved: ApprovedApp) -> Outcome { trashAppReport(approved).outcome }

    public func trashAppReport(_ approved: ApprovedApp) -> Report {
        let item = ScanItem(url: URL(fileURLWithPath: approved.path), bytes: 0, modified: nil, sourceID: KerbStore.uninstallAppSource)
        var report: Report
        if let apps {
            switch apps.revalidate(approved) {
            case .failure(let refusal):
                let code: CollectProblem.Code = switch refusal {
                case .gone: .gone
                case .changed: .changed
                case .needsAdmin: .system
                default: .refused
                }
                report = Report(item: item, outcome: .refused(refusal.reason), problem: CollectProblem(code: code, message: refusal.reason))
            case .success(let info):
                if !running.processes(inside: info.path).isEmpty {
                    let why = "It's open. Quit it, then collect again."
                    report = Report(item: item, outcome: .refused(why), problem: CollectProblem(code: .running, message: why))
                } else {
                    report = attempt(info.url, item: item)
                    report.app = info
                }
            }
        } else {
            let why = "Bin Man can't move apps from here."
            report = Report(item: item, outcome: .refused(why), problem: CollectProblem(code: .refused, message: why))
        }
        log(name: (approved.path as NSString).lastPathComponent, report)
        return report
    }

    /// Moves one of an uninstalled app's leftovers to the Trash, checked by `LeftoverPolicy`
    /// against the app's recorded owners. Not a link, and still resolving to itself.
    public func trashLeftover(_ url: URL, owners: [String]) -> Outcome { trashLeftoverReport(url, owners: owners).outcome }

    public func trashLeftoverReport(_ url: URL, owners: [String]) -> Report {
        let item = ScanItem(url: url, bytes: 0, modified: nil, sourceID: KerbStore.uninstallLeftoverSource)
        var report: Report
        if KerbStore.isSymlink(url.path) {
            let why = "It's a link, not the real thing."
            report = Report(item: item, outcome: .refused(why), problem: CollectProblem(code: .refused, message: why))
        } else {
            switch LeftoverPolicy.mayBin(url, owners: owners, policy: policy) {
            case .denied(let why):
                report = Report(item: item, outcome: .refused(why), problem: refusalProblem(why, url))
            case .allowed(let resolved):
                if !PathPolicy.samePath(resolved.path, url.standardizedFileURL.path) {
                    let why = "It's moved since it went on the kerb."
                    report = Report(item: item, outcome: .refused(why), problem: CollectProblem(code: .changed, message: why))
                } else if let hold = hold(resolved) {
                    report = Report(item: item, outcome: .refused(hold.explanation), problem: .hold(hold))
                } else {
                    report = attempt(resolved, item: item)
                }
            }
        }
        log(name: url.lastPathComponent, report)
        return report
    }

    /// Moves each item to the Trash. Refuses anything from the Trash bin: that has its own,
    /// explicit path below.
    public func moveToTrash(_ targets: [Target]) -> [Report] {
        // What's installed now, worked out once per collection and only when it's needed.
        var installed: AppLeftovers.Installed?
        return targets.map { target in
            var report: Report
            if target.bin.isTrash {
                report = Report(item: target.item, outcome: .refused("It's already in the Trash."),
                                problem: CollectProblem(code: .refused, message: "It's already in the Trash."))
            } else {
                switch check(target) {
                case .denied(let reason):
                    report = Report(item: target.item, outcome: .refused(reason), problem: refusalProblem(reason, target.item.url))
                case .allowed(let url):
                    if let hold = hold(url) {
                        report = Report(item: target.item, outcome: .refused(hold.explanation), problem: .hold(hold))
                    } else if let problem = movedOutProblem(target, at: url, installed: &installed) {
                        report = Report(item: target.item, outcome: .refused(problem.message), problem: problem)
                    } else if let problem = aiToolsProblem(target, at: url) {
                        report = Report(item: target.item, outcome: .refused(problem.message), problem: problem)
                    } else {
                        report = attempt(url, item: target.item)
                    }
                }
            }
            log(name: target.item.name, report)
            return report
        }
    }

    /// For a "Moved out" thing: why it stays, when its app may be back or it can't be told. Nil for
    /// anything else, and for what's still nobody's.
    func movedOutProblem(_ target: Target, at url: URL, installed: inout AppLeftovers.Installed?) -> CollectProblem? {
        guard let source = target.bin.source(id: target.item.sourceID), case .movedOut = source.strategy else { return nil }
        guard let movedOut else {
            return CollectProblem(code: .refused, message: "Bin Man can't check what's installed just now.")
        }
        let index = installed ?? movedOut.world.index()
        installed = index
        return movedOut.problem(with: url, installed: index, policy: policy)
    }

    /// For an AI tool's thing: why it stays, looked at now. A Claude Code build that has become the
    /// one in use, or that a session has started on since it went out, isn't pulled from under it.
    func aiToolsProblem(_ target: Target, at url: URL) -> CollectProblem? {
        guard let source = target.bin.source(id: target.item.sourceID), case .aiTools(let kind) = source.strategy,
              let root = PathPolicy.realPath(source.root.path),
              let problem = AITools.problem(url.path, root: root, kind: kind, running: running) else { return nil }
        return CollectProblem(code: problem == .running ? .running : .refused, message: problem.message)
    }

    /// What `moveToTrash` would say about a "Moved out" thing. For the preview probe.
    public func movedOutProblem(_ target: Target) -> CollectProblem? {
        var installed: AppLeftovers.Installed?
        guard case .allowed(let url) = check(target) else { return nil }
        return movedOutProblem(target, at: url, installed: &installed)
    }

    /// What this user can't move, and, looked at now rather than when it went out, anything with
    /// something private inside.
    private func hold(_ url: URL) -> HoldReason? {
        policy.hold(url) ?? BulkSizer.hold(inside: url.path, policy: policy)
    }

    /// One trash call, with the error classified when it throws.
    private func attempt(_ url: URL, item: ScanItem) -> Report {
        do {
            return Report(item: item, outcome: .trashed(to: try trasher.trash(url)))
        } catch {
            let problem = CollectProblem.from(error: error, path: url.path, facts: policy.moveFacts)
            return Report(item: item, outcome: .failed(problem.message), problem: problem)
        }
    }

    /// A refusal's code, from what was refused.
    private func refusalProblem(_ reason: String, _ url: URL) -> CollectProblem {
        if !somethingExists(atPath: url.path) || reason == "It isn't there." { return CollectProblem(code: .gone, message: "It isn't there any more.") }
        if reason.contains("moved since") { return CollectProblem(code: .changed, message: reason) }
        return CollectProblem(code: .refused, message: reason)
    }

    /// Deletes items for good. Only things in the Trash bin, inside the Trash folder, are accepted.
    /// The caller must have had the user confirm this specifically.
    public func deleteFromTrash(_ targets: [Target]) -> [Report] {
        // (Emptying the skip: the Trash's own items, logged the old way.)
        targets.map { target in
            let outcome: Outcome
            if !target.bin.isTrash {
                outcome = .refused("Only things already in the Trash can be deleted for good.")
            } else {
                switch check(target) {
                case .denied(let reason): outcome = .refused(reason)
                case .allowed(let url):
                    if let hold = BulkSizer.hold(inside: url.path, policy: policy) {
                        outcome = .refused(hold.explanation)
                    } else {
                        do { try remover.remove(url); outcome = .deleted } catch { outcome = .failed(error.localizedDescription) }
                    }
                }
            }
            log(target, outcome)
            return Report(item: target.item, outcome: outcome)
        }
    }

    /// The item must be allowed by policy, must not be a link, and must sit inside the source
    /// it was found in (or be that source's folder, for sources that bin the whole folder).
    public func check(_ target: Target) -> PathPolicy.Verdict {
        let item = target.item
        guard let source = target.bin.source(id: item.sourceID) else {
            return .denied("It doesn't belong to any of this bin's folders.")
        }
        // A link would be trashed instead of what it points at, or vice versa; neither is what was ticked.
        if let values = try? item.url.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            return .denied("It's a link, not the real thing.")
        }
        let verdict = source.mayBin(item.url, policy: policy)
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
        var isWholeFolder = source.strategy == .wholeFolder && path == root
        // A model is whole or nothing.
        if case .models(let kind, _) = source.strategy {
            guard kind.isWhole(path, root: root) else { return .denied("It isn't a whole model.") }
            isWholeFolder = true
        }
        // An AI tool's thing is one of the few it names, nothing beside them.
        if case .aiTools(let kind) = source.strategy, !kind.isOne(path, root: root) {
            return .denied("It isn't one of the things Bin Man takes from there.")
        }
        // A removed app's thing sits directly in its place.
        if case .movedOut = source.strategy, !PathPolicy.samePath((path as NSString).deletingLastPathComponent, root) {
            return .denied("It isn't something a removed app left.")
        }
        guard inside || isWholeFolder else {
            return .denied("It isn't inside \(source.name) any more.")
        }
        return verdict
    }

    private func log(_ target: Target, _ outcome: Outcome) { log(name: target.item.name, outcome) }

    /// Retrievable afterwards for support (`log show --predicate 'subsystem == "uk.co.stevenmckinnon.binman"
    /// AND category == "collector"'`): the fixed reason code and the error's domain and number are
    /// public and logged at levels that are kept; the name stays private.
    private func log(name: String, _ report: Report) {
        guard let problem = report.problem else { log(name: name, report.outcome); return }
        let domain = problem.errorDomain ?? "-", code = problem.errorCode ?? 0
        let under = problem.underlyingDomain ?? "-", underCode = problem.underlyingCode ?? 0
        if case .failed = report.outcome {
            Self.log.error("Collection failed [\(problem.code.rawValue, privacy: .public)] \(domain, privacy: .public) \(code, privacy: .public) underlying \(under, privacy: .public) \(underCode, privacy: .public): \(name, privacy: .private)")
        } else {
            Self.log.notice("Collection refused [\(problem.code.rawValue, privacy: .public)]: \(name, privacy: .private)")
        }
    }

    private func log(name: String, _ outcome: Outcome) {
        switch outcome {
        case .trashed: Self.log.info("Trashed \(name, privacy: .private)")
        case .deleted: Self.log.info("Deleted from Trash \(name, privacy: .private)")
        case .refused(let why): Self.log.notice("Refused \(name, privacy: .private): \(why, privacy: .private)")
        case .failed(let why): Self.log.error("Failed \(name, privacy: .private): \(why, privacy: .private)")
        }
    }
}
