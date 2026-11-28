import BinManCore
import Foundation
import os

/// The smoke run's stand-ins for what it can't make real without sudo: a folder owned by root,
/// macOS's container guard (on or off), and a Trash that refuses one thing the way macOS does.
final class SmokeMoveFacts: MoveFacts, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (fda: true, system: Set<String>()))
    let guardedRoots: [String]

    init(home: URL) {
        let h = PathPolicy.realPath(home.path) ?? home.path
        guardedRoots = [h + "/Library/Containers", h + "/Library/Group Containers"]
    }

    func setFullDiskAccess(_ on: Bool) { state.withLock { $0.fda = on } }
    func markSystem(_ path: String) { state.withLock { _ = $0.system.insert(path.lowercased()) } }
    func clearSystem() { state.withLock { $0.system = [] } }

    var hasFullDiskAccess: Bool { state.withLock { $0.fda } }

    func isGuarded(_ path: String) -> Bool { guardedRoots.contains { path.lowercased().hasPrefix($0.lowercased() + "/") } }

    func hold(for path: String) -> HoldReason? {
        let lower = path.lowercased()
        // Root-owned by name (the fixture's), or by what the user marked during the run.
        if lower.contains("binman-e2e-system") || state.withLock({ $0.system.contains(lower) }) { return .system }
        if isGuarded(path), !hasFullDiskAccess { return .needsFullDiskAccess }
        return SystemMoveFacts.systemHold(path) ? .system : nil
    }
}

/// The real Trash, except for things named `binman-e2e-stuck`: those are refused with exactly the
/// error macOS gave the owner for a guarded container (Cocoa 513 over OSStatus -5000).
struct SmokeTrasher: Trasher {
    static let refusal = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [
        NSLocalizedDescriptionKey: "“binman-e2e-stuck” couldn’t be moved to the trash because you don’t have permission to access it.",
        NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -5000),
    ])

    func trash(_ url: URL) throws -> URL? {
        if url.lastPathComponent.hasPrefix("binman-e2e-stuck") { throw Self.refusal }
        return try SystemTrasher().trash(url)
    }
}
