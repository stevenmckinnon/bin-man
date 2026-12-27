import AppKit
import BinManCore
import Foundation
import Observation

/// The weigh-in's state: one survey at a time, the folder being looked at, and what may be done
/// with each row. Results live in memory for the session and are never saved.
///
/// While he walks, the screen polls the survey a couple of times a second off the main thread
/// (`DiskSurvey` hands back one folder's rows, never the tree), so however many files there are the
/// window only ever takes in one small update at a time.
@MainActor
@Observable
final class SurveyStore {
    /// What a row can have done to it, and what's known about it.
    struct Detail: Sendable, Equatable {
        var place: SurveyPlace?
        /// The bin that looks after it.
        var bin: CleanupCategory?
        var verdict: SurveyPutOut.Verdict = .refused("")
        var isKept = false
    }

    var panelOpen = false
    private(set) var progress = SurveyProgress()
    private(set) var folder: SurveyFolder?
    /// The folder being looked at, as names below home.
    private(set) var path: [String] = []
    private(set) var details: [String: Detail] = [:]
    private(set) var reckoning: SurveyReckoning?
    /// Free space when it finished, to notice that the disk has changed since.
    private(set) var freeAtEnd: Int64?
    /// Rows being looked at again before they go on the kerb.
    private(set) var checking: Set<String> = []
    /// Rows put out from here that need "I don't know what this is. You do." beside them.
    private(set) var noted: Set<String> = []
    private(set) var line = Voice.WeighIn.intro
    /// Goes up each time someone asks to see the rest: the list scrolls down to it.
    private(set) var restAsked = 0
    var selection: String?

    @ObservationIgnored let model: BinManModel
    @ObservationIgnored private var engine: DiskSurvey?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    /// How a survey is made; the smoke run and tests can shrink its options.
    @ObservationIgnored var makeSurvey: (PathPolicy) -> DiskSurvey = { DiskSurvey(policy: $0, options: .weighIn(for: $0)) }

    /// Between updates while he walks.
    static let pollInterval: Duration = .milliseconds(400)
    nonisolated static let rowLimit = 200

    init(model: BinManModel) {
        self.model = model
    }

    var hasResults: Bool { progress.state != .notStarted }
    var isWalking: Bool { progress.isWalking }
    /// Real work (or the game) is on: nothing here may start, put out or keep.
    var isBlocked: Bool { model.game.isUp || model.isBinning || model.kerb.isPuttingBack }
    var hasFullDiskAccess: Bool { model.kerb.policy.moveFacts.hasFullDiskAccess }

    /// Something has happened to the disk since he finished.
    var isStale: Bool {
        guard let ended = progress.endedAt else { return false }
        if let haul = model.kerb.latestHaul, haul.date > ended { return true }
        guard let freeAtEnd, let disk = model.disk else { return false }
        return abs(disk.available - freeAtEnd) > 1_000_000_000
    }

    // MARK: Walking

    func start() {
        guard !isBlocked, !isWalking else {
            if isBlocked, !model.game.isUp { model.speech = Voice.WeighIn.busy }
            return
        }
        model.touch()
        let survey = makeSurvey(model.kerb.policy)
        engine = survey
        path = []
        folder = nil
        details = [:]
        noted = []
        reckoning = nil
        freeAtEnd = nil
        selection = nil
        line = Voice.WeighIn.walking
        survey.start()
        progress = survey.progress
        model.speech = Voice.WeighIn.started
        model.act(.clipboard, for: 2)
        poll(survey)
    }

    /// Stops and keeps what's been weighed, marked as partial.
    func stop() {
        guard isWalking else { return }
        engine?.stop()
    }

