import Foundation

/// Finds this app's own executable, which the Claude CLI starts as head office's relay
/// (`BinMan --mcp <socket> <ticket>`).
enum HeadOfficeLauncher {
    /// Inside the bundle that's `Bin Man.app/Contents/MacOS/BinMan`; from `swift run` or
    /// `.build/debug/BinMan` it's that binary. Resolved to an absolute path, because the CLI runs
    /// it from a different working directory.
    static func relayExecutable() -> String? {
        let candidates = [Bundle.main.executablePath, CommandLine.arguments.first].compactMap { $0 }
        for candidate in candidates {
            let absolute = candidate.hasPrefix("/") ? candidate
                : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(candidate)
            let standardized = (absolute as NSString).standardizingPath
            if FileManager.default.isExecutableFile(atPath: standardized) { return standardized }
        }
        return nil
    }
}
