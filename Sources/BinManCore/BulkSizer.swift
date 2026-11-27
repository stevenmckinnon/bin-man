import Foundation

/// Measures folders fast: several threads share a queue of directories, and each directory is read
/// with `getattrlistbulk`, which hands back names, types and allocated sizes for a whole batch of
/// entries in one system call instead of one `stat` per file. On a package cache with 400,000 files
/// this is the difference between ten seconds and a couple.
///
/// Same rules as `FileWalker`: symlinks are never followed (they're reported as links and skipped,
/// and directories are opened with `O_NOFOLLOW`), it stays on the starting volume, and it checks for
/// cancellation as it goes.
enum BulkSizer {
    /// Bytes on disk under `path` (or of `path`, if it's a file). Hard-linked files count once.
    /// Nil if cancelled part-way.
    static func allocatedSize(atPath path: String, threads: Int = 4, cancel: CancellationFlag) -> Int64? {
        let m = measure(atPath: path, threads: threads, cancel: cancel)
        return m.complete ? m.bytes : nil
    }

    /// What `measure` found. When cancelled part-way, `complete` is false and the numbers are a floor.
    struct Measurement: Sendable, Equatable {
        var bytes: Int64 = 0
        /// Regular files (a hard-linked file counts once).
        var files: Int = 0
        /// Folders below the starting one.
        var folders: Int = 0
        var complete: Bool = true
    }

    /// Bytes, files and folders under `path`. A file is one file of its own size; a link or
    /// anything else is nothing. Something missing measures as an empty, complete nothing.
    static func measure(atPath path: String, threads: Int = 4, cancel: CancellationFlag) -> Measurement {
        var st = stat()
        guard lstat(path, &st) == 0 else { return Measurement() }
        switch st.st_mode & S_IFMT {
        case S_IFREG: return Measurement(bytes: Int64(st.st_blocks) * 512, files: 1)
        case S_IFDIR: break
        default: return Measurement()
        }

        let work = WorkQueue(root: path)
        let device = st.st_dev
        let count = max(1, threads)
        var tallies = [Tally](repeating: Tally(), count: count)
        tallies.withUnsafeMutableBufferPointer { buffer in
            let tallyBase = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: count) { worker in
                var tally = Tally()
                while let dir = work.next() {
                    if cancel.isCancelled { work.cancelAll(); break }
                    let subdirs = read(dir, device: device, into: &tally)
                    tally.folders += subdirs.count
                    work.finished(dir, adding: subdirs)
                }
                tallyBase[worker] = tally
            }
        }

        var result = Measurement(complete: !cancel.isCancelled)
        var linked: [FileKey: Int64] = [:]
        for tally in tallies {
            result.bytes += tally.bytes
            result.files += tally.files
            result.folders += tally.folders
            linked.merge(tally.linked) { first, _ in first }
        }
        result.bytes += linked.values.reduce(0, +)
        result.files += linked.count
        return result
    }

    private struct FileKey: Hashable { let device: Int32; let inode: UInt64 }

    private struct Tally {
        var bytes: Int64 = 0
        /// Files without extra hard links, and folders found.
        var files = 0
        var folders = 0
        /// Files with more than one hard link, so they can be counted once across all threads.
        var linked: [FileKey: Int64] = [:]
    }

    /// Reads one directory, adds its files to the tally, and returns its subdirectories.
    private static func read(_ dir: String, device: Int32, into tally: inout Tally) -> [String] {
        let fd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_DEVID)
            | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID) | attrgroup_t(ATTR_CMN_ERROR)
        request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let bufferSize = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { buffer.deallocate() }

        var subdirs: [String] = []
        let prefix = dir.hasSuffix("/") ? dir : dir + "/"
        while true {
            let count = getattrlistbulk(fd, &request, buffer, bufferSize, 0)
            if count <= 0 { break }
            var entry = buffer
            for _ in 0..<count {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                defer { entry += length }
                var field = entry + 4
                let returned = field.loadUnaligned(as: attribute_set_t.self)
                field += MemoryLayout<attribute_set_t>.size

                // Attributes come in bit order, and only those that were actually returned.
                var name = ""
                if returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 {
                    let offset = Int(field.loadUnaligned(as: Int32.self))
                    name = String(cString: (field + offset).assumingMemoryBound(to: CChar.self))
                    field += MemoryLayout<attrreference_t>.size
                }
                var entryDevice = device
                if returned.commonattr & attrgroup_t(ATTR_CMN_DEVID) != 0 {
                    entryDevice = field.loadUnaligned(as: Int32.self)
                    field += MemoryLayout<dev_t>.size
                }
                var type: UInt32 = 0
                if returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
                    type = field.loadUnaligned(as: UInt32.self)
                    field += MemoryLayout<fsobj_type_t>.size
                }
                var inode: UInt64 = 0
                if returned.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0 {
                    inode = field.loadUnaligned(as: UInt64.self)
                    field += MemoryLayout<UInt64>.size
                }
                if returned.commonattr & attrgroup_t(ATTR_CMN_ERROR) != 0 {
                    let error = field.loadUnaligned(as: UInt32.self)
                    field += MemoryLayout<UInt32>.size
                    if error != 0 { continue }
                }
                guard entryDevice == device else { continue } // another volume mounted inside

                switch type {
                case UInt32(VDIR.rawValue):
                    if !name.isEmpty { subdirs.append(prefix + name) }
                case UInt32(VREG.rawValue):
                    var links: UInt32 = 1
                    if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 {
                        links = field.loadUnaligned(as: UInt32.self)
                        field += MemoryLayout<UInt32>.size
                    }
                    var bytes: Int64 = 0
                    if returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 {
                        bytes = field.loadUnaligned(as: Int64.self)
                    }
                    if links > 1 {
                        tally.linked[FileKey(device: entryDevice, inode: inode)] = bytes
                    } else {
                        tally.bytes += bytes
                        tally.files += 1
                    }
                default:
                    break // symlinks, sockets, devices: never followed, not counted
                }
            }
        }
        return subdirs
    }

    /// Directories waiting to be read, shared between the worker threads. A worker that finds the
    /// queue empty waits while others are still reading (they may add more), and everyone stops
    /// once the queue is empty and nobody is busy.
    private final class WorkQueue: @unchecked Sendable {
        private let condition = NSCondition()
        private var pending: [String]
        private var busy = 0
        private var stopped = false

        init(root: String) { pending = [root] }

        func next() -> String? {
            condition.lock()
            defer { condition.unlock() }
            while pending.isEmpty && busy > 0 && !stopped { condition.wait() }
            guard !stopped, let dir = pending.popLast() else { return nil }
            busy += 1
            return dir
        }

        func finished(_ dir: String, adding subdirs: [String]) {
            condition.lock()
            pending += subdirs
            busy -= 1
            condition.broadcast()
            condition.unlock()
        }

        func cancelAll() {
            condition.lock()
            stopped = true
            condition.broadcast()
            condition.unlock()
        }
    }
}

/// Sizes for things that didn't come from a scan (a drop from Finder). Blocking: call off the main actor.
public enum ItemSize {
    /// Bytes on disk under a folder or of a file, links not followed. Nil if cancelled.
    public static func onDisk(_ url: URL, cancel: CancellationFlag = CancellationFlag()) -> Int64? {
        BulkSizer.allocatedSize(atPath: url.path, threads: 4, cancel: cancel)
    }
}
