import BinManCore
import Foundation
import ServiceManagement

/// The real entry point. Command-line modes are dealt with here, before SwiftUI or AppKit is
/// touched: `BinMan --mcp` is started by the Claude CLI as head office's tool server, and must
/// never bring up a Dock icon, a window or a menu bar item, nor print anything but protocol to stdout.
@main
enum Launcher {
    static func main() {
        let args = CommandLine.arguments
        // Before anything reads a flag. Refused, not ignored: a released copy that quietly dropped
        // `--data-dir` would carry on into the real records.
        #if BINMAN_RELEASED
        let released = true
        if let flag = ReleaseFlags.refused(args) {
            FileHandle.standardError.write(Data("BinMan: \(flag) isn't available in a released copy\n".utf8))
            exit(64)
        }
        #else
        let released = false
        #endif
        // `--mcp` only as the app itself starts it (`ToolServerCommandLine`), and before any path is
        // worked out or any store opened: nothing else on the line gets a say in what the server sees.
        let toolServer = ToolServerCommandLine.check(args, isolationAllowed: !released)
        if toolServer == .refused {
            FileHandle.standardError.write(Data("BinMan: --mcp is only for head office, started as Bin Man starts it\n".utf8))
            exit(64)
        }
        #if !BINMAN_RELEASED
        // First of all, before any store can open a file: `--data-dir` (and `--home`) point every
        // record and preference at a throwaway folder. See `AppPaths`. Not in a released copy at all
        // (which has already refused the flags above).
        do {
            try AppPaths.applyCommandLine(args)
        } catch {
            FileHandle.standardError.write(Data("BinMan: \(error)\n".utf8))
            exit(64)
        }
        #endif
        // `BinMan --login-item-status`: read-only; prints what macOS says about "open at login" for
        // this copy (0 not registered, 1 enabled, 2 requires approval, 3 not found). Changes nothing.
        // (A released copy refuses the flag above; the mode itself is left in, being read-only.)
        if args.contains("--login-item-status") {
            print("SMAppService.mainApp.status = \(SMAppService.mainApp.status.rawValue) · bundle \(Bundle.main.bundleURL.path)")
            exit(0)
        }
        if toolServer == .accepted {
            MCPServer(tools: MCPTools(environment: .live())).serveStandardIO()
            exit(0)
        }
        // The developer's modes below aren't compiled into a released copy at all: refusing their
        // flags is one guard, not having the code is another.
        #if !BINMAN_RELEASED
        // `BinMan --chat-probe "prompt" ["follow-up" …]`: a developer check of the whole head-office
        // loop without a screen. Prints every event of each turn; `--cancel-after SECONDS` stops the
        // last turn part-way.
        if let i = args.firstIndex(of: "--chat-probe") {
            exit(ChatProbe.run(arguments: Array(args[(i + 1)...])))
        }
        // `BinMan --memory-probe`: the real memory census on this Mac, read-only, as a table.
        if args.contains("--memory-probe") {
            exit(MainActor.assumeIsolated { MemoryProbe.run() })
        }
        // `--ui-smoke DIR` drives the real app from inside and must never see the real records.
        if let i = args.firstIndex(of: "--ui-smoke") {
            guard i + 1 < args.count else {
                FileHandle.standardError.write(Data("BinMan: --ui-smoke needs an output folder\n".utf8))
                exit(64)
            }
            guard AppPaths.isIsolated else {
                FileHandle.standardError.write(Data("BinMan: --ui-smoke needs --data-dir and --home (use scripts/ui-smoke.sh)\n".utf8))
                exit(64)
            }
        }
        #endif
        migrateOldBundleDefaults()
        BinManApp.main()
    }

    /// The bundle id used to be `local.binman.app`. The first launch under the new id carries the
    /// old settings across, so nobody who ran an early build loses their bin day or meets the
    /// welcome twice. A development build ("Bin Man Dev", `….dev`) starts from the released app's
    /// settings the same way. The old file is only read, and left where it is.
    private static func migrateOldBundleDefaults() {
        guard !AppPaths.isIsolated,
              let currentID = Bundle.main.bundleIdentifier,
              (UserDefaults.standard.persistentDomain(forName: currentID) ?? [:]).isEmpty
        else { return }
        for oldID in BundleIdentity.preferenceSeeds(for: currentID) {
            if let old = UserDefaults.standard.persistentDomain(forName: oldID), !old.isEmpty {
                UserDefaults.standard.setPersistentDomain(old, forName: currentID)
                return
            }
        }
    }
}
