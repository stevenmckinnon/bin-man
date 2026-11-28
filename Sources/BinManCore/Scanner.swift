import Foundation
import os

public enum ScanEvent: Sendable {
    case started(binID: String)
    case finished(ScanResult)
}

/// Walks the bins' sources and measures what's in them. Read-only: it never changes anything on disk.
///
/// Bins are scanned at the same time and reported the moment each one is done. Inside a bin, the
/// things to measure are worked through a few at a time. All the blocking file-system work runs on
/// its own dispatch queue, not Swift's cooperative pool, because opening a privacy-protected folder
/// (Downloads, Documents…) can block for as long as macOS's permission prompt stays up, and that
/// mustn't starve the rest of the app.
public struct DiskScanner: Sendable {
    public let bins: [CleanupCategory]
    public let policy: PathPolicy
    /// How many things to measure at once inside one bin.
    public var concurrencyPerBin: Int
    private let now: @Sendable () -> Date
    /// For each source, the lowercased child names another source owns, so they aren't counted twice.
    private let ownedChildren: [String: Set<String>]

    private static let ioQueue = DispatchQueue(label: "local.binman.scanner", qos: .userInitiated, attributes: .concurrent)
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "scanner")

    public init(bins: [CleanupCategory] = CleanupCategory.all, policy: PathPolicy = PathPolicy(),
                concurrencyPerBin: Int = 4, now: @escaping @Sendable () -> Date = { Date() }) {
        self.bins = bins
        self.policy = policy
        self.concurrencyPerBin = max(1, concurrencyPerBin)
        self.now = now
        self.ownedChildren = Self.ownership(bins.flatMap(\.sources))
    }

    /// Every bin, streamed as it's measured. Cancelling the consuming task (or dropping the stream)
    /// stops the walk promptly.
    public func scan() -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    for bin in bins {
                        group.addTask {
                            continuation.yield(.started(binID: bin.id))
                            let result = await scan(bin)
                            if !Task.isCancelled { continuation.yield(.finished(result)) }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One bin. If the task is cancelled the result is partial; callers should drop it.
    public func scan(_ bin: CleanupCategory) async -> ScanResult {
        let flag = CancellationFlag()
        let started = Date()
        return await withTaskCancellationHandler {
            // Sources are listed side by side: one stuck behind a permission prompt (Documents)
            // shouldn't hold up its neighbours (Movies, Desktop).
            let plans = await withTaskGroup(of: (Int, Plan).self) { group in
                for (index, source) in bin.sources.enumerated() {
                    group.addTask { (index, await offload { plan(source, cancel: flag) }) }
                }
                var plans: [(Int, Plan)] = []
                for await plan in group { plans.append(plan) }
                return plans.sorted { $0.0 < $1.0 }.map(\.1)
            }
            var units: [Unit] = []
            var unreadable: [String] = []
            var kept = 0
            for (source, plan) in zip(bin.sources, plans) {
                switch plan {
                case .units(let more): units += more
                case .missing: break
                case .kept: kept += 1
                case .unreadable: unreadable.append(source.id)
                }
            }

            let measured = await measure(units, cancel: flag)
                .filter { $0.bytes > 0 }
                .sorted { $0.bytes > $1.bytes }
            let items = measured.filter { $0.hold == nil }
            let held = measured.filter { $0.hold != nil }

            var note: String?
            if items.isEmpty, held.isEmpty {
                if bin.sources.isEmpty {
                    note = Voice.Projects.noFolders
                } else if bin.sources.contains(where: { if case .oldProjects = $0.strategy { true } else { false } }) {
                    note = !unreadable.isEmpty ? Voice.binNoAccess : kept == bin.sources.count ? Voice.binKept : Voice.Projects.nothingOld
                } else {
                    note = !unreadable.isEmpty ? Voice.binNoAccess : kept == bin.sources.count ? Voice.binKept : Voice.binEmpty
                }
            }
            let elapsed = Date().timeIntervalSince(started)
            Self.log.debug("Scanned \(bin.id, privacy: .public): \(items.count) items in \(elapsed, format: .fixed(precision: 2))s")
            return ScanResult(category: bin, items: items, note: note, unreadableSourceIDs: unreadable, scannedAt: now(), held: held)
        } onCancel: {
            flag.cancel()
        }
    }

    // MARK: Planning

    /// One thing to measure.
    private enum Unit: Sendable {
        /// `threads`: one big cache gets several walkers; many small children are already parallel.
        case measure(URL, modified: Date?, sourceID: String, threads: Int, project: ScanItem.ProjectDetail? = nil, hold: HoldReason? = nil)
        case findLarge(root: URL, source: CleanupSource, minBytes: Int64, olderThanDays: Int)
    }

    private enum Plan: Sendable {
        case units([Unit])
        case missing
        /// The whole source is on the keep list.
        case kept
        case unreadable
    }

    /// Lists a source's root and decides what to measure. Blocking.
    private func plan(_ source: CleanupSource, cancel: CancellationFlag) -> Plan {
        // Hand-picked sources are rooted at home: listing one would mean measuring everything.
        if source.strategy == .handPicked { return .missing }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: source.root.path, isDirectory: &isDirectory), isDirectory.boolValue else { return .missing }

        // The root itself must resolve to somewhere we may look: a cache folder that's really a link
        // to another disk, or into somewhere private, is left alone.
        guard case .allowed(let root) = policy.mayList(source.root) else {
            Self.log.info("Skipping \(source.id, privacy: .public): root not allowed by policy")
            return .unreadable
        }
        if policy.keep.entry(coveringResolved: root.path) != nil { return .kept }

        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .contentModificationDateKey, .addedToDirectoryDateKey]
        let children: [URL]
        do {
            children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: [])
        } catch {
            let code = (error as NSError).code
            if code == NSFileReadNoSuchFileError { return .missing }
            Self.log.info("Can't read \(source.id, privacy: .public): \(error.localizedDescription, privacy: .private)")
            return .unreadable
        }

        switch source.strategy {
        case .wholeFolder:
            guard !children.isEmpty, policy.mayBin(root).isAllowed else { return .units([]) }
            let modified = try? root.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return .units([.measure(root, modified: modified, sourceID: source.id, threads: 6, hold: policy.hold(root))])

        case .largeOldFiles(let minBytes, let days):
            return .units([.findLarge(root: root, source: source, minBytes: minBytes, olderThanDays: days)])

        case .handPicked:
            return .missing

        case .oldProjects(let days):
            let search = ProjectFinder(policy: policy).search(roots: [root], olderThanDays: days, now: now(), cancel: cancel)
            var units: [Unit] = []
            for project in search.projects {
                for candidate in project.candidates {
                    let url = URL(fileURLWithPath: candidate.path)
                    let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    let detail = ScanItem.ProjectDetail(project: project.path, lastWorked: project.lastWorked,
                                                        relative: candidate.relative, reason: candidate.rule.reason)
                    units.append(.measure(url, modified: modified, sourceID: source.id, threads: 2, project: detail, hold: policy.hold(url)))
                }
            }
            return .units(units)

        case .children, .childrenOlderThan:
            var cutoff: Date?
            if case .childrenOlderThan(let days) = source.strategy { cutoff = now().addingTimeInterval(-Double(days) * 86_400) }
            let owned = ownedChildren[source.id] ?? []
            var units: [Unit] = []
            for child in children {
                if cancel.isCancelled { break }
                let name = child.lastPathComponent
                if name == ".DS_Store" || name == ".localized" { continue }
                if source.excludedPrefixes.contains(where: { name.hasPrefix($0) }) { continue }
                if owned.contains(name.lowercased()) { continue }

                let values = try? child.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink != false { continue } // never follow links out of the folder
                let modified = values?.contentModificationDate
                if let cutoff {
                    // Something downloaded last week can carry a years-old modification date from the
                    // server or the zip, so the date it landed here counts as touching it too.
                    let touched = [modified, values?.addedToDirectoryDate].compactMap { $0 }.max()
                    guard let touched, touched < cutoff else { continue }
                }
                guard policy.mayBin(child).isAllowed else { continue }
                units.append(.measure(child, modified: modified, sourceID: source.id, threads: 2, hold: policy.hold(child)))
            }
            return .units(units)
        }
    }

    // MARK: Measuring

    private func measure(_ units: [Unit], cancel: CancellationFlag) async -> [ScanItem] {
        await withTaskGroup(of: [ScanItem].self) { group in
            var pending = units.makeIterator()
            func startNext() {
                guard !cancel.isCancelled, let unit = pending.next() else { return }
                group.addTask { await offload { run(unit, cancel: cancel) } }
            }
            for _ in 0..<concurrencyPerBin { startNext() }
            var items: [ScanItem] = []
            for await batch in group {
                items += batch
                startNext()
            }
            return items
        }
    }

    /// Blocking.
    private func run(_ unit: Unit, cancel: CancellationFlag) -> [ScanItem] {
        switch unit {
        case .measure(let url, let modified, let sourceID, let threads, let project, let hold):
            guard let bytes = BulkSizer.allocatedSize(atPath: url.path, threads: threads, cancel: cancel) else { return [] }
            return [ScanItem(url: url, bytes: bytes, modified: modified, sourceID: sourceID, project: project, hold: hold)]

        case .findLarge(let root, let source, let minBytes, let days):
            let cutoff = now().addingTimeInterval(-Double(days) * 86_400)
            let files = FileWalker.largeFiles(under: root.path, minBytes: minBytes, modifiedBefore: cutoff, cancel: cancel,
                                              shouldDescend: { policy.mayListResolved($0) && !policy.keep.containsExactly(resolvedPath: $0) }) ?? []
            return files.compactMap { file in
                let url = URL(fileURLWithPath: file.path)
                guard policy.mayBin(url).isAllowed else { return nil }
                return ScanItem(url: url, bytes: file.bytes, modified: file.modified, sourceID: source.id, hold: policy.hold(url))
            }
        }
    }

    private func offload<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            Self.ioQueue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: Ownership

    /// When one source's root sits inside another's (Homebrew's cache inside ~/Library/Caches),
    /// the outer source skips that child so the bytes land in exactly one bin.
    static func ownership(_ sources: [CleanupSource]) -> [String: Set<String>] {
        var owned: [String: Set<String>] = [:]
        for outer in sources where outer.strategy != .handPicked {
            let prefix = outer.root.path.lowercased() + "/"
            for inner in sources where inner.id != outer.id && inner.strategy != .handPicked {
                let path = inner.root.path.lowercased()
                guard path.hasPrefix(prefix),
                      let first = path.dropFirst(prefix.count).split(separator: "/").first else { continue }
                owned[outer.id, default: []].insert(String(first))
            }
        }
        return owned
    }
}
