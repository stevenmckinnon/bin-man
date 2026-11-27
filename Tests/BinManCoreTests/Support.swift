import Foundation
@testable import BinManCore

/// A throwaway folder for one test. Everything a test touches lives inside it.
final class TempDir {
    let url: URL

    init() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("BinManTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // Resolved, so paths compare equal to what PathPolicy hands back (/var → /private/var).
        url = URL(fileURLWithPath: PathPolicy.realPath(base.path) ?? base.path, isDirectory: true)
    }

    deinit {
        // Undo any chmod 000 a test left behind, or the cleanup can't get in.
        if let e = FileManager.default.enumerator(atPath: url.path) {
            while let sub = e.nextObject() as? String {
                chmod(url.appendingPathComponent(sub).path, 0o755)
            }
        }
        chmod(url.path, 0o755)
        try? FileManager.default.removeItem(at: url)
    }

    func path(_ relative: String) -> URL { url.appendingPathComponent(relative) }

    @discardableResult
    func dir(_ relative: String) throws -> URL {
        let u = path(relative)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// A file of real (not sparse) bytes, optionally backdated.
    @discardableResult
    func file(_ relative: String, bytes: Int = 4096, modified: Date? = nil) throws -> URL {
        let u = path(relative)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: u)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: u.path) }
        return u
    }

    func link(_ relative: String, to target: URL) throws {
        let u = path(relative)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: u, withDestinationURL: target)
    }

    func exists(_ relative: String) -> Bool {
        var st = stat()
        return lstat(path(relative).path, &st) == 0
    }
}

/// Dates are saved as ISO 8601 without fractions, so round-trip tests use a whole second.
let wholeSecond = Date(timeIntervalSince1970: 1_800_000_000)

func daysAgo(_ days: Double) -> Date { Date().addingTimeInterval(-days * 86_400) }

func bin(_ id: String, _ sources: [CleanupSource], isTrash: Bool = false) -> CleanupCategory {
    CleanupCategory(id: id, name: id, shortName: id, detail: "", quip: "", symbol: "trash",
                    safety: .safe, sources: sources, isTrash: isTrash)
}

func collect(_ scanner: DiskScanner) async -> [String: ScanResult] {
    var out: [String: ScanResult] = [:]
    for await event in scanner.scan() {
        if case .finished(let r) = event { out[r.id] = r }
    }
    return out
}

/// A preferences suite that lives in a temporary folder, as an absolute path, so tests never leave
/// plists behind in ~/Library/Preferences (a named suite does, even after removePersistentDomain).
func testDefaultsSuite() -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("binman-defaults-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("prefs.plist").path
}
