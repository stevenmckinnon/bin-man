import Foundation
import os

/// Where Bin Man keeps its records, and how it reads and writes them.
public enum SupportFiles {
    /// `~/Library/Application Support/BinMan`, or the `--data-dir` folder (see `AppPaths`).
    public static var defaultDirectory: URL { AppPaths.dataDirectory }
}

/// Versioned JSON files: UTF-8, ISO 8601 dates, sorted keys, written atomically.
/// Every file has a top-level `schemaVersion`; a reader refuses versions it doesn't know.
enum VersionedJSON {
    enum Loaded<T> {
        case missing
        case loaded(T)
        /// Unreadable or from a version we don't understand. The file has been moved aside so the
        /// next save doesn't silently overwrite it.
        case setAside(String)
    }

    private struct Probe: Decodable { let schemaVersion: Int }
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "storage")

    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// `setAside: false` is for readers in another process (the `--mcp` server): they report a
    /// problem but leave the file for the app to deal with.
    static func read<T: Decodable>(_ type: T.Type, from url: URL, version: Int, setAside: Bool = true) -> Loaded<T> {
        guard let data = try? Data(contentsOf: url) else { return .missing }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let problem: String
        do {
            let probe = try decoder.decode(Probe.self, from: data)
            if probe.schemaVersion == version {
                return .loaded(try decoder.decode(T.self, from: data))
            }
            problem = "schema version \(probe.schemaVersion), expected \(version)"
        } catch {
            problem = error.localizedDescription
        }
        guard setAside else { return .setAside(problem) }
        // Keep the original for a human to look at rather than overwrite it on the next save.
        let aside = url.deletingPathExtension()
            .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        log.error("Set aside \(url.lastPathComponent, privacy: .public): \(problem, privacy: .private)")
        return .setAside(problem)
    }
}

/// True if something (even a dangling link) is at this path. `FileManager.fileExists` follows links.
public func somethingExists(atPath path: String) -> Bool {
    var st = stat()
    return lstat(path, &st) == 0
}
