import AppKit
import BinManCore
import Foundation
import Observation

/// One app being looked at for uninstalling: what the card shows and what the user has ticked.
/// Nothing here touches the disk; putting it on the kerb goes through `KerbModel.putOutUninstall`.
@MainActor
@Observable
final class UninstallSession: Identifiable {
    enum Phase: Equatable {
        case looking
        case refused(UninstallRefusal)
        case ready
    }

    enum Quitting: Equatable {
        case idle
        case asking
        case stillOpen
        case quit
        case couldnt(String)
    }

    let id = UUID()
    /// What was dropped or chosen, before any checking.
    let url: URL
    private(set) var phase: Phase = .looking
    private(set) var plan: UninstallPlan?
    /// The app needs an administrator to move, so this is a leftovers-only tidy: the app stays.
    private(set) var appStays = false
    /// Paths of the leftovers ticked.
    private(set) var ticked: Set<String> = []
    /// Processes running from inside the app (the app's own first).
    private(set) var running: [Int32] = []
    private(set) var quitting: Quitting = .idle
    /// His line at the top of the card.
    var line: String = ""

    init(url: URL) {
        self.url = url
    }

    var appName: String { plan?.app.name ?? url.deletingPathExtension().lastPathComponent }
    var isRunning: Bool { !running.isEmpty }

    var tickedLeftovers: [Leftover] { plan?.items.filter { ticked.contains($0.path) } ?? [] }

    /// What's going: the app (unless it stays) and everything ticked.
    var total: Int64 { (appStays ? 0 : plan?.appBytes ?? 0) + tickedLeftovers.reduce(0) { $0 + $1.bytes } }

    /// Its data, and how much of it stays (unticked).
    var dataItems: [Leftover] { plan?.data ?? [] }
    var dataBytes: Int64 { plan?.dataBytes ?? 0 }
    var dataLeftBehind: [Leftover] { dataItems.filter { !ticked.contains($0.path) } }
    /// "Also remove its data": every confident data item ticked.
    var removesData: Bool {
        let confident = dataItems.filter { $0.confidence == .confident && $0.hold == nil }
        return !confident.isEmpty && confident.allSatisfy { ticked.contains($0.path) }
    }

    /// Everything but its data, grouped by kind, in the card's order.
    var groups: [(kind: LeftoverKind, items: [Leftover])] { grouped { !$0.isData } }
    /// Its data, grouped by kind, under its own heading.
    var dataGroups: [(kind: LeftoverKind, items: [Leftover])] { grouped(\.isData) }

    private func grouped(_ include: (LeftoverKind) -> Bool) -> [(kind: LeftoverKind, items: [Leftover])] {
        guard let plan else { return [] }
        return LeftoverKind.allCases.filter(include).compactMap { kind in
            let mine = plan.items.filter { $0.kind == kind }
            return mine.isEmpty ? nil : (kind, mine)
        }
    }

    // MARK: Changes (the model calls these)

    func refuse(_ refusal: UninstallRefusal) {
        phase = .refused(refusal)
        line = refusal.line
    }

    func show(_ plan: UninstallPlan, appStays: Bool = false) {
        self.plan = plan
        self.appStays = appStays
        ticked = plan.defaultTicks(appStays: appStays)
        phase = .ready
        if appStays {
            line = Voice.Uninstall.cantMove(plan.app.name)
        } else if plan.items.isEmpty {
            line = Voice.Uninstall.appOnly(plan.app.name)
        } else {
            sayWhatsTicked()
        }
    }

    /// His line always matches what's ticked: never implies the data goes when it doesn't.
    private func sayWhatsTicked() {
        guard let plan, !appStays, !plan.items.isEmpty else { return }
        let left = dataLeftBehind.reduce(Int64(0)) { $0 + $1.bytes }
        line = Voice.Uninstall.summary(plan.app.name, ticked: total, data: left,
                                       dataTicked: dataItems.contains { ticked.contains($0.path) })
    }

    func setRunning(_ pids: [Int32]) {
        let was = isRunning
        running = pids
        if was, !isRunning, plan != nil {
            quitting = .quit
            line = Voice.Uninstall.quit(appName)
        } else if !was, isRunning, plan != nil, quitting != .asking {
            line = Voice.Uninstall.running(appName)
        }
    }

    func setQuitting(_ state: Quitting) {
        quitting = state
        switch state {
        case .asking: line = Voice.Uninstall.quitAsked(appName)
        case .stillOpen: line = Voice.Uninstall.stillRunning(appName)
        case .quit: line = Voice.Uninstall.quit(appName)
        case .couldnt(let why): line = why
        case .idle: break
        }
    }

    /// "Also remove its data": ticks (or unticks) the confident data items. Name-only matches stay
    /// as they are: those are ticked by hand or not at all.
    func setRemovesData(_ on: Bool) {
        let confident = dataItems.filter { $0.confidence == .confident && $0.hold == nil }.map(\.path)
        if on { ticked.formUnion(confident) } else { ticked.subtract(confident) }
        sayWhatsTicked()
    }

    func toggle(_ path: String) {
        guard plan?.items.first(where: { $0.path == path })?.hold == nil else { return }
        if ticked.contains(path) { ticked.remove(path) } else { ticked.insert(path) }
        sayWhatsTicked()
    }
}

