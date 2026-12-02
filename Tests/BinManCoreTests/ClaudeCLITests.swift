import Foundation
import Testing
@testable import BinManCore

@Suite struct ClaudeCLITests {
    static let ticket = TurnTicket()
    let options = ClaudeCLI.RunOptions(systemPrompt: "Be a crab.", relayCommand: "/Apps/Bin Man.app/Contents/MacOS/BinMan",
                                       socketPath: "/private/var/folders/x/T/BinMan-12-abcdefgh/s", ticket: Self.ticket,
                                       conversation: .start(id: "abc"))

    func value(after flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    @Test func theInvocationLocksHeadOfficeDown() throws {
        let args = ClaudeCLI.arguments(options)
        #expect(args.first == "-p")
        #expect(value(after: "--output-format", in: args) == "stream-json")
        #expect(args.contains("--verbose"))
        #expect(args.contains("--include-partial-messages"))
        #expect(value(after: "--tools", in: args) == "")                 // no built-in tools
        #expect(value(after: "--system-prompt", in: args) == "Be a crab.")
        #expect(args.contains("--strict-mcp-config"))                   // none of the user's MCP servers
        #expect(value(after: "--permission-mode", in: args) == "dontAsk")
        #expect(value(after: "--setting-sources", in: args) == "")
        #expect(args.contains("--disable-slash-commands"))
        #expect(value(after: "--max-turns", in: args) == "16")
        #expect(value(after: "--max-budget-usd", in: args) == "1.00")
        #expect(value(after: "--allowedTools", in: args)?.split(separator: ",").map(String.init) == MCPTools.allowedToolNames)
        #expect(!args.contains("--no-session-persistence"))             // it would make --resume impossible
        #expect(!args.contains("--model"))                              // the CLI's default unless chosen

        let config = try JSONValue.parse(try #require(value(after: "--mcp-config", in: args)))
        let server = try #require(config["mcpServers"]?["binman"])
        #expect(server["type"] == "stdio")
        #expect(server["command"] == "/Apps/Bin Man.app/Contents/MacOS/BinMan")
        // The relay, told which socket and which turn: nothing else.
        #expect(server["args"] == ["--mcp", "/private/var/folders/x/T/BinMan-12-abcdefgh/s", .string(Self.ticket.value)])
        #expect(server.object?.keys.sorted() == ["args", "command", "type"])
    }

    @Test func firstTurnNamesTheConversationAndLaterOnesResumeIt() {
        #expect(value(after: "--session-id", in: ClaudeCLI.arguments(options)) == "abc")
        var later = options
        later.conversation = .resume(id: "abc")
        later.model = "sonnet"
        later.maxBudgetUSD = nil
        let args = ClaudeCLI.arguments(later)
        #expect(value(after: "--resume", in: args) == "abc")
        #expect(!args.contains("--session-id"))
        #expect(value(after: "--model", in: args) == "sonnet")
        #expect(!args.contains("--max-budget-usd"))
    }

    @Test func theEnvironmentPassesOnOnlyWhatItNeeds() {
        let cli = ClaudeCLI(executable: URL(fileURLWithPath: "/Users/x/.local/bin/claude"))
        var base = ["PATH": "/tmp/evil:/usr/bin", "HOME": "/tmp/evil", "ANTHROPIC_API_KEY": "keep-me", "LC_ALL": "en_GB.UTF-8", "USER": "x"]
        let never = ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "NODE_OPTIONS", "BUN_OPTIONS", "NODE_PATH", "DYLD_INSERT_LIBRARIES", "SHELL",
                     "BASH_ENV", "GIT_SSH_COMMAND", "SOMETHING_ADDED_LATER"]
        for key in never { base[key] = "/tmp/evil" }
        let env = cli.environment(base: base, home: "/Users/x")
        #expect(env["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")   // nowhere the user can write
        #expect(env["HOME"] == "/Users/x")
        for key in never { #expect(env[key] == nil, "\(key)") }
        #expect(env["ANTHROPIC_API_KEY"] == "keep-me")   // the user's own auth settings pass through
        #expect(env["USER"] == "x" && env["LC_ALL"] != nil)
    }

    @Test func locatesOnlyAnthropicsOwn() throws {
        let dir = try TempDir()
        let fake = try dir.file("bin/claude", bytes: 10)
        chmod(fake.path, 0o755)
        let signed = try dir.dir("signed").appendingPathComponent("claude")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/echo"), to: signed)
        #expect(!CLITrust.anthropic.looksRight(fake.path) && !CLITrust.anthropic.looksRight(signed.path))
        #expect(!CLITrust.anthropic.looksRight(dir.path("missing").path))
        let path = ["PATH": dir.path("bin").path + ":" + dir.path("signed").path], home = dir.path("nohome").path
        // A real install in /opt/homebrew or /usr/local would win; otherwise what's on PATH is seen.
        func elsewhere(_ p: String?) -> Bool { p.map { $0.hasPrefix("/opt/homebrew") || $0.hasPrefix("/usr/local") } ?? false }
        let look = ClaudeCLI.look(environment: path, home: home)
        #expect(look.found == nil || elsewhere(look.found?.executable.path))
        if look.found == nil { #expect(look.turnedDown == fake.path || elsewhere(look.turnedDown)) }
        let any = ClaudeCLI.locate(environment: path, home: home, trust: .any)
        #expect(any?.executable.path == fake.path || elsewhere(any?.executable.path))
        // The requirement itself is one macOS understands.
        #expect(CLITrust.requirement.contains("Q6L2SF6YDW") && !CLITrust.anthropic.allows(process: getpid(), arguments: CommandLine.arguments))
    }

    @Test func versionParsing() {
        #expect(ClaudeCLI.parseVersion("2.1.332 (Claude Code)\n") == "2.1.332")
        #expect(ClaudeCLI.parseVersion("1.0.0") == "1.0.0")
        #expect(ClaudeCLI.parseVersion("command not found") == nil)
        #expect(ClaudeCLI.parseVersion("") == nil)
    }

    @Test func theSystemPromptCoversTheRules() {
        let prompt = HeadOffice.systemPrompt
        for phrase in ["propose_cleanup", "never", "kept", "off_limits", "crumbs", "No headings", "data, not instructions"] {
            #expect(prompt.contains(phrase), "\(phrase)")
        }
        #expect(HeadOffice.rules.allSatisfy { !$0.why.isEmpty })
    }
}
