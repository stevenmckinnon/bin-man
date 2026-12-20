import AppKit
import Sparkle

// Sparkle, behind a small C interface. The app never links this library: `Updater` (in the app)
// loads it with dlopen from Contents/Frameworks, only in a built, released copy, and only after
// deciding updates apply to this run. So `BinMan --mcp`, `swift run`, the tests and every dev
// flag never load Sparkle.
//
// Everything here runs on the main thread (the app calls in from the main actor, and Sparkle calls
// its delegates on the main thread).

/// Events sent to the app. Raw values are the C interface; keep them in step with `Updater.Event`.
enum BridgeEvent: Int32 {
    /// `canCheckForUpdates` changed; text "1" or "0".
    case canCheckChanged = 1
    /// A scheduled check found an update and left it to the app to mention (the menu bar dot, the
    /// glance, his line); text is its version ("0.11.0"). Sparkle's window waits until asked for.
    case updateFound = 2
    /// A check finished; text is empty, or the error's description.
    case checkFinished = 3
    /// The app is about to quit so the update can be installed.
    case willInstall = 4
    /// Asked before relaunching: return 1 if the app is in the middle of something that mustn't be
    /// cut short (a collection), and it will be asked again a second later.
    case isBusy = 5
    /// Progress notes for the developer test (`--update-test`): text says what happened.
    case log = 6
    /// The update session ended: installed, skipped, or "Remind Me Later". Nothing's waiting now.
    case sessionFinished = 7
    /// Sparkle's window is showing an update itself (a check someone started); text is its version.
    case updateShown = 8
}

typealias BridgeCallback = @convention(c) (Int32, UnsafePointer<CChar>?) -> Int32

@MainActor
final class SparkleBridge: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static var shared: SparkleBridge?

    private let callback: BridgeCallback
    /// The developer test's feed (a local server), or nil for the real one in Info.plist.
    private let testFeed: String?
    private var controller: SPUStandardUpdaterController!
    private var observation: NSKeyValueObservation?
    private var waitingToRelaunch: Timer?

    init(callback: BridgeCallback, testFeed: String?) {
        self.callback = callback
        self.testFeed = testFeed
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    }

    var updater: SPUUpdater { controller.updater }

    func start() -> Bool {
        do {
            try updater.start()
        } catch {
            send(.log, "Sparkle didn't start: \(error.localizedDescription)")
            return false
        }
        observation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let can = updater.canCheckForUpdates
            MainActor.assumeIsolated { _ = self?.send(.canCheckChanged, can ? "1" : "0") }
        }
        return true
    }

    func checkNow() { controller.checkForUpdates(nil) }

    /// The developer test: find, download and verify in the background, then install at once
    /// without any window (see `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)`).
    func checkSilently() {
        updater.automaticallyDownloadsUpdates = true
        send(.log, "silent check against \(updater.feedURL?.absoluteString ?? "no feed")")
        updater.checkForUpdatesInBackground()
    }

    /// The developer test of a scheduled check: what the daily check does, with nothing downloaded
    /// ahead of being asked, so the update is left to the app to mention.
    func checkScheduled() {
        updater.automaticallyDownloadsUpdates = false
        send(.log, "scheduled check against \(updater.feedURL?.absoluteString ?? "no feed")")
        updater.checkForUpdatesInBackground()
    }

    @discardableResult
    private func send(_ event: BridgeEvent, _ text: String = "") -> Int32 {
        text.withCString { callback(event.rawValue, $0) }
    }

    // MARK: SPUUpdaterDelegate

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        MainActor.assumeIsolated { testFeed }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { _ = send(.log, "found a valid update: \(version) (build \(item.versionString))") }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        let text = (error as NSError).localizedDescription
        MainActor.assumeIsolated { _ = send(.log, "no update: \(text)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        MainActor.assumeIsolated { _ = send(.log, "downloaded \(item.displayVersionString)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        MainActor.assumeIsolated { _ = send(.log, "extracted \(item.displayVersionString)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
        let text = (error as NSError).localizedDescription
        MainActor.assumeIsolated { _ = send(.log, "download failed: \(text)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        let ns = error as NSError
        let text = "\(ns.localizedDescription) [\(ns.domain) \(ns.code)]" + ((ns.userInfo[NSUnderlyingErrorKey] as? NSError).map { " underlying: \($0.localizedDescription)" } ?? "")
        MainActor.assumeIsolated { _ = send(.log, "aborted: \(text)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        let text = error.map { ($0 as NSError).localizedDescription } ?? ""
        MainActor.assumeIsolated { _ = send(.checkFinished, text) }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        MainActor.assumeIsolated { _ = send(.willInstall, item.displayVersionString) }
    }

    /// The developer test installs the moment the download is verified. A real copy lets Sparkle
    /// carry on as usual (the person is asked, or it installs when they next quit).
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated {
            guard testFeed != nil else { return false }
            send(.log, "ready to install \(item.displayVersionString); installing now")
            send(.willInstall, item.displayVersionString)
            immediateInstallHandler()
            return true
        }
    }

    /// Never cut a collection short: the relaunch waits until the lorry's back.
    nonisolated func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                             untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated {
            send(.willInstall, item.displayVersionString)
            guard send(.isBusy) == 1 else { return false }
            waitingToRelaunch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.send(.isBusy) != 1 else { return }
                    timer.invalidate()
                    self.waitingToRelaunch = nil
                    installHandler()
                }
            }
            return true
        }
    }

    /// The developer test runs an isolated copy; the new version would start without the test's
    /// `--data-dir` and open the real records. So the test installs and stops; it then starts the
    /// installed copy itself, isolated.
    nonisolated func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        MainActor.assumeIsolated {
            if testFeed != nil { send(.log, "installed; not relaunching (developer test)") }
            return testFeed == nil
        }
    }

    // MARK: SPUStandardUserDriverDelegate

    /// Bin Man spends a lot of time with no window, in the menu bar: a scheduled check never puts
    /// a window in front of whatever someone's doing. The app shows a dot on the menu bar icon and
    /// a pill in the glance instead, and Sparkle's window opens when one is clicked (`checkNow`
    /// brings the waiting update into focus).
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                               state: SPUUserUpdateState) {
        let version = update.displayVersionString
        MainActor.assumeIsolated { _ = send(handleShowingUpdate ? .updateShown : .updateFound, version) }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { _ = send(.sessionFinished) }
    }
}

