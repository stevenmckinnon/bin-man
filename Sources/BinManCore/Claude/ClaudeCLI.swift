import Foundation

/// The user's installed Claude Code CLI: where it is, which version, and exactly how we run it.
///
/// Verified against Claude Code 2.1.332 (`claude --help` and real runs, November 2026):
///
/// ```
/// claude -p                                  # print mode: one turn, then exit
///   --output-format stream-json --verbose    # NDJSON events on stdout (stream-json needs --verbose in -p)
///   --include-partial-messages               # token-level `stream_event`s (text_delta, input_json_delta)
///   --tools ""                               # no built-in tools at all: no Bash, Read, Edit, Agent, Web…
///   --system-prompt <HeadOffice.systemPrompt># replaces Claude Code's own prompt entirely
///   --mcp-config '{"mcpServers":{"binman":{"type":"stdio","command":"<BinMan>","args":["--mcp"]}}}'
///   --strict-mcp-config                      # only our server; the user's own MCP servers are ignored
///   --allowedTools mcp__binman__disk_overview,…   # our tools run without a permission prompt
///   --permission-mode dontAsk                # anything not allowed is refused, never asked about
///   --setting-sources ""                     # ignore user/project settings: no user hooks or permission
///                                            # rules run inside head office (sign-in still works)
///   --disable-slash-commands                 # no skills
///   --max-turns 16 --max-budget-usd 1        # guards: an agent loop can't run away
///   --session-id <new uuid>  |  --resume <uuid>   # first turn names the conversation; later turns resume it
///   [--model <alias>]                        # only when the user picked one; otherwise the CLI default
/// ```
/// The prompt goes on stdin (no argv length limit, not visible in `ps`). `--max-turns` is accepted
/// though not listed in `--help`. `--no-session-persistence` is *not* used: it makes `--resume`
/// impossible, and resuming is how follow-ups keep their context. Sessions are saved by the CLI
/// under `~/.claude/projects/<working directory>`, so every run uses the same dedicated working
/// directory (`HeadOffice.workingDirectory`).
///
/// An older CLI that lacks a flag exits 1 with `error: unknown option '--…'` on stderr before
/// printing anything; that's reported as `ChatFailure.cliTooOld`.
public struct ClaudeCLI: Sendable, Equatable {
    public let executable: URL

    public init(executable: URL) {
        self.executable = executable
    }

    // MARK: Finding it

    /// Where installers put `claude`, most likely first. A GUI app's PATH is only
    /// `/usr/bin:/bin:/usr/sbin:/sbin`, so none of these are found through PATH alone.
    public static func searchPaths(home: String) -> [String] {
        [
            "\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
            "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/.yarn/bin",
            "\(home)/Library/pnpm", "/usr/bin", "/bin",
        ]
    }

    /// Node version managers keep `node` (which an npm-installed `claude` needs) under versioned
    /// folders; the newest of each is added to PATH.
    static func nodeManagerPaths(home: String) -> [String] {
        let roots = ["\(home)/.nvm/versions/node", "\(home)/.fnm/node-versions", "\(home)/Library/Application Support/fnm/node-versions"]
        return roots.compactMap { root in
            guard let versions = try? FileManager.default.contentsOfDirectory(atPath: root),
                  let newest = versions.max(by: { $0.compare($1, options: .numeric) == .orderedAscending }) else { return nil }
            let bin = root.hasSuffix("node-versions") ? "\(root)/\(newest)/installation/bin" : "\(root)/\(newest)/bin"
            return FileManager.default.fileExists(atPath: bin) ? bin : nil
        }
    }

