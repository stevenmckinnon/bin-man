import AppKit
import BinManCore
import Foundation

/// Where the Memory panel gets its figures and who it asks to quit things. Live on a real run;
/// a fixture (and a terminator that only pretends) for the smoke run, renders and isolated
/// instances, so nothing real is ever quit while developing.
struct MemorySources: Sendable {
    var reader: MemoryReader
    var table: ProcessTable
    /// The running apps, from `NSRunningApplication` (main thread).
    var apps: @MainActor @Sendable () -> [RunningAppInfo]
    var terminator: AppTerminator
    var installed: Int64
    /// Change events from the system (live only). Fixtures change pressure by hand.
    var watchesSystem: Bool
    /// What the terminator is: "system" or "fake". Logged, and checked by the smoke run.
    var terminatorKind: String

    /// The real Mac. The terminator is real only in a non-isolated run: any test instance
    /// (`--data-dir`) gets the fake one even with real figures.
    static func live() -> MemorySources {
        let terminator: AppTerminator = AppPaths.isIsolated ? FakeTerminator(world: nil) : SystemTerminator()
        return MemorySources(reader: SystemMemoryReader(), table: SystemProcessTable(), apps: { RunningApps.current() },
                             terminator: terminator, installed: SystemMemoryReader.installedMemory() ?? 8 << 30,
                             watchesSystem: true, terminatorKind: AppPaths.isIsolated ? "fake (isolated run)" : "system")
    }

    static func fixture(_ world: MemoryFixtureWorld) -> MemorySources {
        MemorySources(reader: world, table: world, apps: { world.apps() }, terminator: FakeTerminator(world: world),
                      installed: world.installed, watchesSystem: false, terminatorKind: "fake (fixture)")
    }
}

/// `NSRunningApplication`, as the census wants it.
@MainActor
enum RunningApps {
    /// Bundle URL → real path, so `/Applications/Safari.app` (a link into the Safari cryptex)
    /// matches the path the kernel reports for its processes.
    private static var realPaths: [String: String] = [:]

    static func current() -> [RunningAppInfo] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let url = app.bundleURL else { return nil }
            let raw = url.path
            let path: String
            if let known = realPaths[raw] { path = known } else {
                path = PathPolicy.realPath(raw) ?? raw
                realPaths[raw] = path
            }
            let kind: RunningAppInfo.Kind = switch app.activationPolicy {
            case .regular: .regular
            case .accessory: .menuBar
            default: .background
            }
            return RunningAppInfo(pid: app.processIdentifier, bundlePath: path, bundleID: app.bundleIdentifier,
                                  name: app.localizedName ?? (url.deletingPathExtension().lastPathComponent),
                                  launched: app.launchDate, isActive: app.isActive, isHidden: app.isHidden, kind: kind)
        }
    }
}

/// The real thing: asks through `NSRunningApplication`, like the Dock's Quit and Force Quit.
struct SystemTerminator: AppTerminator {
    func terminate(pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.terminate() ?? false
    }

    func forceTerminate(pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.forceTerminate() ?? false
    }

    /// `kill(pid, 0)` sends nothing; it only asks whether the process is still there.
    func isRunning(pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}

/// Pretends to quit things. With a world, it acts on the fixture (an app that "quits" leaves the
/// table); without one (an isolated run on real figures) it only records what it was asked and
/// reports everything as still running, so nothing real is touched.
final class FakeTerminator: AppTerminator, @unchecked Sendable {
    private let world: MemoryFixtureWorld?
    private let lock = NSLock()
    private var calls: [(kind: String, pid: Int32)] = []

    init(world: MemoryFixtureWorld?) {
        self.world = world
    }

    /// Everything it was asked, oldest first.
    var log: [(kind: String, pid: Int32)] {
        lock.lock(); defer { lock.unlock() }
        return calls
    }

    private func note(_ kind: String, _ pid: Int32) {
        lock.lock(); defer { lock.unlock() }
        calls.append((kind, pid))
    }

