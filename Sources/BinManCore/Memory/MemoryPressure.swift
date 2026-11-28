import Darwin
import Foundation

// How the Mac is doing for memory, in the system's own terms.
//
// The signal is memory *pressure* (normal / warning / critical): the same one macOS uses to decide
// when to compress, swap and ask apps to give memory back, and the colour of Activity Monitor's
// Memory Pressure graph. "Memory used" is deliberately not a signal: macOS fills spare memory with
// file cache on purpose, and a Mac at 95% used and normal pressure is a Mac doing its job.
//
// Every call here is public API, read-only, and verified on macOS 27.2 (Apple silicon, 32 GB):
//
// - `sysctlbyname("kern.memorystatus_vm_pressure_level")`: an Int32, 1 normal, 2 warning, 4 critical
//   (the kernel's `kVMPressure*` values). Readable by any user, no entitlement. Read 1 on an idle Mac.
// - `host_statistics64(mach_host_self(), HOST_VM_INFO64, …)`: page counts. Activity Monitor's
//   breakdown is derived from them: app memory = internal (anonymous) − purgeable pages, wired =
//   wire_count, compressed = compressor_page_count (pages the compressor occupies), cached files =
//   external (file-backed) + purgeable. Matches `vm_stat` line for line.
// - `sysctlbyname("vm.swapusage")`: an `xsw_usage` (total, used, free in bytes).
// - `sysctlbyname("hw.memsize")` and `("hw.pagesize")`: installed memory and the page size (16 KB
//   on Apple silicon, 4 KB on Intel); read rather than taken from `vm_kernel_page_size`, a C global.
// - `DispatchSource.makeMemoryPressureSource`: change events. Registers and runs without
//   privileges; its events only say *that* the level changed, so the handler re-reads the sysctl.

/// The system's memory pressure, as the kernel reports it.
public enum MemoryPressureLevel: String, Sendable, Codable, CaseIterable, Comparable {
    case normal, warning, critical

