import Foundation
import os

/// Reading a folder's names for anything that looks around (the bins' folders, projects, leftovers,
/// head office's tools): never a folder kept in the cloud, since listing one downloads it, and never
/// touching access times.
enum QuietFolder {
    enum Problem: Error { case cloud }

    /// Tests: told of every folder about to be opened, by any of the walks.
    static let opened = OSAllocatedUnfairLock<(@Sendable (String) -> Void)?>(initialState: nil)

    static func note(_ path: String) {
        if let hook = opened.withLock({ $0 }) { hook(path) }
    }

    static func names(_ path: String) throws -> [String] {
        if isDataless(path) { throw Problem.cloud }
        note(path)
        return try quietly { try FileManager.default.contentsOfDirectory(atPath: path) }
    }

    /// Kept in the cloud, with nothing of it here.
    static func isDataless(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && st.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// Runs `body` with this thread set never to download, change an access time or mount anything,
    /// and puts it back after (it may be a shared thread).
    static func quietly<T>(_ body: () throws -> T) rethrows -> T {
        let settings: [(type: Int32, value: Int32)] = [
            (IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_MATERIALIZE_DATALESS_FILES_OFF),
            (IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_ATIME_UPDATES_OFF),
            (IOPOL_TYPE_VFS_TRIGGER_RESOLVE, IOPOL_VFS_TRIGGER_RESOLVE_OFF),
        ]
        var before: [Int32] = []
        for setting in settings {
            before.append(getiopolicy_np(setting.type, IOPOL_SCOPE_THREAD))
            _ = setiopolicy_np(setting.type, IOPOL_SCOPE_THREAD, setting.value)
        }
        defer {
            for (setting, old) in zip(settings, before) where old >= 0 { _ = setiopolicy_np(setting.type, IOPOL_SCOPE_THREAD, old) }
        }
        return try body()
    }
}
