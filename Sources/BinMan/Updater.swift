import AppKit
import BinManCore
import Foundation
import os

/// In-app updates, through Sparkle. Sparkle lives in its own library (`BinManUpdates`, embedded in
/// Contents/Frameworks) that this loads with dlopen only when `UpdatePolicy` says this run is the
/// released app someone installed. Every other run (`swift run`, isolation, the smoke run, renders,
/// `--mcp`, `--chat-probe`) never loads Sparkle, so it can't check, download or show anything.
///
/// The feed and the public half of the signing key are in Info.plist (scripts/build-app.sh writes
/// them for release builds only). Sparkle keeps its own settings (check automatically, last check)
/// in the app's preferences.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    /// Decided once, at launch.
    let decision: UpdatePolicy.Decision
    private(set) var started = false
    private(set) var canCheck = false
    private(set) var automaticallyChecks = false
    private(set) var lastCheck: Date?
    /// A newer version Sparkle has found that hasn't been installed, skipped or put off yet: the
    /// menu bar dot and the glance's pill. Kept across launches, and dropped once the running copy
    /// has caught up with it.
    private(set) var waitingVersion: String?
    /// The waiting version was found this session (not carried over from the last): on the street
    /// the van brings its parcel, rather than it already being on the wall.
    private(set) var foundThisSession = false
    private(set) var lastError: String?

    @ObservationIgnored private var api: API?
    /// `--update-test-scheduled` (scripts/update-test.sh): a scheduled check, then the pill, then
    /// "Remind Me Later", each step reported.
    @ObservationIgnored private var scheduledTest = false
    @ObservationIgnored private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "updates")
    private static let waitingKey = "BinManUpdateWaiting"

    var isAvailable: Bool { decision.isActive }

    private init() {
        let bundle = Bundle.main
        decision = UpdatePolicy.decide(bundlePath: bundle.bundleURL.path, bundleID: bundle.bundleIdentifier,
                                       info: bundle.infoDictionary ?? [:], arguments: CommandLine.arguments,
                                       isolated: AppPaths.isIsolated)
        // `--debug-update-waiting 0.99.0`: pretend Sparkle found that, to see the dot and the pill
        // in a development build (clicking them does nothing there).
        #if !BINMAN_RELEASED
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--debug-update-waiting"), i + 1 < args.count {
            waitingVersion = args[i + 1]
            foundThisSession = true
        }
        #endif
    }

    /// The running copy's version ("0.19.0"), or nil for a bare `swift build` binary.
    nonisolated static var runningVersion: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// The app's version, for Settings and About.
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
        let build = info?["CFBundleVersion"] as? String
        return "Version \(short)" + (build.map { " (\($0))" } ?? "")
    }

    /// Once, after launch. Loads Sparkle and starts its schedule, or does nothing at all.
    func start() {
        guard !started else { return }
        guard case .active(let testFeed) = decision else {
            if case .inert(let why) = decision { log.notice("Updates off: \(why, privacy: .public)") }
            return
        }
        guard let api = API.load() else {
            log.error("Updates off: the updater library didn't load")
            lastError = "The updater couldn't be loaded."
            return
        }
        self.api = api
        let ok: Bool
        if let testFeed {
            ok = testFeed.withCString { api.start($0, updaterCallback) }
        } else {
            ok = api.start(nil, updaterCallback)
        }
        guard ok else {
            lastError = "The updater didn't start."
            return
        }
        started = true
        waitingVersion = UpdateNotice.stillWaiting(UserDefaults.standard.string(forKey: Self.waitingKey), running: Self.runningVersion)
        if waitingVersion == nil { UserDefaults.standard.removeObject(forKey: Self.waitingKey) }
        refresh()
        // The end-to-end update test (scripts/update-test.sh): straight to a silent check.
        if testFeed != nil, CommandLine.arguments.contains("--update-test") {
            report("starting the silent check")
            api.checkSilently()
        } else if testFeed != nil, CommandLine.arguments.contains("--update-test-scheduled") {
            scheduledTest = true
            report("starting a scheduled check")
            api.checkScheduled()
        } else if testFeed != nil, CommandLine.arguments.contains("--update-test-window") {
            // The same check a person starts from the menu: Sparkle's window, release notes and all.
            report("opening Sparkle's update window")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { api.checkNow() }
        }
    }

    /// "Check for Updates…", and the dot's pill: Sparkle's own window takes it from here. With an
    /// update waiting from a scheduled check, that's the one it shows.
    func checkNow() {
        guard let api, canCheck else { return }
        api.checkNow()
    }

    func setAutomaticallyChecks(_ on: Bool) {
        guard let api else { return }
        api.setAutomatic(on)
        refresh()
    }

    private func refresh() {
        guard let api else { return }
        automaticallyChecks = api.automatic()
        let seconds = api.lastCheck()
        lastCheck = seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    /// One line about updates, for About and Settings.
    var statusLine: String {
        guard isAvailable else {
            if case .inert(let why) = decision { return "Updates are off: \(why.prefix(1).lowercased() + why.dropFirst())." }
            return ""
        }
        if let waitingVersion { return "Version \(waitingVersion) is available." }
        if let lastError { return lastError }
        let checked = lastCheck.map { "Last checked \(RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: .now))." } ?? "Not checked yet."
        return (automaticallyChecks ? "Checks for updates once a day. " : "Automatic checks are off. ") + checked
    }

    // MARK: Events from Sparkle

    fileprivate func handle(_ event: Int32, _ text: String) -> Int32 {
        switch event {
        case 1: // can check
            canCheck = text == "1"
        case 2: // a scheduled check found one, and left it to us to mention
            setWaiting(text)
            report("update found: \(text)")
            AppModel.shared?.updateFound(text)
            if scheduledTest { Task { await runScheduledTest() } }
        case 7: // installed, skipped or put off
            setWaiting(nil)
            report("update session finished; waiting \(waitingVersion ?? "none"), saved \(savedWaiting ?? "none")")
        case 8: // Sparkle's window is showing it (a check someone asked for)
            setWaiting(text)
            report("update shown: \(text)")
        case 3: // a check finished
            lastError = text.isEmpty ? nil : text
            refresh()
        case 4: // quitting to install
            report("about to install \(text)")
            AppModel.shared?.prepareForUpdate()
        case 5: // busy?
            return AppModel.shared?.mustFinishBeforeUpdating == true ? 1 : 0
        case 6:
            report(text)
        default:
            break
        }
        return 0
    }

    private var savedWaiting: String? { UserDefaults.standard.string(forKey: Self.waitingKey) }

    /// The scheduled-check test, after Sparkle has left the update to us: nothing on screen by
    /// itself, then the pill opens Sparkle's window, then "Remind Me Later" (which ends the session,
    /// reported by the event above).
    private func runScheduledTest() async {
        report("waiting \(waitingVersion ?? "none"), saved \(savedWaiting ?? "none"), can check \(canCheck)")
        try? await Task.sleep(for: .seconds(4))
        if let window = Self.updateWindow() {
            report("an update window opened by itself: \(window.title)")
            return
        }
        report("no update window after 4 s")
        report("clicking the pill")
        checkNow()
        var shown: NSWindow?
        for _ in 0..<30 where shown == nil {
            try? await Task.sleep(for: .milliseconds(500))
            shown = Self.updateWindow()
        }
        guard let shown else {
            report("no update window after clicking the pill")
            return
        }
        report("update window shown: \(shown.title)")
        try? await Task.sleep(for: .seconds(2))
        guard let later = Self.button("Remind Me Later", in: shown.contentView) else {
            report("no Remind Me Later button")
            return
        }
        later.performClick(nil)
        report("pressed Remind Me Later")
    }

    private static func updateWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.title.localizedCaseInsensitiveContains("update") }
    }

    private static func button(_ title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title { return button }
        for sub in view.subviews { if let found = button(title, in: sub) { return found } }
        return nil
    }

    private func setWaiting(_ version: String?) {
        let version = version.flatMap { $0.isEmpty ? nil : $0 }
        if version != nil, version != waitingVersion { foundThisSession = true }
        waitingVersion = version
        if let version { UserDefaults.standard.set(version, forKey: Self.waitingKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.waitingKey) }
    }

    /// Progress, to the log; the update test also reads it from stderr.
    private func report(_ text: String) {
        log.notice("\(text, privacy: .public)")
        if case .active(let testFeed?) = decision, !testFeed.isEmpty {
            FileHandle.standardError.write(Data("BinMan update: \(text)\n".utf8))
        }
    }

    // MARK: The library

    /// The C functions exported by `BinManUpdates` (Sources/BinManUpdates/SparkleBridge.swift).
    private struct API {
        typealias Callback = @convention(c) (Int32, UnsafePointer<CChar>?) -> Int32
        let start: @convention(c) (UnsafePointer<CChar>?, Callback) -> Bool
        let checkNow: @convention(c) () -> Void
        let checkSilently: @convention(c) () -> Void
        let checkScheduled: @convention(c) () -> Void
        let automatic: @convention(c) () -> Bool
        let setAutomatic: @convention(c) (Bool) -> Void
        let lastCheck: @convention(c) () -> Double

        static func load() -> API? {
            guard let frameworks = Bundle.main.privateFrameworksURL else { return nil }
            let path = frameworks.appendingPathComponent("libBinManUpdates.dylib").path
            guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
                let why = dlerror().map { String(cString: $0) } ?? "unknown"
                Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "updates").error("dlopen: \(why, privacy: .private)")
                return nil
            }
            func symbol<T>(_ name: String, as _: T.Type) -> T? {
                dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
            }
            guard let start = symbol("binman_updates_start", as: (@convention(c) (UnsafePointer<CChar>?, Callback) -> Bool).self),
                  let checkNow = symbol("binman_updates_check_now", as: (@convention(c) () -> Void).self),
                  let checkSilently = symbol("binman_updates_check_silently", as: (@convention(c) () -> Void).self),
                  let checkScheduled = symbol("binman_updates_check_scheduled", as: (@convention(c) () -> Void).self),
                  let automatic = symbol("binman_updates_automatic", as: (@convention(c) () -> Bool).self),
                  let setAutomatic = symbol("binman_updates_set_automatic", as: (@convention(c) (Bool) -> Void).self),
                  let lastCheck = symbol("binman_updates_last_check", as: (@convention(c) () -> Double).self)
            else { return nil }
            return API(start: start, checkNow: checkNow, checkSilently: checkSilently, checkScheduled: checkScheduled, automatic: automatic,
                       setAutomatic: setAutomatic, lastCheck: lastCheck)
        }
    }

    /// Whether Sparkle's code is in this process at all (the smoke run checks it never is).
    nonisolated static var sparkleIsLoaded: Bool {
        for i in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(i) else { continue }
            let path = String(cString: name)
            if path.contains("Sparkle.framework") || path.hasSuffix("libBinManUpdates.dylib") { return true }
        }
        return false
    }
}

/// Sparkle calls back on the main thread, through the library's C interface.
private let updaterCallback: @convention(c) (Int32, UnsafePointer<CChar>?) -> Int32 = { event, text in
    let string = text.map { String(cString: $0) } ?? ""
    return MainActor.assumeIsolated { Updater.shared.handle(event, string) }
}
