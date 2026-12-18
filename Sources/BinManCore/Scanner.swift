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
    /// What removed apps left, worked out once for the bins that need it. Nil: not looked for.
    private let movedOut: MovedOutOnce?
    /// What's running, so a Claude Code build a session is still on isn't offered.
    private let running: any RunningAppProbe

    private static let ioQueue = DispatchQueue(label: "local.binman.scanner", qos: .userInitiated, attributes: .concurrent)
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "scanner")

    public init(bins: [CleanupCategory] = CleanupCategory.all, policy: PathPolicy = PathPolicy(),
                concurrencyPerBin: Int = 4, installed: InstalledWorld? = nil,
                running: any RunningAppProbe = ProcessTableProbe(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.bins = bins
        self.running = running
        self.policy = policy
        self.concurrencyPerBin = max(1, concurrencyPerBin)
        self.now = now
        self.ownedChildren = Self.ownership(bins.flatMap(\.sources))
        // Only when its bin is on the street: switched off, its caches and logs are the other bins' again.
        if let installed, bins.contains(where: { $0.id == CleanupCategory.movedOutID }) {
            movedOut = MovedOutOnce { MovedOutFinder(policy: policy, world: installed, now: now()).search(cancel: $0) }
        } else {
            movedOut = nil
        }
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
                // Something guarded can't be measured, but it's still shown.
                .filter { $0.bytes > 0 || ($0.hold == .needsFullDiskAccess && $0.leftover != nil) }
                .sorted { $0.bytes > $1.bytes }
            let items = measured.filter { $0.hold == nil }
            let held = measured.filter { $0.hold != nil }

            var note: String?
            if items.isEmpty, held.isEmpty {
                if bin.id == CleanupCategory.movedOutID {
                    let problem = await offload { movedOut?.value(cancel: flag).problem }
                    note = movedOut == nil ? Voice.MovedOut.cantTell(nil) : problem.map { Voice.MovedOut.cantTell($0) } ?? Voice.MovedOut.nothing
                } else if bin.sources.isEmpty {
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
        case measure(URL, modified: Date?, sourceID: String, threads: Int, project: ScanItem.ProjectDetail? = nil,
                     leftover: ScanItem.LeftoverDetail? = nil, hold: HoldReason? = nil)
        case model(URL, sourceID: String, minBytes: Int64, hold: HoldReason?)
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
        // The search has been all over its places already; a place that's missing or private is just quiet.
        if case .movedOut(let place) = source.strategy {
            guard let search = movedOut?.value(cancel: cancel) else { return .units([]) }
            var units: [Unit] = []
            for app in search.apps {
                for item in app.items where item.place == place {
                    let detail = ScanItem.LeftoverDetail(app: app.id, appName: app.name, kind: item.kind, rebuildable: item.rebuildable)
                    units.append(.measure(URL(fileURLWithPath: item.path), modified: item.lastChanged, sourceID: source.id, threads: 2,
                                          leftover: detail, hold: item.hold))
                }
            }
            return .units(units)
        }
        if case .models(let kind, let minBytes) = source.strategy {
            guard case .allowed(let root) = policy.mayList(source.root) else { return .missing }
            if policy.keep.entry(coveringResolved: root.path) != nil { return .kept }
            let units = ModelCaches.found(in: source, kind: kind).compactMap { path -> Unit? in
                let url = URL(fileURLWithPath: path)
                guard policy.mayBin(url).isAllowed else { return nil }
                return .model(url, sourceID: source.id, minBytes: minBytes, hold: policy.hold(url))
            }
            return .units(units)
        }
        if case .aiTools(let kind) = source.strategy {
            guard case .allowed(let root) = policy.mayList(source.root) else { return .missing }
            if policy.keep.entry(coveringResolved: root.path) != nil { return .kept }
            let units = AITools.found(in: source.root, kind: kind).compactMap { path -> Unit? in
                let url = URL(fileURLWithPath: path)
                guard policy.mayBin(url).isAllowed, AITools.problem(path, root: root.path, kind: kind, running: running) == nil else { return nil }
                let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                return .measure(url, modified: modified, sourceID: source.id, threads: 4, hold: policy.hold(url))
            }
            return .units(units)
        }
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
        if QuietFolder.isDataless(root.path) { return .unreadable } // in the cloud: listing it would download it
        QuietFolder.note(root.path)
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

        case .handPicked, .movedOut, .models, .aiTools:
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
            // What a removed app left is the "Moved out" bin's, so it's only counted there.
            var movedOutPaths = Set<String>()
            if source.id == "caches.library" || source.id == "logs.library", let search = movedOut?.value(cancel: cancel) {
                movedOutPaths = Set(search.apps.flatMap(\.items).map(\.path))
            }
            var units: [Unit] = []
            for child in children {
                if cancel.isCancelled { break }
                let name = child.lastPathComponent
                if name == ".DS_Store" || name == ".localized" { continue }
                if source.excludedPrefixes.contains(where: { name.hasPrefix($0) }) { continue }
                if owned.contains(name.lowercased()) { continue }
                if movedOutPaths.contains(child.path) { continue }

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
        case .measure(let url, let modified, let sourceID, let threads, let project, let leftover, let hold):
            // Not a look inside what macOS guards: its size isn't known.
            if hold == .needsFullDiskAccess, leftover != nil {
                return [ScanItem(url: url, bytes: 0, modified: modified, sourceID: sourceID, leftover: leftover, hold: hold)]
            }
            let m = BulkSizer.measure(atPath: url.path, policy: policy, threads: threads, cancel: cancel)
            guard m.complete else { return [] }
            // Something private inside, or somewhere he couldn't look: the whole of it is left alone, and shown as that.
            return [ScanItem(url: url, bytes: m.bytes, modified: modified, sourceID: sourceID, project: project, leftover: leftover,
                             hold: hold ?? m.hold)]

        case .model(let url, let sourceID, let minBytes, let hold):
            let m = BulkSizer.measure(atPath: url.path, policy: policy, threads: 4, cancel: cancel)
            guard m.complete, m.bytes >= minBytes else { return [] }
            return [ScanItem(url: url, bytes: m.bytes, modified: ModelCaches.lastModified(url.path), sourceID: sourceID,
                             hold: hold ?? m.hold)]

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
        // "Moved out" looks in whole places; it owns only what it finds there (see `plan`).
        let sources = sources.filter { if case .movedOut = $0.strategy { false } else { true } }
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
