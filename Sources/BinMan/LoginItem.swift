import BinManCore
import Foundation
import Observation
import os
import ServiceManagement

/// "Open at login", through `SMAppService.mainApp`. Off unless the user turns it on.
@MainActor
@Observable
final class LoginItem {
    enum State: Equatable {
        case off
        case on
        /// Registered, but the user has to allow it in System Settings → General → Login Items.
        case needsApproval
        /// Not running from an app bundle (a development run), so there's nothing to register.
        case unavailable
    }

    private(set) var state: State = .off
    private(set) var lastError: String?
    @ObservationIgnored private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "login-item")

    init() { refresh() }

    func refresh() {
        // A test instance (`--data-dir`) must never register itself as the user's login item.
        guard Bundle.main.bundleURL.pathExtension == "app", !AppPaths.isIsolated else {
            state = .unavailable
            return
        }
        switch SMAppService.mainApp.status {
        case .enabled: state = .on
        case .requiresApproval: state = .needsApproval
        case .notRegistered: state = .off
        // macOS reports "not found" for an app that has simply never been registered (seen on the
        // released app). That isn't "can't": registering is what makes it found. Treat it as off
        // and let `set(true)` try; if macOS really refuses, the error is shown.
        case .notFound: state = .off
        @unknown default: state = .off
        }
    }

    func set(_ on: Bool) {
        guard state != .unavailable else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            lastError = nil
            log.notice("Open at login \(on ? "on" : "off", privacy: .public)")
        } catch {
            lastError = error.localizedDescription
            log.error("Couldn't change open at login: \(error.localizedDescription, privacy: .private)")
        }
        refresh()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
