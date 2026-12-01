import Foundation

/// What a released Bin Man accepts on its command line: `--mcp`, which head office's `claude` starts
/// him with, and nothing else of his own. Any program running as the user can start the app with
/// flags of its choosing, and macOS then gives it Bin Man's own permissions (Full Disk Access, if he
/// has it), so the developer's probes, renders and stand-in homes stay out of released copies.
///
/// Anything starting `--` is refused unless it's named here, so a flag added later is too. (AppKit's
/// own arguments start with one dash.) Compiled in by `scripts/build-app.sh --release`, which defines
/// BINMAN_RELEASED: not decided by looking at the bundle, which somebody could copy the program out of.
public enum ReleaseFlags {
    static let allowed: Set<String> = ["--mcp"]

    /// The first argument a released copy won't take, or nil. `arguments` includes the program's name,
    /// which is looked at too: whoever starts the program chooses it, and the flags are looked for in
    /// the whole list. (It's never a flag, not even an allowed one.)
    public static func refused(_ arguments: [String]) -> String? {
        if let name = arguments.first, name.hasPrefix("--") { return name }
        return arguments.first { $0.hasPrefix("--") && !allowed.contains($0) }
    }
}