    func terminate(pid: Int32) -> Bool {
        note("quit", pid)
        guard let world else { return true }
        return world.politeQuit(pid)
    }

    func forceTerminate(pid: Int32) -> Bool {
        note("force", pid)
        guard let world else { return true }
        world.remove(pid)
        return true
    }

    func isRunning(pid: Int32) -> Bool {
        guard let world else { return pid > 0 }
        return world.isRunning(pid)
    }
}

/// A pretend Mac for the Memory panel: a process table, running apps and a pressure level, all
/// changeable by the smoke run. Thread-safe (the census runs off the main thread).
final class MemoryFixtureWorld: MemoryReader, ProcessTable, @unchecked Sendable {
    /// How a fixture app answers a polite quit.
    enum Behaviour: Sendable { case quits, asksToSave, refuses }

    private let lock = NSLock()
    private var processTable: [ProcessRecord]
    private var running: [RunningAppInfo]
    private var behaviours: [Int32: Behaviour]
    private var pressure: MemoryPressureLevel
    let installed: Int64
    let now: Date

    init(now: Date = Date(), level: MemoryPressureLevel = .normal) {
        self.now = now
        pressure = level
        installed = 16 << 30
        let uid = getuid()
        let gb: Int64 = 1 << 30, mb: Int64 = 1 << 20
        var table: [ProcessRecord] = []
        var apps: [RunningAppInfo] = []
        func app(_ pid: Int32, _ name: String, _ bundle: String, _ id: String, _ main: Int64, days: Double,
                 helpers: [(String, Int64)] = [], active: Bool = false, kind: RunningAppInfo.Kind = .regular) {
            let launched = now.addingTimeInterval(-days * 86_400)
            table.append(ProcessRecord(pid: pid, ppid: 1, uid: uid, path: "\(bundle)/Contents/MacOS/\(name)", footprint: main, started: launched))
            for (i, helper) in helpers.enumerated() {
                table.append(ProcessRecord(pid: pid * 100 + Int32(i), ppid: pid, uid: uid, path: "\(bundle)\(helper.0)",
                                           footprint: helper.1, started: launched))
            }
            apps.append(RunningAppInfo(pid: pid, bundlePath: bundle, bundleID: id, name: name, launched: launched,
                                       isActive: active, kind: kind))
        }
        let renderer = "/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        app(501, "Google Chrome", "/Applications/Google Chrome.app", "com.google.Chrome", 600 * mb, days: 4.2,
            helpers: (0..<40).map { _ in (renderer, 215 * mb) })
        app(502, "Slack", "/Applications/Slack.app", "com.tinyspeck.slackmacgap", 300 * mb, days: 0.4,
            helpers: [("/Contents/Frameworks/Slack Helper (Renderer).app/Contents/MacOS/Slack Helper (Renderer)", 700 * mb),
                      ("/Contents/Frameworks/Slack Helper (GPU).app/Contents/MacOS/Slack Helper (GPU)", 180 * mb),
                      ("/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper", 90 * mb)])
        app(503, "Xcode", "/Applications/Xcode.app", "com.apple.dt.Xcode", 2 * gb + 300 * mb, days: 0.1, active: true)
        app(504, "Preview", "/System/Applications/Preview.app", "com.apple.Preview", 380 * mb, days: 1.5)
        app(505, "Notes", "/System/Applications/Notes.app", "com.apple.Notes", 240 * mb, days: 6)
        app(506, "Pages", "/Applications/Pages.app", "com.apple.iWork.Pages", 410 * mb, days: 0.05)
        // Never listed: Finder, Bin Man, a helper left behind by a browser that's gone, a daemon-ish tool.
        app(510, "Finder", "/System/Library/CoreServices/Finder.app", "com.apple.finder", 150 * mb, days: 6)
        table.append(ProcessRecord(pid: 520, ppid: 1, uid: uid, path: "/opt/homebrew/bin/node", footprint: 320 * mb, started: now))
        table.append(ProcessRecord(pid: 521, ppid: 1, uid: uid,
                                   path: "/Applications/Brave Browser.app/Contents/Frameworks/Brave Helper.app/Contents/MacOS/Brave Helper",
                                   footprint: 90 * mb, started: now))
        table.append(ProcessRecord(pid: 522, ppid: 1, uid: uid, path: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter",
                                   footprint: 60 * mb, started: now))
        processTable = table
        running = apps
        behaviours = [501: .quits, 502: .asksToSave, 503: .quits, 504: .quits, 505: .refuses, 506: .quits]
    }

