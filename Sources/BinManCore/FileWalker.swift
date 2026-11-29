import Foundation
import os

/// A thread-safe "stop now" switch that plain (non-async) code can poll.
public final class CancellationFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    public func cancel() { state.withLock { $0 = true } }
    public var isCancelled: Bool { state.withLock { $0 } }
}

/// Raw directory walking with fts(3). Faster than `FileManager.enumerator` (no URL objects per file),
/// and with `FTS_PHYSICAL` it never follows a symlink: a link is reported as a link and left alone.
/// `FTS_XDEV` keeps it on one volume, `FTS_NOCHDIR` keeps it from changing the process's working
/// directory (fts would otherwise chdir, which isn't safe with several walks running at once).
enum FileWalker {
    private static let options = FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV
    /// How many entries go by between cancellation checks.
    private static let checkEvery = 512

    /// Bytes on disk of a file or folder, recursively. Hard-linked files count once.
    /// Nil if cancelled part-way. The scanner uses the faster `BulkSizer`; this simple walk is kept
    /// as the reference the tests check `BulkSizer` against.
    static func allocatedSize(atPath path: String, cancel: CancellationFlag) -> Int64? {
        var total: Int64 = 0
        var seenLinks = Set<FileID>()
        let finished = walk(path, cancel: cancel) { fts, entry in
            guard Int32(entry.pointee.fts_info) == FTS_F, let st = entry.pointee.fts_statp?.pointee else { return }
            if st.st_nlink > 1, !seenLinks.insert(FileID(st)).inserted { return }
            total += Int64(st.st_blocks) * 512
        }
        return finished ? total : nil
    }

    struct LargeFile: Sendable {
        let path: String
        let bytes: Int64
        let modified: Date
    }

    /// Regular files of at least `minBytes` on disk, last modified before `cutoff`.
    /// Never descends into hidden folders, packages (apps, Photos libraries, Final Cut bundles…),
    /// or folders `shouldDescend` turns down. Nil if cancelled part-way.
    static func largeFiles(under root: String, minBytes: Int64, modifiedBefore cutoff: Date,
                           cancel: CancellationFlag, shouldDescend: (String) -> Bool) -> [LargeFile]? {
        var found: [LargeFile] = []
        let cutoffSeconds = cutoff.timeIntervalSince1970
        let finished = walk(root, cancel: cancel) { fts, entry in
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_D {
                guard entry.pointee.fts_level > 0 else { return }
                let path = String(cString: entry.pointee.fts_path)
                let folder = name(of: entry)
                if folder.hasPrefix(".") || skipFolderNames.contains(folder) || isPackage(path: path, name: folder) || !shouldDescend(path) {
                    fts_set(fts, entry, FTS_SKIP)
                }
                return
            }
            guard info == FTS_F, let st = entry.pointee.fts_statp?.pointee else { return }
            let bytes = Int64(st.st_blocks) * 512
            let modified = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
            guard bytes >= minBytes, modified < cutoffSeconds else { return }
            if name(of: entry).hasPrefix(".") { return }
            found.append(LargeFile(path: String(cString: entry.pointee.fts_path), bytes: bytes, modified: Date(timeIntervalSince1970: modified)))
        }
        return finished ? found : nil
    }

    struct Bucket: Sendable {
        let path: String
        let isDirectory: Bool
        let isPackage: Bool
        let modified: Date
        var bytes: Int64 = 0
        var files: Int = 0
    }

    struct BucketWalk: Sendable {
        var buckets: [Bucket]
        /// Folders not entered because `mayEnter` turned them down.
        var skipped: Int
        /// False when cancelled part-way: sizes are a floor and some things may be missing.
        var complete: Bool
    }

