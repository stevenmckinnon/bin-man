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

/// `BinMan --mcp`, head office's tool server, is taken only in the one shape the app itself starts it
/// with (`ClaudeCLI.mcpConfig`): the program, then `--mcp`, then, in a development build running
/// isolated, the isolation it hands on (`AppPaths.childArguments`). Anything else that asks for
/// `--mcp` is refused before a path is worked out or a record is opened, so the tool server can't
/// be steered by extra arguments that some other mode would have read.
public enum ToolServerCommandLine {
    public enum Verdict: Equatable, Sendable {
        /// Not a tool-server run at all.
        case notRequested
        case accepted
        case refused
    }

    public static let flag = "--mcp"

    /// `isolationAllowed` is false in a released copy, which never runs isolated.
    public static func check(_ arguments: [String], isolationAllowed: Bool) -> Verdict {
        guard arguments.contains(flag) else { return .notRequested }
        guard arguments.count >= 2, !arguments[0].hasPrefix("--"), arguments[1] == flag else { return .refused }
        let rest = Array(arguments.dropFirst(2))
        if rest.isEmpty { return .accepted }
        guard isolationAllowed else { return .refused }
        func isPath(_ value: String) -> Bool { value.hasPrefix("/") }
        switch rest.count {
        case 2 where rest[0] == "--data-dir" && isPath(rest[1]):
            return .accepted
        case 4 where rest[0] == "--data-dir" && isPath(rest[1]) && rest[2] == "--home" && isPath(rest[3]):
            return .accepted
        default:
            return .refused
        }
    }

    /// What follows the program's name when the app starts its tool server: the arguments
    /// `check` accepts, built in one place so the two can't drift apart.
    public static func arguments(dataDirectory: String?, home: String?) -> [String] {
        var args = [flag]
        if let dataDirectory {
            args += ["--data-dir", dataDirectory]
            if let home { args += ["--home", home] }
        }
        return args
    }
}
