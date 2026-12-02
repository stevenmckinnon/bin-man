import Foundation
import os

/// One conversation with head office, carried over as many turns as the user likes. Each turn
/// runs `claude -p` once (see `ClaudeCLI` for the exact invocation); the first names the
/// conversation with `--session-id`, later ones `--resume` it, so Claude remembers everything said
/// and every tool result.
///
/// One run at a time. `cancel()` stops the CLI and everything it started (it runs in its own
/// process group) and the stream ends with `ChatFailure.cancelled` straight away; a following
/// `send` waits for the old process to be gone before starting.
///
/// Both of the child's output pipes are read continuously on their own threads, so a long reply
/// or a chatty stderr can never fill a pipe and stall the CLI.
///
/// Tools: each turn gets a fresh `TurnTicket`. `claude`'s MCP config names the relay
/// (`BinMan --mcp <socket> <ticket>`); once `claude` has been started and checked, and before it's
/// let go, the turn is registered with `tools` (its pid and exactly the arguments it was started
/// with), so the relay it starts finds it waiting. The turn is ended as soon as `claude`'s output
/// ends (it has nothing more to say, so it needs no more tools), before it's waited for, and again
/// however the run ends: done, failed, cancelled. That matters because on macOS 14.4 and later
/// Foundation reaps `claude` the moment it exits, and its pid may then be given to another process
/// (the endpoint also checks `claude`'s start time, so that pid alone gets nothing). If the
/// endpoint can't be set up, the turn fails with `ChatFailure.toolsUnavailable` and `claude` isn't
/// started; there's no other way to the tools.
///
/// `claude` is started on its own where macOS allows (`ChildProcess`, `Responsibility`), so it holds
/// none of the access the user has given Bin Man; `isolation` says how the last one was started,
/// and it's logged for every run, as is a `claude` that couldn't be checked for having run anything
/// before it was let go (`RunCheck`).
public final class ClaudeSession: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var systemPrompt: String
        /// The program the CLI starts as the relay to `tools`: this app's own executable.
        public var relayCommand: String
        /// Where tool calls are answered: the app's endpoint.
        public var tools: any TurnEndpoint
        /// Where the CLI runs and keeps this app's conversations. Must stay the same across turns.
        public var workingDirectory: URL
        public var model: String?
        public var maxTurns: Int
        public var maxBudgetUSD: Double?
        /// Nil: find `claude` on every send (it may be installed while the app is open).
        public var cli: ClaudeCLI?
        /// Whose `claude` may be started. Anything but Anthropic's is for tests.
        public var trust: CLITrust = .anthropic
        /// Extra environment for the CLI (tests).
        public var environment: [String: String]?
        /// Developer aid: every byte the CLI prints on stdout is appended here (`--chat-probe --raw`).
        public var rawTranscript: URL?
        /// How `claude` is made responsible for itself: what this Mac offers, or a stand-in (tests).
        var responsibility: Responsibility = .live

        public init(systemPrompt: String = HeadOffice.systemPrompt, relayCommand: String, tools: any TurnEndpoint,
                    workingDirectory: URL = HeadOffice.workingDirectory, model: String? = nil, maxTurns: Int = 16,
                    maxBudgetUSD: Double? = 1, cli: ClaudeCLI? = nil, environment: [String: String]? = nil) {
            self.systemPrompt = systemPrompt
            self.relayCommand = relayCommand
            self.tools = tools
            self.workingDirectory = workingDirectory
            self.model = model
            self.maxTurns = maxTurns
            self.maxBudgetUSD = maxBudgetUSD
            self.cli = cli
            self.environment = environment
        }
    }

    /// One `claude -p` process and what we know about it.
    private final class Run: @unchecked Sendable {
        let continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
        /// Signalled once the process has been reaped.
        let done = DispatchSemaphore(value: 0)
        var child: ChildProcess?
        var cancelled = false
        var exited = false
        /// This run's turn and where it's registered, once there is one, so a cancel can end it
        /// at once. Like the fields above, read and written under the session's lock.
        var ticket: TurnTicket?
        var tools: (any TurnEndpoint)?
        init(continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation) { self.continuation = continuation }
    }

    private struct State {
        var conversationID: String?
        var resumable = false
        var current: Run?
        var isolation: HeadOfficeIsolation?
    }

    public var configuration: Configuration
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "head-office")

    public init(configuration: Configuration) {
        self.configuration = configuration
    }

    /// The CLI's id for this conversation, once a turn has started.
    public var sessionID: String? { state.withLock { $0.conversationID } }
    /// True when the next `send` continues an existing conversation rather than starting one.
    public var isContinuing: Bool { state.withLock { $0.resumable } }
    public var isRunning: Bool { state.withLock { $0.current.map { !$0.cancelled } ?? false } }
    /// How the last `claude` was started: on its own, or with Bin Man's access and why. Nil until
    /// one has been.
    public var isolation: HeadOfficeIsolation? { state.withLock { $0.isolation } }

    /// Forgets the conversation: the next `send` starts a new one. Stops any run first.
    public func reset() {
        cancel()
        state.withLock {
            $0.conversationID = nil
            $0.resumable = false
        }
    }

    /// Sends one message and streams the turn. Fails with `ChatFailure.busy` if a turn is running.
    public func send(_ text: String) -> AsyncThrowingStream<ChatEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: ChatEvent.self, throwing: Error.self)
        let run = Run(continuation: continuation)
        let previous: Run?? = state.withLock { s in
            if let current = s.current, !current.cancelled { return .none }
            let previous = s.current
            s.current = run
            return .some(previous)
        }
        guard case .some(let dying) = previous else {
            continuation.finish(throwing: ChatFailure.busy)
            return stream
        }
        continuation.onTermination = { [weak self, weak run] termination in
            // The consumer went away (view closed, task cancelled): stop the run too.
            if case .cancelled = termination, let run { self?.cancel(run) }
        }
        let thread = Thread { [self] in
            // A cancelled turn may still be dying; let it go before the next one touches the conversation.
            if let dying { _ = dying.done.wait(timeout: .now() + 5) }
            execute(run, text: text)
        }
        thread.name = "head-office run"
        // It parses `claude`'s output, which is recursive; `JSONValue` refuses deep nesting before
        // it starts, and this is room to spare besides.
        thread.stackSize = MCPEndpoint.serviceStackSize
        thread.start()
        return stream
    }

    /// Stops the running turn, if any. The stream ends with `ChatFailure.cancelled` at once; the
    /// process tree gets SIGTERM, then SIGKILL if it's still there a moment later.
    public func cancel() {
        guard let run = state.withLock({ $0.current }) else { return }
        cancel(run)
    }

    /// Cancels, then blocks until the process tree has been reaped (or `timeout` passes). For app
    /// quit and the probe, so nothing outlives us. Returns false on timeout.
    @discardableResult
    public func cancelAndWait(timeout: TimeInterval = 3) -> Bool {
        guard let run = state.withLock({ $0.current }) else { return true }
        cancel(run)
        return run.done.wait(timeout: .now() + timeout) == .success
    }

    private func cancel(_ run: Run) {
        let (child, turn): (ChildProcess?, (TurnTicket, any TurnEndpoint)?) = state.withLock { _ in
            guard !run.cancelled, !run.exited else { return (nil, nil) }
            run.cancelled = true
            let turn = run.ticket.flatMap { ticket in run.tools.map { (ticket, $0) } }
            return (run.child, turn)
        }
        run.continuation.finish(throwing: ChatFailure.cancelled)
        // The relay's connection is cut now, not when the process tree has gone. (If the turn is
        // registered after this, while `claude` is still being started, the run ends it itself.)
        if let (ticket, tools) = turn { tools.end(ticket) }
        guard let child else { return }
        log.notice("Cancelling head office run \(child.pid)")
        child.terminateGroup(signal: SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [state] in
            let alive = state.withLock { _ in !run.exited }
            if alive { child.terminateGroup(signal: SIGKILL) }
        }
    }

    // MARK: Running

    /// Frees the session for the next turn, *then* ends the stream, so a consumer that sends again
    /// the moment the stream ends never sees `busy`.
    private func complete(_ run: Run, failure: ChatFailure?) {
        state.withLock { s in
            run.exited = true
            if s.current === run { s.current = nil }
        }
        run.done.signal()
        if let failure { run.continuation.finish(throwing: failure) } else { run.continuation.finish() }
    }

    private func execute(_ run: Run, text: String) {
        if state.withLock({ _ in run.cancelled }) { return complete(run, failure: .cancelled) }

        let config = configuration
        var chosen = config.cli
        if chosen == nil {
            let look = ClaudeCLI.look(trust: config.trust)
            if look.found == nil, let path = look.turnedDown { return complete(run, failure: .notTrusted(path)) }
            chosen = look.found
        }
        guard let cli = chosen else { return complete(run, failure: .notInstalled) }

        // The app's end of the tools first: without it there's no turn, and nothing else is tried.
        let socketPath: String
        do {
            socketPath = try config.tools.prepare()
        } catch {
            log.error("Head office's tools couldn't be set up: \(String(describing: error), privacy: .private)")
            return complete(run, failure: .toolsUnavailable(String(describing: error)))
        }
        let ticket = TurnTicket()
        state.withLock { _ in
            run.ticket = ticket
            run.tools = config.tools
        }
        let outcome = converse(run, text: text, cli: cli, config: config, socketPath: socketPath, ticket: ticket)
        // However it went, the turn is over before anyone hears so.
        config.tools.end(ticket)
        complete(run, failure: outcome)
    }

    /// One `claude` run, from starting it to reaping it. Returns how it failed, if it did.
    private func converse(_ run: Run, text: String, cli: ClaudeCLI, config: Configuration,
                          socketPath: String, ticket: TurnTicket) -> ChatFailure? {
        let conversation: ClaudeCLI.Conversation = state.withLock { s in
            if s.resumable, let id = s.conversationID { return .resume(id: id) }
            let id = UUID().uuidString.lowercased()
            s.conversationID = id
            return .start(id: id)
        }
        let options = ClaudeCLI.RunOptions(systemPrompt: config.systemPrompt, relayCommand: config.relayCommand,
                                           socketPath: socketPath, ticket: ticket, conversation: conversation,
                                           model: config.model, maxTurns: config.maxTurns, maxBudgetUSD: config.maxBudgetUSD)
        try? FileManager.default.createDirectory(at: config.workingDirectory, withIntermediateDirectories: true)
        var env = cli.environment()
        config.environment?.forEach { env[$0.key] = $0.value }

        let executable = cli.executable.path
        let arguments = ClaudeCLI.arguments(options)
        let child: ChildProcess
        do {
            // Registered while `claude` is held, with exactly what it was started with (the
            // endpoint checks it again by `CLITrust.allows` when the relay connects).
            child = try ChildProcess.spawn(executable: executable, arguments: arguments, environment: env,
                                           directory: config.workingDirectory.path, trust: config.trust,
                                           responsibility: config.responsibility) { pid in
                config.tools.begin(MCPEndpoint.Turn(ticket: ticket, claudePID: pid, claudeArguments: [executable] + arguments,
                                                    trust: config.trust))
            }
        } catch is ChildProcess.NotTrusted {
            return .notTrusted(cli.executable.path)
        } catch {
            return .cliError((error as? ChildProcess.SpawnError)?.description ?? error.localizedDescription)
        }
        // Cancelled while starting: stop it now rather than let it run.
        let cancelledEarly = state.withLock { s -> Bool in
            run.child = child
            s.isolation = child.isolation
            return run.cancelled
        }
        if cancelledEarly { child.terminateGroup(signal: SIGKILL) }
        log.info("Head office run \(child.pid) started (\(String(describing: conversation), privacy: .public))")
        if child.isolation == .onItsOwn {
            log.info("claude \(child.pid) runs \(child.isolation.description, privacy: .public)")
        } else {
            log.notice("claude \(child.pid) runs \(child.isolation.description, privacy: .public)")
        }
        if !child.checkedUnrun {
            log.notice("claude \(child.pid) wasn't checked for having run anything before it was let go (this Mac can't tell, or it was already running)")
        }

        // stderr: drained on its own thread, last 32 KB kept for the error message.
        let stderrDone = DispatchSemaphore(value: 0)
        let stderrTail = OSAllocatedUnfairLock(initialState: Data())
        let errThread = Thread {
            var chunk = [UInt8](repeating: 0, count: 8 * 1024)
            while true {
                let n = chunk.withUnsafeMutableBytes { read(child.stderr, $0.baseAddress, $0.count) }
                if n < 0, errno == EINTR { continue }
                if n <= 0 { break }
                let piece = Data(chunk[0..<n])
                stderrTail.withLock { tail in
                    tail.append(piece)
                    if tail.count > 32 * 1024 { tail = Data(tail.suffix(32 * 1024)) }
                }
            }
            close(child.stderr)
            stderrDone.signal()
        }
        errThread.name = "head-office stderr"
        errThread.start()

        // stdin: the message, then closed so the CLI knows that's all. Its own thread, in case the
        // message is bigger than the pipe and the CLI is slow to read.
        let message = Data(text.utf8)
        Thread.detachNewThread { ChildProcess.writeAndClose(message, to: child.stdin) }

        // stdout: parsed as it arrives.
        var parser = ClaudeStreamParser()
        var failure: ChatFailure?
        func deliver(_ outputs: [ClaudeStreamParser.Output]) {
            for output in outputs {
                switch output {
                case .event(let event):
                    if case .started(let id) = event {
                        state.withLock { $0.conversationID = id }
                    }
                    run.continuation.yield(event)
                case .failure(let f):
                    failure = failure ?? f
                }
            }
            if parser.sawConversation { state.withLock { $0.resumable = true } }
        }
        let transcript = config.rawTranscript.flatMap { url -> FileHandle? in
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            let handle = try? FileHandle(forWritingTo: url)
            _ = try? handle?.seekToEnd()
            return handle
        }
        defer { try? transcript?.close() }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = buffer.withUnsafeMutableBytes { read(child.stdout, $0.baseAddress, $0.count) }
            if n < 0, errno == EINTR { continue }
            if n <= 0 { break }
            let data = Data(buffer[0..<n])
            transcript?.write(data)
            deliver(parser.consume(data))
        }
        deliver(parser.flush())
        close(child.stdout)
        // Nothing more is coming from `claude`, so it needs no more tools: the turn ends now, not
        // once it's been reaped (Foundation may have done that already, freeing its pid).
        config.tools.end(ticket)

        let status = child.wait()
        state.withLock { _ in run.exited = true }
        // Anything the CLI left behind in its group (it shouldn't) goes too.
        killpg(child.pid, SIGKILL)
        _ = stderrDone.wait(timeout: .now() + 2)
        let stderr = String(decoding: stderrTail.withLock { $0 }, as: UTF8.self)
        let cancelled = state.withLock { _ in run.cancelled }
        log.info("Head office run \(child.pid) exited \(status) cancelled=\(cancelled)")

        let outcome = parser.finish(exitStatus: status, stderr: stderr, cancelled: cancelled) ?? failure
        if outcome != nil, !cancelled, !stderr.isEmpty { log.error("claude stderr: \(stderr.suffix(2000), privacy: .private)") }
        return outcome
    }
}