    /// The first executable `claude` in the usual places, then anywhere on PATH.
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment,
                              home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> ClaudeCLI? {
        let pathDirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        for dir in searchPaths(home: home) + pathDirs where seen.insert(dir).inserted {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent("claude")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return ClaudeCLI(executable: candidate) }
        }
        return nil
    }

    // MARK: Running it

    /// PATH for the CLI: its own folder, the usual install places and node managers, then whatever
    /// we were given. Session variables from a Claude Code that launched *us* (when developing) are
    /// dropped, so the child doesn't think it's nested inside another session.
    public func environment(base: [String: String] = ProcessInfo.processInfo.environment,
                            home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String: String] {
        var env = base
        for key in Self.inheritedSessionKeys { env.removeValue(forKey: key) }
        var dirs = [executable.deletingLastPathComponent().path]
        dirs += Self.searchPaths(home: home) + Self.nodeManagerPaths(home: home)
        dirs += (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var seen = Set<String>()
        env["PATH"] = dirs.filter { seen.insert($0).inserted }.joined(separator: ":")
        if env["HOME"] == nil { env["HOME"] = home }
        return env
    }

    static let inheritedSessionKeys = [
        "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_CHILD_SESSION",
        "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_PID", "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN",
        "CLAUDE_CODE_EXECPATH", "CLAUDE_CODE_CHILD_NOTES_DIR", "CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS",
        "CLAUDE_AGENT_SDK_VERSION", "CLAUDE_CODE_ARTIFACT", "CLAUDE_EFFORT", "AI_AGENT",
    ]

    public enum Conversation: Sendable, Equatable {
        /// The first turn: the CLI creates the conversation under this id.
        case start(id: String)
        /// A follow-up: the CLI loads the saved conversation and adds to it.
        case resume(id: String)
    }

    public struct RunOptions: Sendable, Equatable {
        public var systemPrompt: String
        /// The program the CLI starts as our MCP server (this app's own executable) and its arguments.
        public var mcpCommand: String
        public var mcpArguments: [String]
        public var conversation: Conversation
        /// Nil leaves the CLI's default model.
        public var model: String?
        public var maxTurns: Int
        public var maxBudgetUSD: Double?

        public init(systemPrompt: String, mcpCommand: String, mcpArguments: [String] = ["--mcp"],
                    conversation: Conversation, model: String? = nil, maxTurns: Int = 16, maxBudgetUSD: Double? = 1) {
            self.systemPrompt = systemPrompt
            self.mcpCommand = mcpCommand
            self.mcpArguments = mcpArguments
            self.conversation = conversation
            self.model = model
            self.maxTurns = maxTurns
            self.maxBudgetUSD = maxBudgetUSD
        }
    }

    /// The `--mcp-config` JSON: one stdio server, ours.
    public static func mcpConfig(command: String, arguments: [String]) -> String {
        let config: JSONValue = ["mcpServers": [MCPTools.serverName: [
            "type": "stdio", "command": .string(command), "args": .array(arguments.map { .string($0) }),
        ]]]
        return config.compactString
    }

    /// Every argument after the executable. See the type's documentation for what each is for.
    public static func arguments(_ options: RunOptions) -> [String] {
        var args = [
            "-p",
            "--output-format", "stream-json", "--verbose",
            "--include-partial-messages",
            "--tools", "",
            "--system-prompt", options.systemPrompt,
            "--mcp-config", mcpConfig(command: options.mcpCommand, arguments: options.mcpArguments),
            "--strict-mcp-config",
            "--allowedTools", MCPTools.allowedToolNames.joined(separator: ","),
            "--permission-mode", "dontAsk",
            "--setting-sources", "",
            "--disable-slash-commands",
            "--max-turns", String(max(1, options.maxTurns)),
        ]
        if let budget = options.maxBudgetUSD { args += ["--max-budget-usd", String(format: "%.2f", budget)] }
        if let model = options.model, !model.isEmpty { args += ["--model", model] }
        switch options.conversation {
        case .start(let id): args += ["--session-id", id]
        case .resume(let id): args += ["--resume", id]
        }
        return args
    }

    // MARK: Version

    /// `claude --version`'s number ("2.1.332"), or nil if it wouldn't say within a few seconds.
    public func version(timeout: TimeInterval = 5) -> String? {
        guard let child = try? ChildProcess.spawn(executable: executable.path, arguments: ["--version"],
                                                  environment: environment(), directory: NSTemporaryDirectory()) else { return nil }
        close(child.stdin)
        let killer = DispatchWorkItem { child.terminateGroup(signal: SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let output = ChildProcess.readAll(child.stdout)
        close(child.stderr)
        _ = child.wait()
        killer.cancel()
        return Self.parseVersion(String(decoding: output, as: UTF8.self))
    }

    /// "2.1.332 (Claude Code)" → "2.1.332".
    public static func parseVersion(_ text: String) -> String? {
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").first.map(String.init) ?? ""
        let parts = first.split(separator: ".")
        return parts.count >= 2 && parts.allSatisfy({ Int($0) != nil }) ? first : nil
    }
}
