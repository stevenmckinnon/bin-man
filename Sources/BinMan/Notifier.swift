import AppKit
import BinManCore
import Foundation
import Observation
import os
import UserNotifications

/// Bin Man's notifications: asking permission, posting in his voice, and handing taps on them back
/// to the app. Without an app bundle (`swift run`, offscreen renders) there's no notification
/// centre to talk to, so everything here quietly does nothing and says so in `status`.
@MainActor
@Observable
final class Notifier: NSObject {
    enum Status: Equatable {
        /// Not running from an app bundle.
        case unavailable
        case notDetermined
        case denied
        case allowed
    }

    enum Kind: String {
        /// The evening before.
        case reminder
        /// On the day, asking: "Collect now" / "Not today".
        case binDay
        /// After a collection: "Put it back".
        case result
        /// Anything else ("nothing out", "still here").
        case info
        /// Memory turned critical (only if the user asked for it): opens the Memory panel.
        case memory
        /// The disk is nearly full (once, until it recovers): opens the kerb or the street.
        case space
    }

    /// What the user did with a notification.
    enum Response {
        /// Clicked the notification itself.
        case opened(Kind)
        case collectNow
        case notToday
        case putBack(UUID)
    }

    private(set) var status: Status = .notDetermined
    @ObservationIgnored var onResponse: ((Response) -> Void)?

    @ObservationIgnored private let center: UNUserNotificationCenter?
    @ObservationIgnored private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "notifications")

    private enum Action {
        static let collect = "collect"
        static let notToday = "notToday"
        static let putBack = "putBack"
    }

    private nonisolated static let haulKey = "haulID"

    override init() {
        // UNUserNotificationCenter.current() crashes outright in a process without a bundle.
        // An isolated test instance (`--data-dir`) never posts real notifications either.
        center = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil && !AppPaths.isIsolated
            ? UNUserNotificationCenter.current() : nil
        super.init()
        guard let center else {
            status = .unavailable
            return
        }
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Kind.reminder.rawValue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Kind.binDay.rawValue, actions: [
                UNNotificationAction(identifier: Action.collect, title: "Collect now", options: []),
                UNNotificationAction(identifier: Action.notToday, title: "Not today", options: []),
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: Kind.result.rawValue, actions: [
                UNNotificationAction(identifier: Action.putBack, title: "Put it back", options: []),
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: Kind.info.rawValue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Kind.memory.rawValue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Kind.space.rawValue, actions: [], intentIdentifiers: []),
        ])
        Task { await refresh() }
    }

    /// Re-reads the permission; the user can change it in System Settings at any time.
    func refresh() async {
        guard let center else { return }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: status = .notDetermined
        case .denied: status = .denied
        default: status = .allowed
        }
    }

    /// Asks macOS. Only call after the user has seen the pre-prompt and agreed.
    @discardableResult
    func requestAuthorization() async -> Bool {
        guard let center else { return false }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            log.notice("Notification permission \(granted ? "granted" : "refused", privacy: .public)")
        } catch {
            log.error("Couldn't ask for notifications: \(error.localizedDescription, privacy: .private)")
        }
        await refresh()
        return status == .allowed
    }

    /// Posts (or replaces: one of each kind at a time) a notification. Does nothing without permission.
    func post(_ note: Voice.Note, kind: Kind, haulID: UUID? = nil, sound: Bool) {
        guard let center else {
            log.notice("Would notify (\(kind.rawValue, privacy: .public)): \(note.title, privacy: .public): \(note.body, privacy: .private)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.body
        content.categoryIdentifier = kind.rawValue
        if let haulID { content.userInfo = [Self.haulKey: haulID.uuidString] }
        if sound { content.sound = .default }
        let request = UNNotificationRequest(identifier: kind.rawValue, content: content, trigger: nil)
        let log = log
        Task {
            await refresh()
            guard status == .allowed else {
                log.notice("Notifications are off; not posting \(kind.rawValue, privacy: .public)")
                return
            }
            do { try await center.add(request) } catch {
                log.error("Couldn't post: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Takes back the bin-day question once it's been answered some other way (collected from the window).
    func withdraw(_ kind: Kind) {
        center?.removeDeliveredNotifications(withIdentifiers: [kind.rawValue])
    }

    func openSystemSettings() {
        // The Notifications pane; macOS scrolls to the app when it can.
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension Notifier: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show it even when Bin Man is in front: bin day matters more than the app being active.
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        let haul = (response.notification.request.content.userInfo[Self.haulKey] as? String).flatMap(UUID.init(uuidString:))
        Task { @MainActor in
            let kind = Kind(rawValue: category) ?? .info
            let answer: Response?
            switch action {
            case Action.collect: answer = .collectNow
            case Action.notToday: answer = .notToday
            case Action.putBack: answer = haul.map { .putBack($0) }
            case UNNotificationDefaultActionIdentifier: answer = .opened(kind)
            default: answer = nil
            }
            if let answer { self.onResponse?(answer) }
            completionHandler()
        }
    }
}
