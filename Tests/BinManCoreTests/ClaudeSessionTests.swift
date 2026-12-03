import Foundation
import os
import Testing
@testable import BinManCore

/// `ClaudeSession` against a fake `claude`: a shell script that replays fixtures, hangs, floods its
/// pipes or fails like an old CLI, or starts the relay it's told to and talks MCP through it
/// (`HeadOfficeEndToEndTests`). No real CLI, no network, nothing outside a temp folder.
///
/// Every run's turn is watched (`Turns`): registered while `claude` is held, ended however the
/// run ends.
@Suite(.serialized) struct ClaudeSessionTests {
    let dir: TempDir
    let script: URL
    let turns = Turns()

    init() throws {
        dir = try TempDir()
        script = try FakeClaude.install(in: dir)
    }

    func session(mode: String, fixture: String? = nil, responsibility: Responsibility = .live) throws -> ClaudeSession {
        var env = ["FAKE_DIR": dir.url.path, "FAKE_MODE": mode]
        if let fixture {
            env["FAKE_FIXTURE"] = try #require(Bundle.module.url(forResource: fixture, withExtension: "ndjson", subdirectory: "Fixtures")).path
        }
        var config = ClaudeSession.Configuration(
            systemPrompt: "test", relayCommand: "/nonexistent/BinMan", tools: turns, workingDirectory: dir.path("work"),
            cli: ClaudeCLI(executable: script), environment: env)
        config.trust = .any
        config.responsibility = responsibility
        return ClaudeSession(configuration: config)
    }

    func collect(_ stream: AsyncThrowingStream<ChatEvent, Error>) async -> (events: [ChatEvent], failure: Error?) {
        var events: [ChatEvent] = []
        do {
            for try await event in stream { events.append(event) }
            return (events, nil)
        } catch {
            return (events, error)
        }
    }