    /// From `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    public init?(sysctlValue: Int32) {
        switch sysctlValue {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: return nil
        }
    }

    /// Plain words for the UI ("Normal", "Tight", "Critical"): never a percentage.
    public var word: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Tight"
        case .critical: "Critical"
        }
    }

    public var isElevated: Bool { self != .normal }

    private var rank: Int {
        switch self {
        case .normal: 0
        case .warning: 1
        case .critical: 2
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// Page counts from `host_statistics64`, the raw material of the breakdown.
public struct VMPageCounts: Sendable, Equatable {
    public var free: UInt64
    public var speculative: UInt64
    public var wired: UInt64
    public var purgeable: UInt64
    /// File-backed pages: the file cache.
    public var external: UInt64
    /// Anonymous pages: what apps have allocated.
    public var `internal`: UInt64
    /// Pages the compressor itself occupies (not the pages it holds).
    public var compressor: UInt64

    public init(free: UInt64 = 0, speculative: UInt64 = 0, wired: UInt64 = 0, purgeable: UInt64 = 0,
                external: UInt64 = 0, internal: UInt64 = 0, compressor: UInt64 = 0) {
        self.free = free
        self.speculative = speculative
        self.wired = wired
        self.purgeable = purgeable
        self.external = external
        self.internal = `internal`
        self.compressor = compressor
    }
}

/// Where the memory is, in Activity Monitor's terms. Bytes.
public struct MemoryBreakdown: Sendable, Equatable {
    /// Installed memory.
    public var physical: Int64
    /// Memory apps have asked for.
    public var app: Int64
    /// Memory the system can't page out or compress.
    public var wired: Int64
    /// Memory the compressor occupies.
    public var compressed: Int64
    /// The file cache: macOS hands it back the moment anything needs it.
    public var cachedFiles: Int64
    /// What's left: installed memory less the rest. (The kernel's own "free" count is smaller and
    /// jumpier; this is what the bar shows so its parts add up to the whole.)
    public var free: Int64
    public var swapUsed: Int64
    public var swapTotal: Int64

    public init(physical: Int64, app: Int64, wired: Int64, compressed: Int64, cachedFiles: Int64, free: Int64,
                swapUsed: Int64 = 0, swapTotal: Int64 = 0) {
        self.physical = physical
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.cachedFiles = cachedFiles
        self.free = free
        self.swapUsed = swapUsed
        self.swapTotal = swapTotal
    }

    /// Activity Monitor's "Memory Used": app + wired + compressed. Shown as a fact, never as a problem.
    public var used: Int64 { app + wired + compressed }

    /// The breakdown from raw page counts.
    public static func from(pages p: VMPageCounts, pageSize: Int64, physical: Int64,
                            swapUsed: Int64 = 0, swapTotal: Int64 = 0) -> MemoryBreakdown {
        func bytes(_ pages: UInt64) -> Int64 { Int64(clamping: pages) &* pageSize }
        let app = bytes(p.internal > p.purgeable ? p.internal - p.purgeable : 0)
        let wired = bytes(p.wired)
        let compressed = bytes(p.compressor)
        let cached = bytes(p.external) + bytes(p.purgeable)
        let free = max(0, physical - app - wired - compressed - cached)
        return MemoryBreakdown(physical: physical, app: app, wired: wired, compressed: compressed, cachedFiles: cached,
                               free: free, swapUsed: swapUsed, swapTotal: swapTotal)
    }
}

/// One look at how the Mac is doing.
public struct MemoryReading: Sendable, Equatable {
    public var level: MemoryPressureLevel
    public var breakdown: MemoryBreakdown
    public var takenAt: Date

    public init(level: MemoryPressureLevel, breakdown: MemoryBreakdown, takenAt: Date = Date()) {
        self.level = level
        self.breakdown = breakdown
        self.takenAt = takenAt
    }
}

/// Where readings come from: the real Mac, or a fixture.
public protocol MemoryReader: Sendable {
    /// Just the pressure level: one sysctl, cheap enough to call on every change event.
    func level() -> MemoryPressureLevel?
    /// The level and the whole breakdown.
    func read() -> MemoryReading?
}

/// The real Mac. Read-only; see the notes at the top of this file for each call.
public struct SystemMemoryReader: MemoryReader {
    public init() {}

    public func level() -> MemoryPressureLevel? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0 else { return nil }
        return MemoryPressureLevel(sysctlValue: value)
    }

    public func read() -> MemoryReading? {
        guard let level = level(), let pages = Self.pageCounts(), let physical = Self.installedMemory() else { return nil }
        let swap = Self.swapUsage()
        let breakdown = MemoryBreakdown.from(pages: pages, pageSize: Self.pageSize, physical: physical,
                                             swapUsed: swap.used, swapTotal: swap.total)
        return MemoryReading(level: level, breakdown: breakdown)
    }

    /// Installed memory (`hw.memsize`).
    public static func installedMemory() -> Int64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &value, &size, nil, 0) == 0 else { return nil }
        return Int64(clamping: value)
    }

    static let pageSize: Int64 = {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        return sysctlbyname("hw.pagesize", &value, &size, nil, 0) == 0 && value > 0 ? value : 16_384
    }()

    /// The host port, once: each `mach_host_self()` call adds a send right that's never given back.
    private static let host = mach_host_self()

    static func pageCounts() -> VMPageCounts? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return VMPageCounts(free: UInt64(stats.free_count), speculative: UInt64(stats.speculative_count),
                            wired: UInt64(stats.wire_count), purgeable: UInt64(stats.purgeable_count),
                            external: UInt64(stats.external_page_count), internal: UInt64(stats.internal_page_count),
                            compressor: UInt64(stats.compressor_page_count))
    }

    static func swapUsage() -> (used: Int64, total: Int64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return (0, 0) }
        return (Int64(clamping: usage.xsu_used), Int64(clamping: usage.xsu_total))
    }
}

/// Tells you when the pressure level changes. The dispatch source costs nothing between events.
public final class MemoryPressureWatcher: @unchecked Sendable {
    private let source: DispatchSourceMemoryPressure

    /// `onChange` runs on `queue` with the level read fresh from the kernel (the event itself only
    /// says that something changed).
    public init(queue: DispatchQueue = .main, reader: MemoryReader = SystemMemoryReader(),
                onChange: @escaping @Sendable (MemoryPressureLevel) -> Void) {
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: queue)
        source.setEventHandler { [weak source] in
            let event = source?.data ?? []
            let fallback: MemoryPressureLevel = event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal
            onChange(reader.level() ?? fallback)
        }
        source.activate()
    }

    deinit { source.cancel() }
}

extension Int64 {
    /// Memory sizes count in 1,024s, the way Activity Monitor and "About This Mac" do (so 32 GB of
    /// memory reads "32 GB", not "34.36 GB").
    public var memoryString: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .memory)
    }
}
