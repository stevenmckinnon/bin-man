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
    /// Paths of the leftovers ticked.
    var ticked: Set<String> = []
    /// Processes running from inside the app (the app's own first).
    private(set) var running: [Int32] = []
    private(set) var quitting: Quitting = .idle
    /// His line at the top of the card.
    var line: String = ""
    private(set) var keptSettings = false

    init(url: URL) {
        self.url = url
    }

    var appName: String { plan?.app.name ?? url.deletingPathExtension().lastPathComponent }
    var isRunning: Bool { !running.isEmpty }

    var tickedLeftovers: [Leftover] { plan?.items.filter { ticked.contains($0.path) } ?? [] }

    /// The app and everything ticked.
    var total: Int64 { (plan?.appBytes ?? 0) + tickedLeftovers.reduce(0) { $0 + $1.bytes } }

    /// Offered leftovers grouped by kind, in the card's order.
    var groups: [(kind: LeftoverKind, items: [Leftover])] {
        guard let plan else { return [] }
        return LeftoverKind.allCases.compactMap { kind in
            let mine = plan.items.filter { $0.kind == kind }
            return mine.isEmpty ? nil : (kind, mine)
        }
    }

    // MARK: Changes (the model calls these)

    func refuse(_ refusal: UninstallRefusal) {
        phase = .refused(refusal)
        line = refusal.line
    }

    func show(_ plan: UninstallPlan) {
        self.plan = plan
        ticked = Set(plan.confident.map(\.path))
        phase = .ready
        let count = plan.items.count
        if count == 0 {
            line = Voice.Uninstall.appOnly(plan.app.name)
        } else {
            line = Voice.Uninstall.foundLot(plan.app.name, count: count, bytes: plan.appBytes + plan.items.reduce(0) { $0 + $1.bytes })
        }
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

    /// "Keep its settings": untick (or tick again) everything that holds settings.
    func toggleKeepSettings() {
        guard let plan else { return }
        keptSettings.toggle()
        let settings = plan.items.filter(\.kind.isSettings)
        if keptSettings {
            ticked.subtract(settings.map(\.path))
            line = Voice.Uninstall.keptSettings
        } else {
            ticked.formUnion(settings.filter { $0.confidence == .confident }.map(\.path))
        }
    }

    func toggle(_ path: String) {
        if ticked.contains(path) { ticked.remove(path) } else { ticked.insert(path) }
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
        Task { [weak self] in
            let result: Result<UninstallPlan, UninstallRefusal> = await Task.detached(priority: .userInitiated) {
                switch apps.check(url) {
                case .failure(let refusal): return .failure(refusal)
                case .success(let info):
                    return .success(UninstallPlanner(policy: policy, appFolders: folders, signing: signing).plan(for: info))
                }
            }.value
            guard let self, self.uninstall?.id == session.id else { return }
            switch result {
            case .failure(let refusal):
                session.refuse(refusal)
                self.speech = refusal.line
            case .success(let plan):
                session.show(plan)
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
        switch kerb.putOutUninstall(plan, leftovers: leftovers) {
        case .added:
            sounds.play(.snip)
            act(.whistling, for: 2.6)
            speech = Voice.Uninstall.putOut(plan.app.name, count: leftovers.count)
            uninstall = nil
        case .alreadyOut:
            session.line = "\(plan.app.name)'s already on the kerb."
        case .refused(let why):
            session.line = why
        }
    }

    func dismissUninstall() {
        guard uninstall != nil else { return }
        uninstall = nil
        speech = Voice.Uninstall.notNow
    }
}