    func invocations() throws -> [String] {
        try String(contentsOf: dir.path("args"), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    func alive(_ pidFile: String) -> Bool {
        guard let text = try? String(contentsOf: dir.path(pidFile), encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return kill(pid, 0) == 0
    }

    @Test(.timeLimit(.minutes(1))) func aTurnStreamsAndTheNextOneResumes() async throws {
        let session = try session(mode: "fixture", fixture: "stream-tools-proposal")
        #expect(!session.isContinuing)
        let first = await collect(session.send("Have a look"))
        #expect(first.failure == nil)
        #expect(first.events.contains { if case .proposal = $0 { true } else { false } })
        guard case .finished = first.events.last else { Issue.record("no finish"); return }
        #expect(try String(contentsOf: dir.path("stdin"), encoding: .utf8) == "Have a look")   // the prompt goes on stdin
        #expect(session.isContinuing)
        #expect(session.sessionID == "0f0e06a5-ef61-42ff-b707-96e299c3acf7")

        let second = await collect(session.send("And?"))
        #expect(second.failure == nil)
        let calls = try invocations()
        #expect(calls.count == 2)
        #expect(calls[0].contains("--session-id"))
        #expect(calls[1].contains("--resume 0f0e06a5-ef61-42ff-b707-96e299c3acf7"))
        #expect(!session.isRunning)

        session.reset()
        #expect(!session.isContinuing)
        _ = await collect(session.send("Fresh"))
        #expect(try invocations()[2].contains("--session-id"))
    }

    /// Started on its own (where this macOS can) and the old way: either way the group goes.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func cancelStopsTheWholeProcessTreePromptly(onItsOwn: Bool) async throws {
        let responsibility: Responsibility = onItsOwn ? .live : .unavailable
        let session = try session(mode: "hang", responsibility: responsibility)
        #expect(session.isolation == nil)
        let stream = session.send("Wait forever")
        var iterator = stream.makeAsyncIterator()
        let first = try await iterator.next()
        #expect(first == .started(sessionID: "s-hang"))
        // Wait for the fake to record its grandchild.
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: dir.path("child").path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(alive("pid") && alive("child"))
        #expect(session.isRunning)
        #expect(session.isolation == HeadOfficeIsolation.expected(responsibility))

        let started = Date()
        session.cancel()
        do {
            _ = try await iterator.next()
            Issue.record("the stream should have ended with cancelled")
        } catch {
            #expect(error as? ChatFailure == .cancelled)
        }
        #expect(Date().timeIntervalSince(started) < 0.5)
        #expect(session.cancelAndWait(timeout: 3))
        for _ in 0..<50 where alive("child") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!alive("pid"))
        #expect(!alive("child"))    // the grandchild went too: it was in the same process group
        #expect(!session.isRunning)
    }

    @Test(.timeLimit(.minutes(1))) func oneRunAtATimeAndASendAfterCancelWaitsItsTurn() async throws {
        let session = try session(mode: "hang")
        let stream = session.send("one")
        var iterator = stream.makeAsyncIterator()
        _ = try await iterator.next()
        let busy = await collect(session.send("two"))
        #expect(busy.failure as? ChatFailure == .busy)

        session.cancel()
        // Straight after a cancel the next send is accepted (it waits for the old process to go).
        let followUp = session.send("three")
        session.cancel()
        let result = await collect(followUp)
        #expect(result.failure as? ChatFailure == .cancelled)
        // It goes, however busy the machine: often by the SIGKILL 1.5 s after the polite signal, and on
        // CI's shared runner that has taken more than the app's own 3 s to land. How promptly is
        // `cancelStopsTheWholeProcessTreePromptly`'s business.
        #expect(session.cancelAndWait(timeout: 20))
    }

    @Test(.timeLimit(.minutes(1))) func floodedPipesNeverDeadlock() async throws {
        let session = try session(mode: "big")
        let result = await collect(session.send("Talk a lot"))
        #expect(result.failure == nil)
        let text = result.events.compactMap { if case .textDelta(let t) = $0 { t } else { nil } }.joined()
        #expect(text.count == 40_000 * 100)   // 4 MB of text through, with 2.5 MB of stderr alongside
        guard case .finished = result.events.last else { Issue.record("no finish"); return }
    }

    @Test(.timeLimit(.minutes(1))) func anOldCLIOrACrashIsReportedNotSwallowed() async throws {
        let old = await collect(try session(mode: "old").send("hi"))
        #expect(old.failure as? ChatFailure == .cliTooOld("error: unknown option '--include-partial-messages'"))

        let crashed = await collect(try session(mode: "crash").send("hi"))
        #expect(crashed.events == [.started(sessionID: "s-crash")])
        #expect(crashed.failure as? ChatFailure == .cliError("Segmentation fault"))
    }

    @Test(.timeLimit(.minutes(1))) func aSignedOutCLIIsNotSignedIn() async throws {
        let result = await collect(try session(mode: "fixture", fixture: "stream-not-signed-in").send("hi"))
        #expect(result.failure as? ChatFailure == .notSignedIn)
        #expect(!result.events.contains { if case .textDelta = $0 { true } else { false } })
    }

    /// The same fake, as the app would meet it: not Anthropic's, so none of it runs.
    @Test(.timeLimit(.minutes(1))) func aClaudeThatIsntAnthropicsNeverRuns() async throws {
        let fake = ["FAKE_DIR": dir.url.path, "FAKE_MODE": "crash"]
        // Signed by somebody else entirely, with the right name.
        let other = dir.path("other/claude")
        try dir.dir("other")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/touch"), to: other)
        for command in [script, other] {
            let session = ClaudeSession(configuration: .init(systemPrompt: "t", relayCommand: "/x", tools: turns, workingDirectory: dir.path("work"),
                                                             cli: ClaudeCLI(executable: command), environment: fake))
            let result = await collect(session.send("hi"))
            #expect(result.failure as? ChatFailure == .notTrusted(command.path))
            #expect(result.events.isEmpty)
            #expect(!session.isRunning)
        }
        #expect(!dir.exists("args") && !dir.exists("stdin"))
        #expect(ClaudeCLI(executable: script).version() == nil)
        #expect(!dir.exists("args"))
        #expect(turns.begun.isEmpty && turns.live.isEmpty)
    }

    /// Every way of starting it: on its own, the kernel's refusal, and the older check before it's let go.
    @Test(.timeLimit(.minutes(1))) func claudeGetsTheDefaultSIGPIPEEvenThoughTheAppIgnoresIt() throws {
        // The app ignores SIGPIPE from its first line (`Launcher`); an ignored signal is inherited
        // across exec unless whoever starts the child resets it, and claude (and what it runs)
        // expects the default. Ignored here too, as in the app: for the rest of this test run.
        signal(SIGPIPE, SIG_IGN)
        #expect(Self.ignores(SIGPIPE, getpid()) == true)
        let env = ["PATH": "/usr/bin:/bin"], place = dir.url.path
        var children = [try ChildProcess.spawnStopped(executable: "/bin/sleep", arguments: ["5"], environment: env, directory: place, trust: .any)]
        if Responsibility.live.setDisclaim != nil {
            children.append(try ChildProcess.spawnStopped(executable: "/bin/sleep", arguments: ["5"], environment: env, directory: place,
                                                          trust: .any, disclaim: .live))
            #expect(children.last?.isolation == .onItsOwn)
        }
        if #available(macOS 14.4, *) {
            children.append(try ChildProcess.launch(executable: "/bin/sleep", arguments: ["5"], environment: env, directory: place, trust: .any))
        }
        for child in children {
            #expect(Self.ignores(SIGPIPE, child.pid) == false, "\(child.pid)")
            child.terminateGroup(signal: SIGKILL)
            _ = child.wait()
            [child.stdin, child.stdout, child.stderr].forEach { close($0) }
        }
    }