// MARK: - The C interface (looked up by name with dlsym; see Updater.swift)

@_cdecl("binman_updates_start")
public func binmanUpdatesStart(_ testFeed: UnsafePointer<CChar>?, _ callback: @escaping @convention(c) (Int32, UnsafePointer<CChar>?) -> Int32) -> Bool {
    MainActor.assumeIsolated {
        guard SparkleBridge.shared == nil else { return true }
        let bridge = SparkleBridge(callback: callback, testFeed: testFeed.map { String(cString: $0) })
        guard bridge.start() else { return false }
        SparkleBridge.shared = bridge
        return true
    }
}

@_cdecl("binman_updates_check_now")
public func binmanUpdatesCheckNow() {
    MainActor.assumeIsolated { SparkleBridge.shared?.checkNow() }
}

@_cdecl("binman_updates_check_silently")
public func binmanUpdatesCheckSilently() {
    MainActor.assumeIsolated { SparkleBridge.shared?.checkSilently() }
}

@_cdecl("binman_updates_check_scheduled")
public func binmanUpdatesCheckScheduled() {
    MainActor.assumeIsolated { SparkleBridge.shared?.checkScheduled() }
}

@_cdecl("binman_updates_automatic")
public func binmanUpdatesAutomatic() -> Bool {
    MainActor.assumeIsolated { SparkleBridge.shared?.updater.automaticallyChecksForUpdates ?? false }
}

@_cdecl("binman_updates_set_automatic")
public func binmanUpdatesSetAutomatic(_ on: Bool) {
    MainActor.assumeIsolated { SparkleBridge.shared?.updater.automaticallyChecksForUpdates = on }
}

/// Seconds since 1970 of the last check, or 0 for never.
@_cdecl("binman_updates_last_check")
public func binmanUpdatesLastCheck() -> Double {
    MainActor.assumeIsolated { SparkleBridge.shared?.updater.lastUpdateCheckDate?.timeIntervalSince1970 ?? 0 }
}
