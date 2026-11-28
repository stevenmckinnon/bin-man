import Foundation

// Quitting apps, the only real fix for tight memory. Bin Man never quits anything by himself:
// every quit starts with the user clicking Quit on a named app. He asks it to quit the normal way
// (it can ask to save first); force quitting is a separate, confirmed step, only for an app that
// was asked and is still running.

/// Talks to running processes. The app's is `NSRunningApplication`; tests and the smoke run use a
/// fake, so nothing real is ever quit while developing.
public protocol AppTerminator: Sendable {
    /// Asks the app to quit, as the Dock's Quit does. False if the request couldn't be sent.
    func terminate(pid: Int32) -> Bool
    /// Ends it at once, unsaved work and all. False if that couldn't be done.
    func forceTerminate(pid: Int32) -> Bool
    func isRunning(pid: Int32) -> Bool
}

public enum QuitOutcome: Sendable, Equatable {
    /// It quit.
    case quit
    /// Still running after the grace period: most likely asking about unsaved work, or not
    /// responding. Force Quit becomes possible.
    case stillRunning
    /// The request couldn't be sent.
    case refused
    /// On the exclusion list (or, for force quit, not asked politely first). Nothing was sent.
    case notAllowed(String)
    /// Had already gone.
    case alreadyGone
}

/// Where every quit goes through. Checks the exclusion list whatever the caller passes, and only
/// lets force quit through for an app that has had a polite quit and is still running.
public final class QuitDesk: @unchecked Sendable {
    /// How long a politely asked app gets before he says it's still open.
    public static let grace: Duration = .seconds(8)
    public static let pollInterval: Duration = .milliseconds(250)
    /// After a force quit, how long to wait for it to go.
    public static let forceGrace: Duration = .seconds(3)

    private let terminator: AppTerminator
    private let selfPID: Int32
    private let ownBundlePath: String?
    private let sleep: @Sendable (Duration) async -> Void
    private let lock = NSLock()
    /// Apps asked politely that didn't go: the only ones force quit will touch.
    private var askedAndStillRunning: Set<Int32> = []
    /// Every pid ever sent a quit or force quit, in order (tests and the smoke run check this).
    private var sent: [(kind: String, pid: Int32)] = []

    public init(terminator: AppTerminator, selfPID: Int32 = ProcessInfo.processInfo.processIdentifier,
                ownBundlePath: String? = nil,
                sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.terminator = terminator
        self.selfPID = selfPID
        self.ownBundlePath = ownBundlePath
        self.sleep = sleep
    }

    /// Who was sent what, oldest first: ("quit" | "force", pid).
    public var log: [(kind: String, pid: Int32)] {
        lock.lock(); defer { lock.unlock() }
        return sent
    }

    public func mayForceQuit(_ app: AppMemory) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return askedAndStillRunning.contains(app.pid)
    }

    /// Asks `app` to quit and waits up to `grace` to see whether it did.
    public func quit(_ app: AppMemory, grace: Duration = QuitDesk.grace) async -> QuitOutcome {
        if let why = MemoryExclusions.reason(for: app, selfPID: selfPID, ownBundlePath: ownBundlePath) {
            return .notAllowed(why)
        }
        guard terminator.isRunning(pid: app.pid) else { return .alreadyGone }
        record("quit", app.pid)
        guard terminator.terminate(pid: app.pid) else { return .refused }
        if await waitForExit(app.pid, within: grace) {
            forget(app.pid)
            return .quit
        }
        markStillRunning(app.pid)
        return .stillRunning
    }

    /// Force quits `app`. Only after the user confirmed it, and only if it was asked politely and
    /// is still running; anything else is refused without touching it.
    public func forceQuit(_ app: AppMemory) async -> QuitOutcome {
        if let why = MemoryExclusions.reason(for: app, selfPID: selfPID, ownBundlePath: ownBundlePath) {
            return .notAllowed(why)
        }
        guard mayForceQuit(app) else { return .notAllowed("Ask it to quit first.") }
        guard terminator.isRunning(pid: app.pid) else {
            forget(app.pid)
            return .alreadyGone
        }
        record("force", app.pid)
        guard terminator.forceTerminate(pid: app.pid) else { return .refused }
        if await waitForExit(app.pid, within: Self.forceGrace) {
            forget(app.pid)
            return .quit
        }
        return .stillRunning
    }

    private func waitForExit(_ pid: Int32, within grace: Duration) async -> Bool {
        let polls = max(1, Int(grace / Self.pollInterval))
        for _ in 0..<polls {
            await sleep(Self.pollInterval)
            if !terminator.isRunning(pid: pid) { return true }
        }
        return !terminator.isRunning(pid: pid)
    }

    private func record(_ kind: String, _ pid: Int32) {
        lock.lock(); defer { lock.unlock() }
        sent.append((kind, pid))
    }

    private func markStillRunning(_ pid: Int32) {
        lock.lock(); defer { lock.unlock() }
        askedAndStillRunning.insert(pid)
    }

    private func forget(_ pid: Int32) {
        lock.lock(); defer { lock.unlock() }
        askedAndStillRunning.remove(pid)
    }
}