    /// Whether the kernel has `signal` as ignored for `pid` (`p_sigignore`), or nil if it can't say.
    static func ignores(_ signal: Int32, _ pid: pid_t) -> Bool? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_proc.p_sigignore & (UInt32(1) << UInt32(signal - 1)) != 0
    }

    @Test(.timeLimit(.minutes(1))) func neitherWayOfStartingItRunsAnImpostor() throws {
        typealias Start = (String, [String], CLITrust) throws -> ChildProcess
        let env = ["PATH": "/usr/bin:/bin"], place = dir.url.path
        var ways: [Start] = [{ try ChildProcess.spawnStopped(executable: $0, arguments: $1, environment: env, directory: place, trust: $2) }]
        // On its own: the same check, made while it's suspended, before it's let go.
        if Responsibility.live.setDisclaim != nil {
            ways.append { try ChildProcess.spawnStopped(executable: $0, arguments: $1, environment: env, directory: place, trust: $2,
                                                        disclaim: .live) }
        }
        // And as `spawn` chooses, with a stand-in for the call, so it's covered on any macOS.
        ways.append { try ChildProcess.spawn(executable: $0, arguments: $1, environment: env, directory: place, trust: $2,
                                             responsibility: DisclaimTests.saysYes()) }
        if #available(macOS 14.4, *) {
            ways.append { try ChildProcess.launch(executable: $0, arguments: $1, environment: env, directory: place, trust: $2) }
        }
        let note = dir.path("ran").path
        try Data("#!/bin/sh\ntouch '\(note)'\n".utf8).write(to: dir.path("sh"))
        chmod(dir.path("sh").path, 0o755)
        for start in ways {
            for (program, arguments) in [("/usr/bin/touch", [note]), (dir.path("sh").path, [])] {
                #expect(throws: ChildProcess.NotTrusted.self) { try start(program, arguments, .anthropic) }
                #expect(!dir.exists("ran"), "\(program)")
            }
            // Trusted, it runs, in a group of its own, and says how it ended.
            let child = try start("/bin/sh", ["-c", "echo hello; exit 3"], .any)
            close(child.stdin); close(child.stderr)
            #expect(String(decoding: ChildProcess.readAll(child.stdout), as: UTF8.self) == "hello\n")
            #expect(child.wait() == 3)
            let stuck = try start("/bin/sleep", ["60"], .any)
            #expect(getpgid(stuck.pid) == stuck.pid)
            #expect(CLITrust.arguments(of: stuck.pid) == ["/bin/sleep", "60"])
            stuck.terminateGroup()
            #expect(stuck.wait() == 128 + SIGTERM)
            [stuck.stdin, stuck.stdout, stuck.stderr].forEach { close($0) }
            // A script whose interpreter is the real thing: its arguments give it away.
            try Data("#!/bin/cat -u\n".utf8).write(to: dir.path("trick"))
            chmod(dir.path("trick").path, 0o755)
            let trick = try start(dir.path("trick").path, ["-"], .any)
            let seen = CLITrust.arguments(of: trick.pid) ?? []
            #expect(seen.count == 4 && seen.prefix(2) == ["/bin/cat", "-u"] && seen.last == "-")
            trick.terminateGroup(signal: SIGKILL)
            _ = trick.wait()
            [trick.stdin, trick.stdout, trick.stderr].forEach { close($0) }
        }
    }

    @Test(.timeLimit(.minutes(1))) func aMissingExecutableIsAnErrorNotAHang() async throws {
        let session = ClaudeSession(configuration: .init(systemPrompt: "x", relayCommand: "/x", tools: turns, workingDirectory: dir.path("work"),
                                                         cli: ClaudeCLI(executable: dir.path("missing"))))
        let result = await collect(session.send("hi"))
        guard case .cliError = result.failure as? ChatFailure else { Issue.record("expected cliError, got \(String(describing: result.failure))"); return }
        // It never started, so no turn was registered; and none is left live.
        #expect(turns.begun.isEmpty)
        #expect(turns.live.isEmpty)
        #expect(turns.ended.count == 1)
    }

    // MARK: The turn's lifecycle

    @Test(.timeLimit(.minutes(1))) func theTurnIsRegisteredWhileClaudeIsHeldAndEndedBeforeTheStreamEnds() async throws {
        // At the moment it's registered, the fake hasn't run a line (its first writes `args`).
        let args = dir.path("args").path
        turns.onBegin = { _ in FileManager.default.fileExists(atPath: args) }
        let session = try session(mode: "fixture", fixture: "stream-tools-proposal")
        let result = await collect(session.send("Have a look"))
        #expect(result.failure == nil)
        #expect(turns.live.isEmpty)   // already over when the stream ended
        let begun = try #require(turns.begun.first)
        #expect(turns.begun.count == 1)
        #expect(turns.ranEarly == [false])
        #expect(turns.ended == [begun.ticket])
        // Exactly what it was started with, its path first: the endpoint checks it again with
        // `CLITrust.allows` when the relay connects. Its pid is the fake's.
        #expect(begun.claudeArguments.first == script.path)
        let recorded = try #require(try invocations().first)
        #expect(recorded == begun.claudeArguments.dropFirst().joined(separator: " "))
        #expect(begun.trust == .any)
        // The relay it was told to start, with this turn's ticket and the endpoint's socket.
        let config = try JSONValue.parse(try #require(begun.claudeArguments.drop { $0 != "--mcp-config" }.dropFirst().first))
        #expect(config["mcpServers"]?["binman"]?["command"] == "/nonexistent/BinMan")
        #expect(config["mcpServers"]?["binman"]?["args"] == ["--mcp", .string(Turns.socketPath), .string(begun.ticket.value)])

        // The next turn gets a ticket of its own.
        _ = await collect(session.send("And?"))
        #expect(turns.begun.count == 2)
        #expect(Set(turns.begun.map(\.ticket)).count == 2)
        #expect(turns.live.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func cancellingEndsTheTurnAtOnce() async throws {
        let session = try session(mode: "hang")
        var iterator = session.send("Wait forever").makeAsyncIterator()
        _ = try await iterator.next()
        #expect(turns.live.count == 1)
        session.cancel()
        // Before the process tree has even gone.
        #expect(turns.live.isEmpty)
        #expect(session.cancelAndWait(timeout: 20))
        #expect(turns.live.isEmpty)
        #expect(turns.begun.count == 1)
    }

    @Test(.timeLimit(.minutes(1))) func aClaudeThatExitsEarlyLeavesNoTurnLive() async throws {
        for mode in ["old", "crash"] {
            _ = await collect(try session(mode: mode).send("hi"))
            #expect(turns.live.isEmpty, "\(mode)")
        }
        #expect(turns.begun.count == 2)
        #expect(turns.ended.count == 2)
    }

    @Test(.timeLimit(.minutes(1))) func theTurnEndsWhenClaudesOutputEndsNotWhenItsReaped() async throws {
        // On macOS 14.4 and later Foundation reaps claude the moment it exits, freeing its pid
        // while the turn could still be live. The turn ends as soon as claude has nothing more to
        // say: here, while it's still there.
        let pidFile = dir.path("pid").path
        turns.onEnd = { _ in
            guard let text = try? String(contentsOfFile: pidFile, encoding: .utf8),
                  let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
            return kill(pid, 0) == 0
        }
        let started = Date()
        let result = await collect(try session(mode: "linger").send("hi"))
        #expect(result.failure == nil)
        #expect(Date().timeIntervalSince(started) >= 1.5)   // the run did wait for claude to go
        #expect(turns.aliveAtEnd == [true])
        #expect(turns.ended.count == 1 && turns.live.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func noEndpointMeansNoTurnAndNoClaude() async throws {
        turns.failure = "The path for head office's socket would be too long"
        let session = try session(mode: "fixture", fixture: "stream-tools-proposal")
        let result = await collect(session.send("Have a look"))
        #expect(result.failure as? ChatFailure == .toolsUnavailable("The path for head office's socket would be too long"))
        #expect(result.events.isEmpty)
        #expect(!dir.exists("args"))   // claude never started: there's no other way to the tools
        #expect(turns.begun.isEmpty && turns.live.isEmpty)
        #expect(!session.isRunning)

        // And the next turn tries again.
        turns.failure = nil
        let again = await collect(session.send("Have a look"))
        #expect(again.failure == nil)
        #expect(turns.begun.count == 1 && turns.live.isEmpty)
    }

    @Test func theAppsEndpointIsMadeOnceAndStaysStopped() throws {
        let folder = try ShortTempDir()
        let made = OSAllocatedUnfairLock(initialState: 0)
        let mac = try FakeMac()
        let tools = mac.tools()
        let endpoint = HeadOfficeEndpoint {
            made.withLock { $0 += 1 }
            return try MCPEndpoint(server: MCPServer(tools: tools), version: "1", verifier: Trusting(), parent: folder.path)
        }
        #expect(endpoint.folder == nil)   // nothing until head office is first asked
        let path = try endpoint.prepare()
        #expect(try endpoint.prepare() == path)
        #expect(made.withLock { $0 } == 1)
        let directory = try #require(endpoint.folder)
        #expect(FileManager.default.fileExists(atPath: path))
        endpoint.stop()
        #expect(!FileManager.default.fileExists(atPath: directory))
        #expect(throws: MCPEndpoint.SetupError.self) { try endpoint.prepare() }
        #expect(made.withLock { $0 } == 1)

        // One that can't be made fails the turn, and is tried again next time.
        let failing = HeadOfficeEndpoint {
            made.withLock { $0 += 1 }
            throw MCPEndpoint.SetupError(description: "no")
        }
        #expect(throws: MCPEndpoint.SetupError.self) { try failing.prepare() }
        #expect(throws: MCPEndpoint.SetupError.self) { try failing.prepare() }
        #expect(made.withLock { $0 } == 3)
    }
}