// MARK: - The model's side

extension BinManModel {
    /// Something that looks like an app (by name, a link or an alias to one) dropped on him or
    /// chosen from File › Uninstall an App….
    static func looksLikeApp(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "app" { return true }
        if let values = try? url.resourceValues(forKeys: [.isAliasFileKey]), values.isAliasFile == true,
           let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) {
            return target.pathExtension.lowercased() == "app"
        }
        return false
    }

    /// Opens the uninstall card for an app: checks it (`AppBundlePolicy`) and works out what goes
    /// with it off the main actor. Refusals show on the card with his reason.
    func beginUninstall(_ url: URL) {
        suspendGame()
        touch()
        guard !kerb.isCollecting else { speech = "The lorry's loading. One thing at a time."; return }
        let session = UninstallSession(url: url)
        uninstall = session
        showWindowForUninstall?()
        let apps = kerb.appPolicy, policy = kerb.policy, signing = kerb.signing
        let folders = UninstallPlanner.appFolders(roots: kerb.appRoots)
        // Where else things claim ids (background items, helpers, plug-ins, LaunchServices). Not in
        // an isolated run: the real Mac's answers are no business of a test instance.
        let world = AppPaths.isIsolated ? nil : kerb.installedWorld()
        Task { [weak self] in
            let result: Result<(UninstallPlan, Bool), UninstallRefusal> = await Task.detached(priority: .userInitiated) {
                // An app that passes everything but "you may move it" gets the leftovers-only tidy.
                switch apps.inspect(url) {
                case .failure(let refusal): return .failure(refusal)
                case .success(let found):
                    return .success((UninstallPlanner(policy: policy, appFolders: folders, signing: signing, world: world).plan(for: found.info), !found.movable))
                }
            }.value
            guard let self, self.uninstall?.id == session.id else { return }
            switch result {
            case .failure(let refusal):
                session.refuse(refusal)
                self.speech = refusal.line
            case .success(let (plan, appStays)):
                session.show(plan, appStays: appStays)
                if self.kerb.isOut(plan.app.url) { session.line = "\(plan.app.name)'s already on the kerb." }
                self.speech = session.line
                self.watchRunning(session)
            }
        }
    }

    /// Keeps the card's "it's open" state true while it's up (the process table is cheap to read).
    private func watchRunning(_ session: UninstallSession) {
        let probe = kerb.running
        Task { [weak self] in
            while let self, self.uninstall?.id == session.id, let path = session.plan?.app.path {
                let pids = await Task.detached(priority: .utility) { probe.processes(inside: path) }.value
                guard self.uninstall?.id == session.id else { return }
                session.setRunning(pids)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// "Ask it to quit": the Memory panel's polite quit (it can ask to save). Never force.
    func askUninstallAppToQuit() {
        guard let session = uninstall, let plan = session.plan, let pid = session.running.first, let desk = quitDesk else { return }
        session.setQuitting(.asking)
        let app = AppMemory(name: plan.app.name, bundleID: plan.app.bundleID, bundlePath: plan.app.path, pid: pid,
                            pids: session.running, footprint: 0, launched: nil)
        Task { [weak self] in
            let outcome = await desk.quit(app)
            guard let self, self.uninstall?.id == session.id else { return }
            switch outcome {
            case .quit, .alreadyGone: session.setQuitting(.quit)
            case .stillRunning: session.setQuitting(.stillOpen)
            case .refused: session.setQuitting(.couldnt("\(plan.app.name) wouldn't take the hint. Quit it yourself, then try again."))
            case .notAllowed(let why): session.setQuitting(.couldnt(why))
            }
            self.speech = session.line
        }
    }

    /// "Put it all on the kerb": the app and what's ticked, as one group.
    func putOutUninstall() {
        guard let session = uninstall, let plan = session.plan, session.phase == .ready else { return }
        // Checked again here: an app that's open can't go out (and is checked once more at collection).
        let pids = kerb.running.processes(inside: plan.app.path)
        session.setRunning(pids)
        guard pids.isEmpty else { return }
        let leftovers = session.tickedLeftovers
        if session.appStays && leftovers.isEmpty { session.line = "Nothing ticked. Tick what you'd like cleared."; return }
        let outcome = session.appStays ? kerb.putOutLeftovers(plan, leftovers: leftovers)
            : kerb.putOutUninstall(plan, leftovers: leftovers, leftBehind: session.dataLeftBehind)
        switch outcome {
        case .added:
            sounds.play(.snip)
            act(.whistling, for: 2.6)
            speech = session.appStays ? Voice.Uninstall.leftoversOut(plan.app.name, count: leftovers.count)
                : Voice.Uninstall.putOut(plan.app.name, count: leftovers.count)
            uninstall = nil
        case .alreadyOut:
            session.line = "\(plan.app.name)'s already on the kerb."
        case .refused(let why):
            session.line = why
        }
    }

    /// "Check again" (and coming back to the app): the same app looked at afresh, keeping the card.
    func recheckUninstall() {
        guard let session = uninstall, session.phase == .ready else { return }
        beginUninstall(session.url)
    }

    func dismissUninstall() {
        guard uninstall != nil else { return }
        uninstall = nil
        speech = Voice.Uninstall.notNow
    }
}