    // MARK: The smoke run's levers

    func setLevel(_ level: MemoryPressureLevel) {
        lock.lock(); defer { lock.unlock() }
        pressure = level
    }

    func setBehaviour(_ pid: Int32, _ behaviour: Behaviour) {
        lock.lock(); defer { lock.unlock() }
        behaviours[pid] = behaviour
    }

    /// Makes an app's own process grow (or shrink) by `bytes`.
    func grow(_ pid: Int32, by bytes: Int64) {
        lock.lock(); defer { lock.unlock() }
        if let i = processTable.firstIndex(where: { $0.pid == pid }) { processTable[i].footprint += bytes }
    }

    /// A process running from somewhere (the smoke run's fixture app being "open").
    func addProcess(_ pid: Int32, path: String, behaviour: Behaviour = .quits) {
        lock.lock(); defer { lock.unlock() }
        processTable.append(ProcessRecord(pid: pid, ppid: 1, uid: getuid(), path: path, footprint: 50 << 20, started: now))
        behaviours[pid] = behaviour
    }

    func setActive(_ pid: Int32) {
        lock.lock(); defer { lock.unlock() }
        for i in running.indices { running[i].isActive = running[i].pid == pid }
    }

    // MARK: Pretend quitting

    func politeQuit(_ pid: Int32) -> Bool {
        lock.lock()
        let behaviour = behaviours[pid] ?? .quits
        lock.unlock()
        switch behaviour {
        case .quits: remove(pid); return true
        case .asksToSave: return true
        case .refuses: return false
        }
    }

    func remove(_ pid: Int32) {
        lock.lock(); defer { lock.unlock() }
        processTable.removeAll { $0.pid == pid || $0.ppid == pid }
        running.removeAll { $0.pid == pid }
    }

    func isRunning(_ pid: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return processTable.contains { $0.pid == pid }
    }

    // MARK: Sources

    func apps() -> [RunningAppInfo] {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    func processes() -> [ProcessRecord] {
        lock.lock(); defer { lock.unlock() }
        return processTable
    }

    func level() -> MemoryPressureLevel? {
        lock.lock(); defer { lock.unlock() }
        return pressure
    }

    func read() -> MemoryReading? {
        lock.lock(); defer { lock.unlock() }
        let gb: Int64 = 1 << 30
        let breakdown: MemoryBreakdown = switch pressure {
        case .normal: MemoryBreakdown(physical: installed, app: 7 * gb, wired: 2 * gb, compressed: gb / 2, cachedFiles: 5 * gb,
                                      free: installed - 7 * gb - 2 * gb - gb / 2 - 5 * gb)
        case .warning: MemoryBreakdown(physical: installed, app: 10 * gb, wired: 2 * gb, compressed: 2 * gb, cachedFiles: 1_700 << 20,
                                       free: 300 << 20, swapUsed: 1 * gb, swapTotal: 2 * gb)
        case .critical: MemoryBreakdown(physical: installed, app: 10 * gb + gb / 2, wired: 2 * gb, compressed: 3 * gb,
                                        cachedFiles: 400 << 20, free: 100 << 20, swapUsed: 6 * gb, swapTotal: 7 * gb)
        }
        return MemoryReading(level: pressure, breakdown: breakdown, takenAt: Date())
    }
}