/// The fake `claude`, shared with the end-to-end suite.
enum FakeClaude {
    /// Writes the script into `dir` as `claude`.
    static func install(in dir: TempDir) throws -> URL {
        let script = dir.path("claude")
        try Data(body.utf8).write(to: script)
        chmod(script.path, 0o755)
        return script
    }

    static let body = #"""
    #!/bin/sh
    printf '%s\n' "$*" >> "$FAKE_DIR/args"
    cat > "$FAKE_DIR/stdin"
    case "$FAKE_MODE" in
      fixture) cat "$FAKE_FIXTURE" ;;
      hang)
        echo '{"type":"system","subtype":"init","session_id":"s-hang"}'
        echo $$ > "$FAKE_DIR/pid"
        sleep 60 &
        echo $! > "$FAKE_DIR/child"
        wait ;;
      big)
        echo '{"type":"system","subtype":"init","session_id":"s-big"}'
        yes 'noise noise noise noise noise noise noise noise noise noise noise noise noise noise' | head -n 30000 >&2 &
        yes '{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789"}}}' | head -n 40000
        wait
        echo '{"type":"result","subtype":"success","is_error":false,"session_id":"s-big","num_turns":1}' ;;
      old)
        echo "error: unknown option '--include-partial-messages'" >&2
        exit 1 ;;
      crash)
        echo '{"type":"system","subtype":"init","session_id":"s-crash"}'
        echo "Segmentation fault" >&2
        exit 139 ;;
      linger)
        # Says all it has to say, closes its output, and only then goes, a while later.
        echo $$ > "$FAKE_DIR/pid"
        echo '{"type":"system","subtype":"init","session_id":"s-linger"}'
        echo '{"type":"result","subtype":"success","is_error":false,"session_id":"s-linger","num_turns":1}'
        exec 1>&- 2>&-
        sleep 2 ;;
      relay)
        # As the real one does: start the MCP server the config names, as a direct child, and talk
        # JSON-RPC to it, one request and its reply at a time. Here over pipes (FIFOs).
        trap '' PIPE
        prev=""; config=""
        for a in "$@"; do [ "$prev" = "--mcp-config" ] && config="$a"; prev="$a"; done
        get() { printf '%s' "$config" | /usr/bin/plutil -extract "$1" raw -o - - ; }
        cmd=$(get mcpServers.binman.command)
        a0=$(get mcpServers.binman.args.0); a1=$(get mcpServers.binman.args.1); a2=$(get mcpServers.binman.args.2)
        echo '{"type":"system","subtype":"init","session_id":"s-relay"}'
        mkfifo "$FAKE_DIR/to-relay" "$FAKE_DIR/from-relay"
        "$cmd" "$a0" "$a1" "$a2" < "$FAKE_DIR/to-relay" > "$FAKE_DIR/from-relay" 2> "$FAKE_DIR/relay-stderr" &
        relay=$!
        echo $$ > "$FAKE_DIR/pid"
        echo $relay > "$FAKE_DIR/relay-pid"
        exec 3> "$FAKE_DIR/to-relay" 4< "$FAKE_DIR/from-relay"
        while IFS= read -r line; do
          printf '%s\n' "$line" >&3
          IFS= read -r reply <&4 || break
          printf '%s\n' "$reply" >> "$FAKE_DIR/replies"
        done < "$FAKE_REQUESTS"
        exec 3>&-
        wait $relay
        echo $? > "$FAKE_DIR/relay-status"
        echo '{"type":"result","subtype":"success","is_error":false,"session_id":"s-relay","num_turns":1}' ;;
    esac
    """#
}

/// Stands in for the app's endpoint in a session: records every turn registered and ended, and
/// which are live. `failure` makes `prepare` fail as an endpoint that can't be set up does.
final class Turns: TurnEndpoint {
    static let socketPath = "/nonexistent/BinMan-1-abcdefgh/s"

    private struct State {
        var begun: [MCPEndpoint.Turn] = []
        var ended: [TurnTicket] = []
        var live: Set<TurnTicket> = []
        var failure: String?
        var onBegin: (@Sendable (MCPEndpoint.Turn) -> Bool)?
        var ranEarly: [Bool] = []
        var onEnd: (@Sendable (TurnTicket) -> Bool)?
        var aliveAtEnd: [Bool] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var begun: [MCPEndpoint.Turn] { state.withLock { $0.begun } }
    var ended: [TurnTicket] { state.withLock { $0.ended } }
    var live: Set<TurnTicket> { state.withLock { $0.live } }
    /// What `onBegin` said at each registration.
    var ranEarly: [Bool] { state.withLock { $0.ranEarly } }
    var failure: String? {
        get { state.withLock { $0.failure } }
        set { state.withLock { $0.failure = newValue } }
    }
    /// Asked at registration (while `claude` is held): whether it had already run.
    var onBegin: (@Sendable (MCPEndpoint.Turn) -> Bool)? {
        get { state.withLock { $0.onBegin } }
        set { state.withLock { $0.onBegin = newValue } }
    }
    /// Asked the first time each turn is ended; what it said, in order.
    var onEnd: (@Sendable (TurnTicket) -> Bool)? {
        get { state.withLock { $0.onEnd } }
        set { state.withLock { $0.onEnd = newValue } }
    }
    var aliveAtEnd: [Bool] { state.withLock { $0.aliveAtEnd } }

    func prepare() throws -> String {
        if let failure { throw MCPEndpoint.SetupError(description: failure) }
        return Self.socketPath
    }

    func begin(_ turn: MCPEndpoint.Turn) {
        let check = onBegin
        let early = check?(turn)
        state.withLock { s in
            s.begun.append(turn)
            s.live.insert(turn.ticket)
            if let early { s.ranEarly.append(early) }
        }
    }

    /// Each ticket is noted once, however many times it's ended (the session ends a turn as soon
    /// as `claude`'s output ends, and again when the run is over).
    func end(_ ticket: TurnTicket) {
        let check = onEnd
        let first = state.withLock { s in !s.ended.contains(ticket) }
        let alive = first ? check?(ticket) : nil
        state.withLock { s in
            if !s.ended.contains(ticket) { s.ended.append(ticket) }
            s.live.remove(ticket)
            if let alive { s.aliveAtEnd.append(alive) }
        }
    }
}
