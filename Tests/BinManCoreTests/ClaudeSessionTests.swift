import Foundation
import Testing
@testable import BinManCore

/// `ClaudeSession` against a fake `claude`: a shell script that replays fixtures, hangs, floods its
/// pipes or fails like an old CLI. No real CLI, no network, nothing outside a temp folder.
@Suite(.serialized) struct ClaudeSessionTests {
    let dir: TempDir
    let script: URL

    init() throws {
        dir = try TempDir()
        script = dir.path("claude")
        let body = #"""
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
        esac
        """#
        try Data(body.utf8).write(to: script)
        chmod(script.path, 0o755)
    }

    func session(mode: String, fixture: String? = nil) throws -> ClaudeSession {
        var env = ["FAKE_DIR": dir.url.path, "FAKE_MODE": mode]
        if let fixture {
            env["FAKE_FIXTURE"] = try #require(Bundle.module.url(forResource: fixture, withExtension: "ndjson", subdirectory: "Fixtures")).path
        }
        var config = ClaudeSession.Configuration(
            systemPrompt: "test", mcpCommand: "/nonexistent/BinMan", workingDirectory: dir.path("work"),
            cli: ClaudeCLI(executable: script), environment: env)
        config.trust = .any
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

    @Test(.timeLimit(.minutes(1))) func cancelStopsTheWholeProcessTreePromptly() async throws {
        let session = try session(mode: "hang")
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
            let session = ClaudeSession(configuration: .init(systemPrompt: "t", mcpCommand: "/x", workingDirectory: dir.path("work"),
                                                             cli: ClaudeCLI(executable: command), environment: fake))
            let result = await collect(session.send("hi"))
            #expect(result.failure as? ChatFailure == .notTrusted(command.path))
            #expect(result.events.isEmpty)
            #expect(!session.isRunning)
        }
        #expect(!dir.exists("args") && !dir.exists("stdin"))
        #expect(ClaudeCLI(executable: script).version() == nil)
        #expect(!dir.exists("args"))
    }

    /// Both ways of starting it: the kernel's refusal, and the older check before it's let go.
    @Test(.timeLimit(.minutes(1))) func neitherWayOfStartingItRunsAnImpostor() throws {
        typealias Start = (String, [String], CLITrust) throws -> ChildProcess
        let env = ["PATH": "/usr/bin:/bin"], place = dir.url.path
        var ways: [Start] = [{ try ChildProcess.spawnStopped(executable: $0, arguments: $1, environment: env, directory: place, trust: $2) }]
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
        let session = ClaudeSession(configuration: .init(systemPrompt: "x", mcpCommand: "/x", workingDirectory: dir.path("work"),
                                                         cli: ClaudeCLI(executable: dir.path("missing"))))
        let result = await collect(session.send("hi"))
        guard case .cliError = result.failure as? ChatFailure else { Issue.record("expected cliError, got \(String(describing: result.failure))"); return }
    }
}