    /// Splits everything under `root` into non-overlapping pieces no deeper than `depth`: each
    /// folder exactly `depth` levels down (measured whole), each file at or above that depth, and
    /// each package (an app, a Photos library) wherever it's met, since a package is one thing.
    /// The pieces add up to the whole. Links are never followed; folders `mayEnter` refuses are
    /// skipped and counted.
    static func buckets(under root: String, depth: Int, cancel: CancellationFlag,
                        mayEnter: (String) -> Bool) -> BucketWalk {
        var buckets: [Bucket] = []
        var open: Int?            // index of the folder bucket we're inside, if any
        var openLevel = 0
        var skipped = 0
        var seenLinks = Set<FileID>()
        let maxDepth = max(1, depth)

        func mtime(_ st: stat) -> Date {
            Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
        }

        let finished = walk(root, cancel: cancel) { fts, entry in
            let info = Int32(entry.pointee.fts_info)
            let level = Int(entry.pointee.fts_level)
            guard level > 0 else { return }
            switch info {
            case FTS_D:
                if open != nil { return }
                let path = String(cString: entry.pointee.fts_path)
                guard mayEnter(path) else { skipped += 1; fts_set(fts, entry, FTS_SKIP); return }
                let package = isPackage(path: path, name: name(of: entry))
                if level >= maxDepth || package, let st = entry.pointee.fts_statp?.pointee {
                    buckets.append(Bucket(path: path, isDirectory: true, isPackage: package, modified: mtime(st)))
                    open = buckets.count - 1
                    openLevel = level
                }
            case FTS_DP:
                if open != nil, level == openLevel { open = nil }
            case FTS_F:
                guard let st = entry.pointee.fts_statp?.pointee else { return }
                if st.st_nlink > 1, !seenLinks.insert(FileID(st)).inserted { return }
                let bytes = Int64(st.st_blocks) * 512
                if let index = open {
                    buckets[index].bytes += bytes
                    buckets[index].files += 1
                } else {
                    buckets.append(Bucket(path: String(cString: entry.pointee.fts_path), isDirectory: false,
                                          isPackage: false, modified: mtime(st), bytes: bytes, files: 1))
                }
            default:
                break // links, unreadable folders, the rest: not followed, not counted
            }
        }
        return BucketWalk(buckets: buckets, skipped: skipped, complete: finished)
    }

    /// Visits every entry under `root`, letting `visit` skip folders. For the leftover hunts, which
    /// decide folder by folder whether to go in. Returns false if cancelled part-way.
    static func visit(_ root: String, cancel: CancellationFlag,
                      _ body: (_ path: String, _ name: String, _ level: Int, _ isDirectory: Bool) -> VisitDecision) -> Bool {
        walk(root, cancel: cancel) { fts, entry in
            let info = Int32(entry.pointee.fts_info)
            guard info == FTS_D || info == FTS_F else { return }
            let decision = body(String(cString: entry.pointee.fts_path), name(of: entry),
                                Int(entry.pointee.fts_level), info == FTS_D)
            if decision == .skip, info == FTS_D { fts_set(fts, entry, FTS_SKIP) }
        }
    }

    enum VisitDecision { case descend, skip }

    static func isPackage(path: String) -> Bool {
        isPackage(path: path, name: (path as NSString).lastPathComponent)
    }

    /// Folders full of tiny files that would only slow the big-file hunt down.
    private static let skipFolderNames: Set<String> = ["node_modules", "Pods", "DerivedData"]

    /// Bundles that look like folders but are one thing to a person. Checked by extension first,
    /// because asking Launch Services for every folder in Documents would be slow.
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "appex", "xpc",
        "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "imovielibrary", "theater",
        "fcpbundle", "fcpxbundle", "logicx", "band", "rtfd", "pages", "numbers", "key",
        "xcarchive", "xcodeproj", "xcworkspace", "playground", "sparsebundle", "dmgpart",
        "lrlibrary", "lrdata", "aplibrary", "dvdmedia", "pkg", "mpkg", "docarchive",
    ]

    /// Whether a name's extension alone says it's a package. Touches nothing on disk.
    static func isPackageExtension(_ ext: String) -> Bool { packageExtensions.contains(ext) }

    private static func isPackage(path: String, name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        if packageExtensions.contains(ext) { return true }
        let values = try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey])
        return values?.isPackage == true
    }

    /// Runs `visit` for every entry under `path`. Returns false if cancelled.
    private static func walk(_ path: String, cancel: CancellationFlag,
                             visit: (UnsafeMutablePointer<FTS>, UnsafeMutablePointer<FTSENT>) -> Void) -> Bool {
        guard let cPath = strdup(path) else { return true }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, options, nil) else { return true }
        defer { fts_close(fts) }

        var count = 0
        while let entry = fts_read(fts) {
            count += 1
            if count % checkEvery == 0, cancel.isCancelled { return false }
            if Int32(entry.pointee.fts_info) == FTS_D, count % 32 == 0, cancel.isCancelled { return false }
            visit(fts, entry)
        }
        return !cancel.isCancelled
    }

    private struct FileID: Hashable {
        let device: Int32
        let inode: UInt64
        init(_ st: stat) { device = st.st_dev; inode = st.st_ino }
    }
}

/// `fts_name` is a C flexible array member (imported as a one-element tuple), so read it at its offset.
private func name(of entry: UnsafeMutablePointer<FTSENT>) -> String {
    guard let offset = MemoryLayout<FTSENT>.offset(of: \FTSENT.fts_name) else { return "" }
    return String(cString: UnsafeRawPointer(entry).advanced(by: offset).assumingMemoryBound(to: CChar.self))
}
