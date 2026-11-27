import AppKit
import BinManCore
import os

/// One Bin Man per data folder (see `InstanceLock`). A second copy brings the first one forward
/// and quits before it opens any store.
enum SingleInstance {
    private nonisolated(unsafe) static var lock: InstanceLock?
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "app")

    static func claim() {
        switch InstanceLock.acquire(in: AppPaths.dataDirectory) {
        case .acquired(let held):
            lock = held
        case .heldBy(let pid):
            log.notice("Another Bin Man (pid \(pid ?? -1)) is using this data folder; bringing it forward")
            if let pid, let other = NSRunningApplication(processIdentifier: pid) {
                other.activate()
            }
            exit(0)
        case .unavailable(let why):
            log.error("No single-instance guard: \(why, privacy: .private)")
        }
    }
}
