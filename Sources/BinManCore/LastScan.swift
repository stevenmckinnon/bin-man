import Foundation
import os

/// The last completed scan, saved so the street is full the moment the app opens and so other
/// processes (the `--mcp` server) can describe the disk without scanning again.
///
/// File: `~/Library/Application Support/BinMan/last-scan.json`, UTF-8 JSON, written atomically.
///
/// Schema version 1:
/// ```
/// {
///   "schemaVersion": 1,
///   "savedAt": "2026-11-27T13:00:00Z",          // ISO 8601, UTC
///   "bins": [{
///     "id": "caches",                           // stable bin id (see CleanupCategory.catalog)
///     "name": "App caches",
///     "safety": "safe",                         // "safe" | "review" | "caution"
///     "isTrash": false,                         // true: binning deletes for good
///     "scannedAt": "2026-11-27T12:59:58Z",
///     "totalBytes": 123456,                     // bytes on disk, sum of items
///     "note": "Nothing here. Nice and tidy.",   // why the bin is empty; key absent when not empty
///     "unreadableSources": ["backups.ios"],     // source ids macOS wouldn't let us read
///     "sources": [{ "id": "caches.library", "name": "App caches",
///                   "root": "/Users/me/Library/Caches", "totalBytes": 123456 }],
///     "items": [{ "path": "/Users/me/Library/Caches/foo", "bytes": 1234,
///                 "modified": "2026-01-01T00:00:00Z",   // key absent when unknown
///                 "sourceID": "caches.library",        // biggest first
///                 "project": { "project": "/Users/me/Developer/app", "lastWorked": "…",   // "Old projects"
///                              "relative": "node_modules", "reason": "npm packages. …" },  // only (0.13)
///                 "leftover": { "app": "com.acme.Gone", "appName": "Gone", "kind": "caches",
///                               "rebuildable": true } }]   // "Moved out" only (0.14)
///   }]
/// }
/// ```
/// Optional values are left out rather than written as null. Readers must ignore unknown keys and refuse a `schemaVersion` they don't know. Additive
/// changes keep the version; anything that changes the meaning of a field bumps it.
public struct LastScanFile: Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public struct Bin: Codable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let safety: Safety
        public let isTrash: Bool
        public let scannedAt: Date
        public let totalBytes: Int64
        public let note: String?
        public let unreadableSources: [String]
        public let sources: [Source]
        public let items: [Item]
    }

    public struct Source: Codable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let root: String
        public let totalBytes: Int64
    }

    public struct Item: Codable, Sendable, Equatable {
        public let path: String
        public let bytes: Int64
        public let modified: Date?
        public let sourceID: String
        /// Items of the "Old projects" bin: the project they're in (added in 0.13; absent otherwise).
        public var project: ScanItem.ProjectDetail?
        /// Items of the "Moved out" bin: the app they're from (added in 0.14; absent otherwise).
        public var leftover: ScanItem.LeftoverDetail?
    }

    public let schemaVersion: Int
    public let savedAt: Date
    public let bins: [Bin]

    public init(results: [ScanResult], savedAt: Date = Date()) {
        schemaVersion = Self.currentVersion
        self.savedAt = savedAt
        bins = results.map { result in
            Bin(
                id: result.category.id,
                name: result.category.name,
                safety: result.category.safety,
                isTrash: result.category.isTrash,
                scannedAt: result.scannedAt,
                totalBytes: result.totalBytes,
                note: result.note,
                unreadableSources: result.unreadableSourceIDs,
                sources: result.category.sources.map { source in
                    Source(id: source.id, name: source.name, root: source.root.path,
                           totalBytes: result.items.filter { $0.sourceID == source.id }.reduce(0) { $0 + $1.bytes })
                },
                items: result.items.map {
                    Item(path: $0.url.path, bytes: $0.bytes, modified: $0.modified, sourceID: $0.sourceID, project: $0.project,
                         leftover: $0.leftover)
                })
        }
    }

    /// Turns the file back into results for today's bins. Bins or sources that no longer exist are dropped.
    public func results(for bins: [CleanupCategory]) -> [ScanResult] {
        bins.compactMap { bin in
            guard let saved = self.bins.first(where: { $0.id == bin.id }) else { return nil }
            let items = saved.items.compactMap { item -> ScanItem? in
                guard bin.source(id: item.sourceID) != nil else { return nil }
                return ScanItem(url: URL(fileURLWithPath: item.path), bytes: item.bytes,
                                modified: item.modified, sourceID: item.sourceID, project: item.project, leftover: item.leftover)
            }
            return ScanResult(category: bin, items: items, note: saved.note,
                              unreadableSourceIDs: saved.unreadableSources, scannedAt: saved.scannedAt)
        }
    }
}

/// Reads and writes `last-scan.json`.
public struct LastScanStore: Sendable {
    public let url: URL
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "last-scan")

    /// `~/Library/Application Support/BinMan/last-scan.json`
    public static var defaultURL: URL { SupportFiles.defaultDirectory.appendingPathComponent("last-scan.json") }

    public init(url: URL = LastScanStore.defaultURL) {
        self.url = url
    }

    public func save(_ file: LastScanFile) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Nil when there's no file, it's unreadable, or it's from a schema version we don't understand.
    public func load() -> LastScanFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let file = try decoder.decode(LastScanFile.self, from: data)
            guard file.schemaVersion == LastScanFile.currentVersion else {
                Self.log.notice("Ignoring last scan with schema version \(file.schemaVersion)")
                return nil
            }
            return file
        } catch {
            Self.log.error("Couldn't read last scan: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }
}