    private func poll(_ survey: DiskSurvey) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.engine === survey else { return }
                let path = self.path
                let wantsRows = self.panelOpen && self.model.streetVisible
                let (progress, folder) = await Task.detached(priority: .userInitiated) {
                    // Progress first: if that says it's over, the rows read after it are final.
                    let progress = survey.progress
                    return (progress, wantsRows || progress.isOver ? survey.folder(path, limit: Self.rowLimit) : nil)
                }.value
                guard !Task.isCancelled, self.engine === survey else { return }
                self.progress = progress
                if path == self.path {
                    if let folder {
                        if folder != self.folder { self.folder = folder }
                        self.refreshDetails()
                    } else if wantsRows || progress.isOver, !path.isEmpty {
                        // It turned out too small to keep.
                        self.open(Array(path.dropLast()))
                    }
                }
                if progress.isOver {
                    self.finished(survey)
                    return
                }
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    private func finished(_ survey: DiskSurvey) {
        if let used = SurveyReckoning.used(home: model.kerb.policy.home) {
            reckoning = SurveyReckoning(used: used, found: progress.bytes, system: SystemSpace.read(home: model.kerb.policy.home))
        }
        freeAtEnd = DiskStats.current()?.available
        let biggest = survey.folder([], limit: 5)?.rows.first { $0.isItem }
        line = progress.isPartial ? Voice.WeighIn.stopped(progress.bytes)
            : Voice.WeighIn.done(progress.bytes, biggest: biggest?.name, biggest?.bytes ?? 0)
        if panelOpen, !isBlocked, model.replies.isEmpty, model.find == nil {
            model.speech = line
            model.act(.clipboard, for: 2)
        }
        announce(line)
    }

