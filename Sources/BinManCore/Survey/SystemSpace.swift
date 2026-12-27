import Darwin
import Foundation

/// What macOS itself takes on the disk home is on: the figures the weigh-in can name outside home.
/// Read-only facts about whole volumes. No folder is listed, and none of it can be put out.
public struct SystemSpace: Sendable, Equatable {
    /// The sealed volume macOS runs from.
    public var macOS: Int64
    /// The volumes it starts up and updates from. (Recovery isn't mounted, so it can't be counted.)
    public var startup: Int64
    /// Memory written to disk.
    public var swap: Int64
    /// What macOS says it could clear when it needs the room. It can overlap anything on the disk,
    /// home included, so it's never added to the rest.
    public var clearable: Int64
    /// Time Machine's local snapshots. Nil when they couldn't be counted. macOS gives no sizes.
    public var snapshots: Int?

    public init(macOS: Int64, startup: Int64, swap: Int64, clearable: Int64 = 0, snapshots: Int? = nil) {
        self.macOS = macOS
        self.startup = startup
        self.swap = swap
        self.clearable = clearable
        self.snapshots = snapshots
    }

    /// Nil when home is on another disk from macOS: none of this is part of that disk's total.
    public static func read(home: URL) -> SystemSpace? {
        guard let homeVolume = volume(home.path), let system = volume("/"),
              let disk = container(homeVolume.device), disk == container(system.device),
              let macOS = used("/") else { return nil }
        // Each counts only when it's a volume of its own on this disk. A path that isn't a mount
        // point answers for the volume it's on, which would count that one twice.
        func own(_ path: String) -> Int64 {
            guard let v = volume(path), v.mount == path, container(v.device) == disk else { return 0 }
            return used(path) ?? 0
        }
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        var clearable: Int64 = 0
        if let values = try? home.resourceValues(forKeys: keys), let now = values.volumeAvailableCapacity,
           let could = values.volumeAvailableCapacityForImportantUsage {
            clearable = max(0, could - Int64(now))
        }
        return SystemSpace(macOS: macOS, startup: own("/System/Volumes/Preboot") + own("/System/Volumes/Update"),
                           swap: own("/System/Volumes/VM"), clearable: clearable,
                           snapshots: snapshotNames(mount: homeVolume.mount).map(timeMachineCount))
    }

    /// "/dev/disk3s1s1" and "/dev/disk3s5" share "disk3". Nil for anything else (a network home).
    static func container(_ device: String) -> String? {
        guard let match = device.wholeMatch(of: #//dev/(disk\d+)(s\d+)*/#) else { return nil }
        return String(match.1)
    }

    static func timeMachineCount(_ names: [String]) -> Int {
        names.filter { $0.hasPrefix("com.apple.TimeMachine.") }.count
    }

    private static func volume(_ path: String) -> (device: String, mount: String)? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        func text<T>(_ field: T) -> String {
            withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        return (text(fs.f_mntfromname), text(fs.f_mntonname))
    }

    /// Space this one volume uses. (`statfs` gives the whole container's.)
    private static func used(_ path: String) -> Int64? {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        // A 4-byte length, then the 8-byte figure, packed.
        var buffer = [UInt8](repeating: 0, count: 12)
        guard getattrlist(path, &request, &buffer, buffer.count, 0) == 0 else { return nil }
        return buffer.withUnsafeBytes {
            $0.loadUnaligned(as: UInt32.self) == 12 ? $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) : nil
        }
    }

    /// The names of a volume's snapshots, with `fs_snapshot_list`: public, but not in Swift's
    /// headers, so it's looked up by name.
    private static func snapshotNames(mount: String) -> [String]? {
        typealias List = @convention(c) (Int32, UnsafeMutableRawPointer, UnsafeMutableRawPointer, Int, UInt32) -> Int32
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "fs_snapshot_list") else { return nil }
        let list = unsafeBitCast(symbol, to: List.self)
        let fd = open(mount, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
        let size = 16_384
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        var names: [String] = []
        // The descriptor remembers where it got to: ask until there are none left.
        while true {
            let count = list(fd, &request, buffer, size, 0)
            if count == 0 { return names }
            guard count > 0, let batch = parse(UnsafeRawBufferPointer(start: buffer, count: size), count: Int(count)) else { return nil }
            names += batch
        }
    }

    /// Entries of: length (4), returned attributes (20), then a reference to the name (offset from
    /// itself, length with its NUL). Nil when anything points outside the buffer.
    static func parse(_ buffer: UnsafeRawBufferPointer, count: Int) -> [String]? {
        let nameAt = 24, header = 32
        var names: [String] = [], at = 0
        for _ in 0..<count {
            guard at + header <= buffer.count else { return nil }
            let length = Int(buffer.loadUnaligned(fromByteOffset: at, as: UInt32.self))
            let offset = Int(buffer.loadUnaligned(fromByteOffset: at + nameAt, as: Int32.self))
            let nameLength = Int(buffer.loadUnaligned(fromByteOffset: at + nameAt + 4, as: UInt32.self))
            guard length >= header, at + length <= buffer.count, offset >= 8, nameAt + offset + nameLength <= length else { return nil }
            let start = at + nameAt + offset
            names.append(String(decoding: buffer[start..<start + nameLength].prefix { $0 != 0 }, as: UTF8.self))
            at += length
        }
        return names
    }
}

/// One line of what isn't in home.
public struct SurveyRestLine: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Hashable { case macOS, startup, swap, unknown }
    public let kind: Kind
    public let bytes: Int64
    public var id: Kind { kind }

    public init(_ kind: Kind, _ bytes: Int64) {
        self.kind = kind
        self.bytes = bytes
    }
}
