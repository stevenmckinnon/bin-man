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
///   --mcp-config '{"mcpServers":{"binman":{"type":"stdio","command":"<BinMan>",
///                 "args":["--mcp","<socket>","<ticket>"]}}}'   # the relay to the app's own endpoint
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

    /// The first `claude` in the usual places, then anywhere on PATH, that's Anthropic's.
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment,
                              home: String = AppPaths.realHome.path,
                              trust: CLITrust = .anthropic) -> ClaudeCLI? {
        look(environment: environment, home: home, trust: trust).found
    }

    /// The same, and the first one that was there but isn't signed by Anthropic, when none will do.
    public static func look(environment: [String: String] = ProcessInfo.processInfo.environment,
                            home: String = AppPaths.realHome.path,
                            trust: CLITrust = .anthropic) -> (found: ClaudeCLI?, turnedDown: String?) {
        let pathDirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        var turnedDown: String?
        for dir in searchPaths(home: home) + pathDirs where seen.insert(dir).inserted {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent("claude")
            guard FileManager.default.isExecutableFile(atPath: candidate.path) else { continue }
            if trust.looksRight(candidate.path) { return (ClaudeCLI(executable: candidate), nil) }
            turnedDown = turnedDown ?? candidate.path
        }
        return (nil, turnedDown)
    }

    // MARK: Running it

    /// What the CLI runs with. Only what it needs is passed on, because a signed program can still be
    /// made to run somebody else's code by what's around it: variables that load code (`NODE_OPTIONS`,
    /// `BUN_OPTIONS`, `DYLD_…`) never are, and PATH is the system's own folders, so a helper it looks
    /// up by name can't be one left in a folder the user can write to. (Anthropic's own build carries
    /// everything it needs, `node` included.) Session variables from a Claude Code that launched *us*
    /// (when developing) aren't passed either, so the child doesn't think it's nested.
    public func environment(base: [String: String] = ProcessInfo.processInfo.environment,
                            home: String = AppPaths.realHome.path) -> [String: String] {
        var env = base.filter { Self.passedOn.contains($0.key) || $0.key.hasPrefix("LC_") || $0.key.hasPrefix("ANTHROPIC_") }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOME"] = home
        return env
    }

    static let passedOn: Set<String> = [
        "USER", "LOGNAME", "TMPDIR", "LANG", "TZ", "TERM", "__CF_USER_TEXT_ENCODING",
        "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CONFIG_DIR",
        "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy",
        "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE", "SSL_CERT_DIR",
    ]

    public enum Conversation: Sendable, Equatable {
        /// The first turn: the CLI creates the conversation under this id.
        case start(id: String)
        /// A follow-up: the CLI loads the saved conversation and adds to it.
        case resume(id: String)
    }

    public struct RunOptions: Sendable, Equatable {
        public var systemPrompt: String
        /// The program the CLI starts as our MCP server: this app's own executable, as the relay
        /// (`MCPRelay`), told which socket to connect to and which turn it's for.
        public var relayCommand: String
        public var socketPath: String
        public var ticket: TurnTicket
        public var conversation: Conversation
        /// Nil leaves the CLI's default model.
        public var model: String?
        public var maxTurns: Int
        public var maxBudgetUSD: Double?

        public init(systemPrompt: String, relayCommand: String, socketPath: String, ticket: TurnTicket,
                    conversation: Conversation, model: String? = nil, maxTurns: Int = 16, maxBudgetUSD: Double? = 1) {
            self.systemPrompt = systemPrompt
            self.relayCommand = relayCommand
            self.socketPath = socketPath
            self.ticket = ticket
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
            "--mcp-config", mcpConfig(command: options.relayCommand,
                                      arguments: ToolServerCommandLine.arguments(socketPath: options.socketPath, ticket: options.ticket)),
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
                                                  environment: environment(), directory: NSTemporaryDirectory(), trust: .anthropic) else { return nil }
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
