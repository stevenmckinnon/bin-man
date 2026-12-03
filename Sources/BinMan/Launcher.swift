import BinManCore
import Foundation
import ServiceManagement

/// The real entry point. Command-line modes are dealt with here, before SwiftUI or AppKit is
/// touched: `BinMan --mcp <socket> <ticket>` is started by the Claude CLI as head office's relay
/// (`MCPRelay`), and must never bring up a Dock icon, a window or a menu bar item, nor print
/// anything but what it relays to stdout.
@main
enum Launcher {
    static func main() {
        // First of all, in every mode: writing to a pipe or socket whose other end has gone is an
        // error each writer handles, never a signal that ends the app (macOS won't set
        // `SO_NOSIGPIPE` on a socket whose peer has already closed, so per-socket options can't
        // be relied on alone). Children don't inherit it: Foundation's `Process` resets every
        // signal to the default, and `ChildProcess.spawnStopped` resets SIGPIPE itself.
        signal(SIGPIPE, SIG_IGN)
        let args = CommandLine.arguments
        // Before anything reads a flag. Refused, not ignored: a released copy that quietly dropped
        // `--data-dir` would carry on into the real records. (It looks at the arguments and nothing
        // else; the relay's own arguments, a path and a ticket, aren't flags.)
        #if BINMAN_RELEASED
        if let flag = ReleaseFlags.refused(args) {
            FileHandle.standardError.write(Data("BinMan: \(flag) isn't available in a released copy\n".utf8))
            exit(64)
        }
        #endif
        // `--mcp` only in the exact shape `claude` is told to start the relay with, and before any
        // path is worked out, preference read or record opened: the relay touches none of them, in
        // any build. Any other `--mcp` (a bare one included) is refused.
        switch ToolServerCommandLine.check(args) {
        case .relay(let socketPath, let ticket):
            exit(MCPRelay.run(socketPath: socketPath, ticket: ticket))
        case .refused:
            FileHandle.standardError.write(Data("BinMan: --mcp is only for head office, started as Bin Man starts it\n".utf8))
            exit(64)
        case .notRequested:
            break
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
        // The developer's modes below aren't compiled into a released copy at all: refusing their
        // flags is one guard, not having the code is another.
        #if !BINMAN_RELEASED
        // `open "build/Bin Man Dev.app" --args --tcc-probe /abs/report.txt`: whether a child started
        // on its own, as head office's `claude` is, is kept from this copy's Full Disk Access (see
        // `TCCProbe`). Writes its report to the file and leaves without a window. Only meaningful
        // when started through LaunchServices, so it's responsible for itself.
        if let i = args.firstIndex(of: "--tcc-probe") {
            guard i + 1 < args.count else {
                FileHandle.standardError.write(Data("BinMan: --tcc-probe needs a file for its report\n".utf8))
                exit(64)
            }
            exit(TCCProbe.main(output: args[i + 1]))
        }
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
