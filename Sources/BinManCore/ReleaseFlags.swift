import Foundation

/// What a released Bin Man accepts on its command line: `--mcp`, which head office's `claude` starts
/// his relay with (`ToolServerCommandLine`), and nothing else of his own. Any program running as the
/// user can start the app with flags of its choosing, and macOS then gives it Bin Man's own
/// permissions (Full Disk Access, if he has it), so the developer's probes, renders and stand-in
/// homes stay out of released copies.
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

/// `BinMan --mcp <socket> <ticket>`: head office's relay (`MCPRelay`), which `claude` starts as its
/// MCP server and which only copies bytes between `claude` and the running app's endpoint. Taken
/// only in exactly that shape, the one the app writes into `claude`'s MCP config (`arguments`):
/// the program, `--mcp`, an absolute socket path and a ticket of `TurnTicket`'s shape. Anything
/// else that asks for `--mcp` (a bare `--mcp` included, which used to start a tool server) is
/// refused before a path is worked out or a record is opened. The same in released and development
/// builds: the relay never runs isolated, because it reads no records at all.
public enum ToolServerCommandLine {
    public enum Verdict: Equatable, Sendable {
        /// Not a relay run at all.
        case notRequested
        case relay(socketPath: String, ticket: String)
        case refused
    }

    public static let flag = "--mcp"

    public static func check(_ arguments: [String]) -> Verdict {
        guard arguments.contains(flag) else { return .notRequested }
        guard arguments.count == 4, !arguments[0].hasPrefix("--"), arguments[1] == flag else { return .refused }
        let socketPath = arguments[2], ticket = arguments[3]
        guard socketPath.hasPrefix("/"), !socketPath.utf8.contains(0), TurnTicket.isWellFormed(ticket) else { return .refused }
        return .relay(socketPath: socketPath, ticket: ticket)
    }

    /// What follows the program's name when `claude` starts the relay: the arguments `check`
    /// accepts, built in one place so the two can't drift apart.
    public static func arguments(socketPath: String, ticket: TurnTicket) -> [String] {
        [flag, socketPath, ticket.value]
    }
}
