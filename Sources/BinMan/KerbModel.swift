import BinManCore
import Foundation
import Observation
import os

/// The kerb, the keep list, what head office was told no about, and the haul history, for the app.
/// Thin: the rules live in BinManCore (`KerbStore`, `KeepList`, `Decisions`, `HaulHistory`, `Lorry`,
/// `PutBack`); this keeps them on the main actor, saves after every change, and does the disk work off it.
@MainActor
@Observable
final class KerbModel {
    private(set) var kerb: KerbStore
    private(set) var keepStore: KeepListStore
    /// Memory for head office, never policy: nothing here decides what can go on the kerb.
    private(set) var decisionsStore: DecisionsStore
    private(set) var history: HaulHistory
    /// Hauls that still have something in the Trash to put back. Refreshed on demand (window focus,
    /// opening the history), because the Trash can be emptied behind our back.
    private(set) var restorable: Set<UUID> = []
    private(set) var isCollecting = false
    private(set) var isPuttingBack = false
    /// The last thing kept, for a one-step undo.
    private(set) var lastKept: KeepList.Entry?

    /// Every bin a kerb item can belong to (the whole catalog and the dropped-on-me bin).
    var bins: [CleanupCategory]
    /// The Applications folders apps may be uninstalled from (a fake one in the smoke run; none
    /// in an isolated run without a stand-in home).
    @ObservationIgnored var appRoots: [URL] = AppBundlePolicy.liveRoots
    /// What's running, checked again when an uninstalled app is collected.
    @ObservationIgnored var running: any RunningAppProbe = ProcessTableProbe()
    /// What shows an app is installed: asked by each scan, and again as "Moved out" things are collected.
    @ObservationIgnored var installedWorld: () -> InstalledWorld = { .live() }
    @ObservationIgnored var signing: any SigningReader = SystemSigningReader()
    private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "kerb")

    /// `directory` nil keeps everything in memory (renders, previews).
    init(directory: URL? = SupportFiles.defaultDirectory, bins: [CleanupCategory] = CleanupCategory.kerbBins(home: AppPaths.home),
         defaults: UserDefaults = AppPaths.defaults) {
        self.bins = bins
        kerb = KerbStore(directory: directory)
        keepStore = KeepListStore(directory: directory)
        decisionsStore = DecisionsStore(directory: directory)
        history = HaulHistory(directory: directory)
        if directory != nil { importLegacyTally(from: defaults) }
    }

    var keep: KeepList { keepStore.list }
    var decisions: Decisions { decisionsStore.decisions }
    var policy: PathPolicy { PathPolicy(keep: keep) }
    /// The one permission outside home, for uninstalling (see `AppBundlePolicy`).
    var appPolicy: AppBundlePolicy {
        let own = Bundle.main.bundlePath.lowercased().hasSuffix(".app") ? Bundle.main.bundlePath : nil
        return AppBundlePolicy(roots: appRoots, keep: keep, signing: signing, ownBundlePath: own)
    }
    var latestHaul: Haul? { history.latest }
    var canPutBackLatest: Bool { latestHaul.map { restorable.contains($0.id) } ?? false }

    // MARK: The kerb

    func isOut(_ url: URL) -> Bool { kerb.contains(url) }

    /// Puts items out. Returns how many went out and the first refusal, if any.
    @discardableResult
    func putOut(_ items: [ScanItem], in bin: CleanupCategory) -> (added: Int, refusal: String?) {
        guard !isCollecting else { return (0, nil) }
        let policy = policy
        var added = 0
        var refusal: String?
        for item in items {
            switch kerb.add(item, bin: bin, policy: policy) {
            case .added: added += 1
            case .alreadyOut: break
            case .refused(let why): refusal = refusal ?? why
            }
        }
        if added > 0 { save() }
        return (added, refusal)
    }

    /// Something dragged onto Bin Man, or ticked on a proposal. `KerbStore.drop` picks its bin and does the checks.
    func drop(_ url: URL, bytes: Int64, origin: KerbItem.Origin = .dropped, now: Date = Date()) -> KerbAddOutcome {
        guard !isCollecting else { return .refused("The lorry's already loading.") }
        let outcome = kerb.drop(url, bytes: bytes, bins: bins, policy: policy, origin: origin, now: now).outcome
        if outcome.added { save() }
        return outcome
    }

    /// An app and the leftovers the user ticked, as one group. Returns the outcome.
    @discardableResult
    func putOutUninstall(_ plan: UninstallPlan, leftovers: [Leftover], leftBehind: [Leftover] = []) -> KerbAddOutcome {
        guard !isCollecting else { return .refused("The lorry's already loading.") }
        let outcome = kerb.putOutUninstall(app: ApprovedApp(plan.app), name: plan.app.name, appBytes: plan.appBytes,
                                           leftovers: leftovers, owners: plan.owners, leftBehind: leftBehind,
                                           apps: appPolicy, policy: policy).outcome
        if outcome.added { save() }
        return outcome
    }

    /// The leftovers-only tidy of an app Bin Man can't move: only its ticked leftovers.
    @discardableResult
    func putOutLeftovers(_ plan: UninstallPlan, leftovers: [Leftover]) -> KerbAddOutcome {
        guard !isCollecting else { return .refused("The lorry's already loading.") }
        let outcome = kerb.putOutLeftovers(app: plan.app, leftovers: leftovers, owners: plan.owners,
                                           apps: appPolicy, policy: policy).outcome
        if outcome.added { save() }
        return outcome
    }

    /// A great many at once, a moment's worth at a time, so the window stays live: every item still
    /// meets every check (about 50 µs each). Stops if the lorry comes, if anything's taken back
    /// in meanwhile, or if `carryOn` says so. Saved at the end.
    func putOutBit(by bit: Int, _ items: [ScanItem], in bin: CleanupCategory,
                   carryOn: @MainActor () -> Bool) async -> (added: Int, refusal: String?) {
        var added = 0
        var refusal: String?
        var left = kerb.count
        for start in stride(from: 0, to: items.count, by: bit) {
            guard !isCollecting, kerb.count >= left, carryOn() else { break }
            let policy = policy
            for item in items[start..<min(start + bit, items.count)] {
                switch kerb.add(item, bin: bin, policy: policy) {
                case .added: added += 1
                case .alreadyOut: break
                case .refused(let why): refusal = refusal ?? why
                }
            }
            left = kerb.count
            try? await Task.sleep(for: .milliseconds(5))
        }
        if added > 0 { save() }
        return (added, refusal)
    }

    func takeInGroup(_ group: String) {
        guard !isCollecting else { return }
        kerb.removeGroup(group)
        save()
    }

    func takeIn(_ paths: [String]) {
        guard !isCollecting, !paths.isEmpty else { return }
        kerb.remove(paths: paths)
        save()
    }

    func clear() {
        guard !isCollecting else { return }
        kerb.clear()
        save()
    }

    /// Takes off anything gone, kept or no longer allowed.
    @discardableResult
    func validate() -> [KerbDrop] {
        guard !isCollecting else { return [] }
        let drops = kerb.validate(bins: bins, policy: policy, apps: appPolicy)
        if !drops.isEmpty {
            log.info("Validation took \(drops.count) items off the kerb")
            save()
        }
        return drops
    }

    // MARK: Collection

    /// Takes everything on the kerb to the Trash. `trasher` is injectable so nothing in a test or
    /// render ever goes near the real Trash.
    /// Where collection moves things. The real Trash; the smoke run wraps it to fail on cue.
    @ObservationIgnored var trasher: any Trasher = SystemTrasher()

    func collect(trigger: Haul.Trigger, trasher explicit: (any Trasher)? = nil) async -> Lorry.Summary? {
        let trasher = explicit ?? self.trasher
        guard !isCollecting else { return nil }
        let dropped = validate()
        guard !kerb.isEmpty else { return Lorry.Summary(trip: .init(haul: nil, collected: [], failed: []), dropped: dropped) }
        isCollecting = true
        defer { isCollecting = false }
        let lorry = Lorry(collector: Collector(policy: policy, trasher: trasher, apps: appPolicy, running: running,
                                               movedOut: MovedOutGuard(world: installedWorld())), bins: bins)
        let items = kerb.items, earlier = history.hauls
        let trip = await Task.detached(priority: .userInitiated) { lorry.run(items, trigger: trigger, earlier: earlier) }.value
        Lorry.apply(trip, kerb: &kerb, history: &history)
        if let haul = trip.haul { restorable.insert(haul.id) }
        save([.kerb, .history])
        return Lorry.Summary(trip: trip, dropped: dropped)
    }

    /// Notes something for the trophy shelf (the skip emptied, a find dealt with).
    func note(_ event: HaulEvent) {
        history.note(event)
        save(.history)
    }

    // MARK: Put back

    /// `group`: just that uninstall from the haul.
    func putBack(_ haulID: UUID, group: String? = nil) async -> [PutBack.Report] {
        guard !isPuttingBack, let haul = history.haul(id: haulID) else { return [] }
        isPuttingBack = true
        defer { isPuttingBack = false }
        let putBack = PutBack(policy: policy, apps: appPolicy)
        let reports = await Task.detached(priority: .userInitiated) { putBack.run(haul, group: group) }.value
        PutBack.apply(reports, haulID: haulID, history: &history)
        save(.history)
        // Only what went out from a card: putting back a bin's own things isn't a verdict on head office.
        let fromCards = reports.filter { $0.outcome.succeeded && $0.item.fromProposal == true }.map(\.item.originalPath)
        if !fromCards.isEmpty { decide { $0.putBack(fromCards, now: Date()) } }
        await refreshRestorable()
        return reports
    }

    func refreshRestorable() async {
        let hauls = history.hauls
        let putBack = PutBack()
        restorable = await Task.detached(priority: .utility) {
            Set(hauls.filter { putBack.canPutBack($0) }.map(\.id))
        }.value
    }

    // MARK: Keep list

    /// Adds to the keep list and takes it, anything inside it, and any folder holding it, off the kerb.
    @discardableResult
    func keep(_ url: URL) -> KeepList.Entry? {
        guard let entry = keepStore.list.add(url) else { return nil }
        lastKept = entry
        if !isCollecting {
            kerb.remove(paths: kerb.items.filter { keep.entry(touchingResolved: KeepList.normalize($0.url)) != nil }.map(\.path))
        }
        // Kept says more than a no did, and for good.
        let forgot = decisionsStore.decisions.forget(coveredBy: entry.path)
        save(forgot ? [.kerb, .keep, .decisions] : [.kerb, .keep])
        return entry
    }

    /// Takes the last keep back off the list. Returns the entry that was removed.
    @discardableResult
    func undoKeep() -> KeepList.Entry? {
        guard let entry = lastKept else { return nil }
        lastKept = nil
        removeKeep(path: entry.path)
        return entry
    }

    func forgetUndo() { lastKept = nil }

    /// For the keep-list editor in Settings.
    func removeKeep(path: String) {
        guard keepStore.list.remove(path: path) else { return }
        save(.keep)
    }

    // MARK: Turned down

    /// Changes what head office remembers being told no about (the rules are `Decisions`'), then
    /// drops what has lapsed and saves if anything changed. A failed save is logged, never in the way.
    @discardableResult
    func decide<T>(now: Date = Date(), _ change: (inout Decisions) -> T) -> T {
        let before = decisionsStore.decisions
        let result = change(&decisionsStore.decisions)
        decisionsStore.decisions.prune(now: now)
        if decisionsStore.decisions != before { save(.decisions) }
        return result
    }

    /// "Suggest again" in Settings.
    func forgetDecision(path: String) {
        decide { $0.forget(path: path) }
    }

    /// "Forget all" in Settings.
    func forgetAllDecisions() {
        decide { $0.forgetAll() }
    }

    // MARK: Rendering

    /// Fills an in-memory model with sample contents for `--render-kerb`. Never saved.
    func loadSample(kerb sample: KerbStore, hauls: [Haul], restorable ids: Set<UUID>, events: [HaulEvent] = []) {
        kerb = sample
        hauls.forEach { history.record($0) }
        events.forEach { history.note($0) }
        restorable = ids
    }

    // MARK: Saving

    private struct Files: OptionSet {
        let rawValue: Int
        static let kerb = Files(rawValue: 1)
        static let keep = Files(rawValue: 2)
        static let history = Files(rawValue: 4)
        static let decisions = Files(rawValue: 8)
    }

    private func save(_ files: Files = .kerb) {
        do {
            if files.contains(.kerb) { try kerb.save() }
            if files.contains(.keep) { try keepStore.save() }
            if files.contains(.history) { try history.save() }
            if files.contains(.decisions) { try decisionsStore.save() }
        } catch {
            log.error("Couldn't save: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Older versions kept a lifetime tally in UserDefaults. Fold it in once, then forget it.
    private func importLegacyTally(from defaults: UserDefaults) {
        let bytes = Int64(defaults.integer(forKey: "lifetimeBinned"))
        let rounds = defaults.integer(forKey: "rounds")
        guard history.importLegacy(bytes: bytes, rounds: rounds) else { return }
        do {
            try history.save()
            defaults.removeObject(forKey: "lifetimeBinned")
            defaults.removeObject(forKey: "rounds")
            if bytes > 0 { log.info("Imported legacy tally: \(bytes) bytes in \(rounds) rounds") }
        } catch {
            log.error("Couldn't save history after importing the old tally: \(error.localizedDescription, privacy: .private)")
        }
    }
}
