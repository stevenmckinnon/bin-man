import Foundation
import Testing
@testable import BinManCore

@Suite struct ClaudeCLITests {
    let options = ClaudeCLI.RunOptions(systemPrompt: "Be a crab.", mcpCommand: "/Apps/Bin Man.app/Contents/MacOS/BinMan",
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
        #expect(server["args"] == ["--mcp"])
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

    @Test func theEnvironmentFindsThingsFromAGUIAppAndDropsNestedSessionVariables() {
        let cli = ClaudeCLI(executable: URL(fileURLWithPath: "/Users/x/.local/bin/claude"))
        let env = cli.environment(base: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "CLAUDECODE": "1",
                                         "CLAUDE_CODE_ENTRYPOINT": "cli", "ANTHROPIC_API_KEY": "keep-me", "HOME": "/Users/x"],
                                  home: "/Users/x")
        let path = env["PATH"]?.split(separator: ":").map(String.init) ?? []
        #expect(path.first == "/Users/x/.local/bin")
        #expect(path.contains("/opt/homebrew/bin"))
        #expect(path.contains("/usr/sbin"))
        #expect(Set(path).count == path.count)   // no duplicates
        #expect(env["CLAUDECODE"] == nil && env["CLAUDE_CODE_ENTRYPOINT"] == nil)
        #expect(env["ANTHROPIC_API_KEY"] == "keep-me")   // the user's own auth settings pass through
    }

    @Test func locatesTheCLIOnPathWhenNotInTheUsualPlaces() throws {
        let dir = try TempDir()
        let fake = try dir.file("bin/claude", bytes: 10)
        chmod(fake.path, 0o755)
        let found = ClaudeCLI.locate(environment: ["PATH": dir.path("bin").path], home: dir.path("nohome").path)
        // A real install in /opt/homebrew or /usr/local would win; otherwise ours on PATH is found.
        #expect(found != nil)
        if let found, !found.executable.path.hasPrefix("/opt/homebrew"), !found.executable.path.hasPrefix("/usr/local") {
            #expect(found.executable.path == fake.path)
        }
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
