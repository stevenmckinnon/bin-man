import Foundation

/// Reads one open directory with `getattrlistbulk`: names, types, allocated sizes, flags and dates
/// for a whole batch of entries in one system call. Shared by `BulkSizer` and `DiskSurvey`.
enum BulkDirectory {
    /// Bytes a reader needs for its buffer.
    static let bufferSize = 128 * 1024

    enum Kind { case folder, file, other }

    /// One entry. `name` points into the read buffer and is only good inside the callback.
    struct Entry {
        var name: UnsafePointer<CChar>
        /// Without the terminating zero.
        var nameLength: Int
        var kind: Kind = .other
        var device: Int32?
        var inode: UInt64 = 0
        /// `st_flags`.
        var flags: UInt32 = 0
        var links: UInt32 = 1
        /// Allocated on disk (files only).
        var bytes: Int64 = 0
        var modified: Double = 0
        /// Another file system is mounted here, or would be (an automounter's trigger).
        var isMountPoint = false
        /// Non-zero when the system couldn't say anything about this entry but its name.
        var error: UInt32 = 0

        /// Kept in the cloud: opening it (or listing it, for a folder) would download it.
        var isDataless: Bool { flags & UInt32(SF_DATALESS) != 0 }
        var nameString: String { String(cString: name) }
    }

    /// Calls `body` for every entry. Returns 0, or the errno that stopped it.
    static func read(_ fd: Int32, buffer: UnsafeMutableRawPointer, _ body: (Entry) -> Void) -> Int32 {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_DEVID)
            | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_FLAGS)
            | attrgroup_t(ATTR_CMN_FILEID) | attrgroup_t(ATTR_CMN_ERROR)
        request.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)

        while true {
            let count = getattrlistbulk(fd, &request, buffer, bufferSize, 0)
            if count < 0 {
                if errno == EINTR { continue }
                return errno
            }
            if count == 0 { return 0 }
            var start = buffer
            for _ in 0..<count {
                let length = Int(start.loadUnaligned(as: UInt32.self))
                defer { start += length }
                var field = start + 4
                let returned = field.loadUnaligned(as: attribute_set_t.self)
                field += MemoryLayout<attribute_set_t>.size

                // The error comes straight after the returned set (man getattrlistbulk); the rest
                // follow in bit order, and only those that were actually returned.
                var error: UInt32 = 0
                if returned.commonattr & attrgroup_t(ATTR_CMN_ERROR) != 0 {
                    error = field.loadUnaligned(as: UInt32.self)
                    field += MemoryLayout<UInt32>.size
                }
                guard returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 else { continue }
                let reference = field.loadUnaligned(as: attrreference_t.self)
                let name = UnsafeRawPointer(field + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
                field += MemoryLayout<attrreference_t>.size
                var entry = Entry(name: name, nameLength: max(0, Int(reference.attr_length) - 1))
                entry.error = error
                if returned.commonattr & attrgroup_t(ATTR_CMN_DEVID) != 0 {
                    entry.device = field.loadUnaligned(as: Int32.self)
                    field += MemoryLayout<dev_t>.size
                }
                if returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
                    switch field.loadUnaligned(as: UInt32.self) {
                    case UInt32(VDIR.rawValue): entry.kind = .folder
                    case UInt32(VREG.rawValue): entry.kind = .file
                    default: entry.kind = .other
                    }
                    field += MemoryLayout<fsobj_type_t>.size
                }
                if returned.commonattr & attrgroup_t(ATTR_CMN_MODTIME) != 0 {
                    let time = field.loadUnaligned(as: timespec.self)
                    entry.modified = Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
                    field += MemoryLayout<timespec>.size
                }
                if returned.commonattr & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
                    entry.flags = field.loadUnaligned(as: UInt32.self)
                    field += MemoryLayout<UInt32>.size
                }
                if returned.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0 {
                    entry.inode = field.loadUnaligned(as: UInt64.self)
                    field += MemoryLayout<UInt64>.size
                }
                if entry.kind == .folder {
                    if returned.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 {
                        let status = field.loadUnaligned(as: UInt32.self)
                        entry.isMountPoint = status & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 || status & UInt32(DIR_MNTSTATUS_TRIGGER) != 0
                    }
                } else if entry.kind == .file {
                    if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 {
                        entry.links = field.loadUnaligned(as: UInt32.self)
                        field += MemoryLayout<UInt32>.size
                    }
                    if returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 {
                        entry.bytes = field.loadUnaligned(as: Int64.self)
                    }
                }
                body(entry)
            }
        }
    }
}