    private func announce(_ text: String) {
        guard let window = NSApp?.mainWindow, panelOpen else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    // MARK: Looking around

    /// Goes to a folder. Folders he doesn't keep (small ones) are refused.
    func open(_ path: [String]) {
        guard let engine, let folder = engine.folder(path, limit: Self.rowLimit) else { return }
        let from = self.path
        self.path = path
        self.folder = folder
        details = [:]
        // Coming back up, the folder just left is selected, so the keyboard carries on from there.
        selection = from.count > path.count && Array(from.prefix(path.count)) == path
            ? folder.rows.first { $0.name == from[path.count] }?.id : folder.rows.first?.id
        refreshDetails()
    }

    func drillIn(_ row: SurveyRow) {
        guard row.canDrillIn else { return }
        open(path + [row.name])
    }

    func showRest() { restAsked += 1 }

    func drillIntoSelection() {
        guard let row = folder?.rows.first(where: { $0.id == selection }) else { return }
        drillIn(row)
    }

    func goUp() {
        guard !path.isEmpty else { return }
        open(Array(path.dropLast()))
    }

    func showInFinder(_ row: SurveyRow) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)])
    }

    func showBin(_ bin: CleanupCategory) {
        guard !model.game.isUp else { return }
        panelOpen = false
        model.choose(bin.id)
    }

    /// Works out, off the main thread, what may be done with each row showing. (It asks the disk the
    /// same questions the kerb would.)
    func refreshDetails() {
        guard let folder else { return }
        detailTask?.cancel()
        let rows = folder.rows.filter(\.isItem)
        let kerb = model.kerb.kerb, kerbBins = model.kerb.bins, bins = model.bins, policy = model.kerb.policy, results = model.results
        detailTask = Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated) {
                Self.details(for: rows, kerb: kerb, kerbBins: kerbBins, bins: bins, policy: policy, results: results)
            }.value
            guard !Task.isCancelled, let self, self.folder?.path == folder.path, self.details != made else { return }
            self.details = made
        }
    }

    nonisolated private static func details(for rows: [SurveyRow], kerb: KerbStore, kerbBins: [CleanupCategory], bins: [CleanupCategory],
                                            policy: PathPolicy, results: [ScanResult]) -> [String: Detail] {
        // Only what's on screen, rather than every path of every bin.
        let showing = Set(rows.map(\.path))
        var listed: [String: String] = [:]
        for result in results {
            for item in result.items + result.held where showing.contains(item.url.path) { listed[item.url.path] = result.id }
        }
        let home = policy.home.path + "/"
        var out: [String: Detail] = [:]
        for row in rows {
            let relative = row.path.hasPrefix(home) ? String(row.path.dropFirst(home.count)) : row.path
            var detail = Detail()
            detail.place = SurveyPlace.known(relative)
            detail.bin = SurveyBins.bin(for: row.path, bins: bins, listed: listed)
            detail.isKept = policy.keep.entry(coveringResolved: row.path) != nil
            detail.verdict = SurveyPutOut.verdict(for: row, kerb: kerb, bins: kerbBins, policy: policy, bin: detail.bin)
            out[row.path] = detail
        }
        return out
    }

    // MARK: Doing things with a row

    /// On the kerb, through the same door as something dropped on him. He looks at it again first
    /// (its size, and whether something private or kept has turned up inside), because the survey
    /// may be an hour old. Nothing on disk changes.
    func putOut(_ row: SurveyRow) {
        guard !isBlocked else {
            if !model.game.isUp { model.speech = Voice.WeighIn.busy }
            return
        }
        guard details[row.path]?.verdict.isAllowed == true, !checking.contains(row.path) else { return }
        model.touch()
        checking.insert(row.path)
        let kerb = model.kerb.kerb, bins = model.kerb.bins, policy = model.kerb.policy, bin = details[row.path]?.bin
        Task { [weak self] in
            let (fresh, verdict) = await Task.detached(priority: .userInitiated) { () -> (SurveyRow?, SurveyPutOut.Verdict) in
                let first = SurveyPutOut.verdict(for: row, kerb: kerb, bins: bins, policy: policy, bin: bin)
                guard first.isAllowed else { return (nil, first) }
                guard let now = SurveyPutOut.fresh(row, policy: policy) else { return (nil, .refused("It isn't there any more.")) }
                return (now, SurveyPutOut.verdict(for: now, kerb: kerb, bins: bins, policy: policy, bin: bin))
            }.value
            guard let self else { return }
            self.checking.remove(row.path)
            guard !self.isBlocked else { self.model.speech = Voice.WeighIn.busy; return }
            self.finishPuttingOut(row, fresh: fresh, verdict: verdict)
        }
    }

    private func finishPuttingOut(_ row: SurveyRow, fresh: SurveyRow?, verdict: SurveyPutOut.Verdict) {
        defer { refreshDetails() }
        guard let fresh, verdict.isAllowed else {
            model.speech = Voice.WeighIn.refused(row.name, why: verdict.reason ?? "It's out already.")
            return
        }
        // The kerb (and the keep list, now) has the last word.
        guard model.kerb.keep.entry(coveringResolved: row.path) == nil else { return }
        switch model.kerb.drop(URL(fileURLWithPath: row.path), bytes: fresh.bytes) {
        case .added:
            model.sounds.play(.snip)
            if SurveyPutOut.needsNote(fresh, bin: details[row.path]?.bin) {
                noted.insert(row.path)
                model.speech = Voice.WeighIn.putOutUnknown(title(row))
            } else {
                model.speech = Voice.WeighIn.putOut(title(row), bytes: fresh.bytes)
            }
            model.act(.glancing, for: 0.9)
        case .alreadyOut:
            break
        case .refused(let why):
            model.speech = Voice.WeighIn.refused(row.name, why: why)
        }
    }

    func takeIn(_ row: SurveyRow) {
        guard !isBlocked, model.kerb.kerb.contains(path: row.path) else { return }
        model.touch()
        model.kerb.takeIn([row.path])
        noted.remove(row.path)
        model.speech = Voice.takenBackIn
        model.sounds.play(.unsnip)
        refreshDetails()
    }

    func keep(_ row: SurveyRow) {
        guard !isBlocked, row.isItem else { return }
        model.keep(url: URL(fileURLWithPath: row.path))
        noted.remove(row.path)
        refreshDetails()
    }

    /// What a row is called on screen.
    func title(_ row: SurveyRow) -> String { row.simulator?.name ?? ModelCaches.name(forPath: row.path) ?? row.name }

    // MARK: Renders and the smoke run

    /// Fills the screen with made-up contents. Nothing is walked.
    func loadSample(progress: SurveyProgress, folder: SurveyFolder?, details: [String: Detail] = [:], reckoning: SurveyReckoning? = nil,
                    noted: Set<String> = [], line: String, selection: String? = nil) {
        engine = nil
        self.progress = progress
        self.folder = folder
        path = folder?.path ?? []
        self.details = details
        self.reckoning = reckoning
        self.noted = noted
        self.line = line
        self.selection = selection
    }
}
