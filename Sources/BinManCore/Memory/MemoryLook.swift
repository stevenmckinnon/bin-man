import Foundation

/// One look at memory: the pressure reading and the census taken with it. What head office's
/// `memory_overview` tool reports, and what `--memory-probe` prints.
public struct MemoryLook: Sendable, Equatable {
    public var reading: MemoryReading
    public var census: MemoryCensus
    /// How long the census took (process table and grouping), for the probe and the docs.
    public var censusSeconds: Double

    public init(reading: MemoryReading, census: MemoryCensus, censusSeconds: Double = 0) {
        self.reading = reading
        self.census = census
        self.censusSeconds = censusSeconds
    }

    /// The real Mac, without AppKit: apps are worked out from their bundles' Info.plists. Used by
    /// head office's tool, which runs in the `BinMan --mcp` child. Read-only.
    public static func live(reader: MemoryReader = SystemMemoryReader(), table: ProcessTable = SystemProcessTable()) -> MemoryLook? {
        guard let reading = reader.read() else { return nil }
        let start = DispatchTime.now()
        let processes = table.processes()
        let apps = RunningAppInfo.inferred(from: processes)
        let census = MemoryCensus.build(processes: processes, apps: apps, selfPID: getpid(), ownBundlePath: ownBundlePath)
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
        return MemoryLook(reading: reading, census: census, censusSeconds: seconds)
    }

    /// Bin Man's own bundle, when running from one (so it's never listed, whichever process asks).
    public static var ownBundlePath: String? {
        let path = Bundle.main.bundlePath
        guard path.lowercased().hasSuffix(".app") else { return nil }
        return PathPolicy.realPath(path) ?? path
    }
}
