import Darwin
import Foundation
import os
import Testing
@testable import BinManCore

/// A whole head-office turn as the app runs one: `ClaudeSession` → the fake `claude` → the relay it
/// starts from the MCP config → the endpoint → the tools → the reply, back the same way.
///
/// Real here: the session, the fake `claude` as a real child process (held, registered, then let
/// go), the MCP config it reads, the relay as its own process (this test runner started again as
/// `RelayStandIn`, a direct child of the fake), the relay's checks (the user's own temporary folder,
/// and the kernel's audit token for the listener checked against our own code), the endpoint in
/// that temporary folder, and its peer check (`SystemPeerVerifier`: parent pid, our code, then
/// `CLITrust.allows` on the fake's own arguments). Injected: the session's trust is `.any` (the fake
/// isn't Anthropic's), the tools look at a pretend Mac, and the refusing variants use `Gate` or a
/// different version.
@Suite(.serialized, .enabled(if: runBySwiftTest)) struct HeadOfficeEndToEndTests {
    let dir: TempDir
    let script: URL
    let mac: FakeMac
    let events = Events()
    static let marker = "e2e-marker.txt"

    static let requests = [
        MCPEndpointTests.initialize,
        #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}"#,
        #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_folder","arguments":{"path":"~"}}}"#,
        MCPEndpointTests.ping,
    ]

    init() throws {
        dir = try TempDir()
        script = try FakeClaude.install(in: dir)
        mac = try FakeMac()
        try mac.file(Self.marker)
        try Data(Self.requests.map { $0 + "\n" }.joined().utf8).write(to: dir.path("requests"))
    }

    /// The app's endpoint, as `HeadOfficeTransport` makes it, but answering from the pretend Mac.
    func endpoint(verifier: any PeerVerifier = SystemPeerVerifier(), version: String = AppVersion.current) -> Watched {
        let events = self.events
        let tools = mac.tools()
        return Watched(HeadOfficeEndpoint {
            try MCPEndpoint(server: MCPServer(tools: tools, version: version), version: version, verifier: verifier,
                            report: { events.add($0) })
        })
    }

    func session(_ tools: Watched, responsibility: Responsibility = .live) throws -> ClaudeSession {
        var config = ClaudeSession.Configuration(
            systemPrompt: "test", relayCommand: try Self.relayWrapper(in: dir).path, tools: tools,
            workingDirectory: dir.path("work"), cli: ClaudeCLI(executable: script),
            environment: ["FAKE_DIR": dir.url.path, "FAKE_MODE": "relay", "FAKE_REQUESTS": dir.path("requests").path])
        config.trust = .any
        config.responsibility = responsibility
        return ClaudeSession(configuration: config)
    }

    func collect(_ stream: AsyncThrowingStream<ChatEvent, Error>) async -> Error? {
        do {
            for try await _ in stream {}
            return nil
        } catch {
            return error
        }
    }

    func replies() throws -> [JSONValue] {
        guard dir.exists("replies") else { return [] }
        return try String(contentsOf: dir.path("replies"), encoding: .utf8).split(separator: "\n").map { try JSONValue.parse(String($0)) }
    }

    func file(_ name: String) -> String {
        ((try? String(contentsOf: dir.path(name), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// With `claude` started on its own where this macOS can (the relay it starts is still its
    /// direct child, and the endpoint's checks still pass), and the old way.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func aTurnsToolCallsGoThroughTheRelayToTheApp(onItsOwn: Bool) async throws {
        let tools = endpoint()
        defer { tools.inner.stop() }
        let responsibility: Responsibility = onItsOwn ? .live : .unavailable
        let session = try session(tools, responsibility: responsibility)
        let failure = await collect(session.send("What's in my home folder?"))
        #expect(failure == nil)
        #expect(session.isolation == HeadOfficeIsolation.expected(responsibility))
        // The replies below came through an endpoint that checked the relay's parent was this
        // turn's (fake) claude, by the kernel's word: being on its own doesn't change parentage.

        let replies = try replies()
        #expect(replies.count == Self.requests.count, "relay said: \(file("relay-stderr").suffix(2000)) events: \(events.all)")
        #expect(replies.first?["result"]?["serverInfo"]?["name"] == "binman")
        #expect(replies.dropFirst().first?["result"]?["tools"]?.array?.count == MCPTools.definitions.count)
        let listing = replies.dropFirst(2).first?["result"]?["content"]?[0]?["text"]?.string ?? ""
        #expect(listing.contains(Self.marker), "\(listing.prefix(500))")
        #expect(replies.last?["id"] == "p")
        // The relay ended by itself once claude closed its side, and was happy.
        #expect(file("relay-status") == "0", "\(file("relay-stderr").suffix(2000))")
        // One connection, ended once: by the relay closing (claude closed its side, so the relay
        // went), or, if the session ended the turn before the endpoint's thread noticed that, by
        // the turn ending. Which comes first is down to timing; either way the turn is over.
        #expect(waitUntil(5) { !events.all.isEmpty })
        #expect(events.all == [.finished(.inputClosed)] || events.all == [.cancelled], "\(events.all)")

        // The turn was registered once and is over; its ticket gets nothing now.
        let begun = try #require(tools.begun.first)
        #expect(tools.begun.count == 1)
        #expect(tools.ended == [begun])
        #expect(tools.live.isEmpty)
        let late = try Client(try tools.prepare())
        late.hello(begun, version: AppVersion.current)
        late.send(MCPEndpointTests.ping)
        #expect(late.closedWithoutReply())
        #expect(events.wait(for: .refused(.noLiveTurn)), "\(events.all)")
    }

    @Test(.timeLimit(.minutes(1))) func aRelayTheEndpointWontHaveGetsNothing() async throws {
        let tools = endpoint(verifier: Gate(.wrongParent))
        defer { tools.inner.stop() }
        let failure = await collect(try session(tools).send("What's in my home folder?"))
        #expect(failure == nil)   // the fake claude carries on without its tools, as the real one would
        #expect(try replies().isEmpty)
        #expect(events.wait(for: .refused(.peer(.wrongParent))), "\(events.all)")
        // It connected and was turned away: either before its hello went (69, it says it didn't
        // start) or just after (0, as when the app closes its side). Which is down to timing.
        #expect(["0", "69"].contains(file("relay-status")), "\(file("relay-stderr").suffix(2000))")
        #expect(tools.live.isEmpty && tools.begun.count == 1 && tools.ended.count == 1)
    }

    @Test(.timeLimit(.minutes(1))) func aRelayFromAnotherBuildGetsNothing() async throws {
        let tools = endpoint(version: "0.0.1 (another build)")
        defer { tools.inner.stop() }
        let failure = await collect(try session(tools).send("What's in my home folder?"))
        #expect(failure == nil)
        #expect(try replies().isEmpty)
        #expect(events.wait(for: .refused(.versionMismatch)), "\(events.all)")
        #expect(tools.live.isEmpty && tools.ended.count == 1)
    }

    /// The program the MCP config names: a script that starts this test runner again as the relay,
    /// with this process's environment (`/bin/sh` drops the `DYLD_` variables the runner needs, and
    /// a sanitizer's runtime has to be inserted again).
    static func relayWrapper(in dir: TempDir) throws -> URL {
        let (executable, arguments, environment) = try RelayStandIn.command()
        func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
        var lines = ["#!/bin/sh"]
        for (name, value) in environment.sorted(by: { $0.key < $1.key })
        where name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil {
            lines.append("export \(name)=\(quoted(value))")
        }
        let given = RelayStandIn.variables.enumerated().map { "\($0.element)=\"$\($0.offset + 1)\"" }
        lines.append("export " + given.joined(separator: " "))
        lines.append("exec " + ([executable] + arguments).map(quoted).joined(separator: " "))
        let url = dir.path("BinMan")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        chmod(url.path, 0o700)
        return url
    }
}

/// The app's endpoint, with every turn it's given noted on the way through.
final class Watched: TurnEndpoint {
    let inner: HeadOfficeEndpoint
    private let state = OSAllocatedUnfairLock(initialState: (begun: [TurnTicket](), ended: [TurnTicket](), live: Set<TurnTicket>()))

    init(_ inner: HeadOfficeEndpoint) { self.inner = inner }

    var begun: [TurnTicket] { state.withLock { $0.begun } }
    var ended: [TurnTicket] { state.withLock { $0.ended } }
    var live: Set<TurnTicket> { state.withLock { $0.live } }

    func prepare() throws -> String { try inner.prepare() }

    func begin(_ turn: MCPEndpoint.Turn) {
        state.withLock { s in
            s.begun.append(turn.ticket)
            s.live.insert(turn.ticket)
        }
        inner.begin(turn)
    }

    /// Noted once per ticket, however many times it's ended.
    func end(_ ticket: TurnTicket) {
        inner.end(ticket)
        state.withLock { s in
            if !s.ended.contains(ticket) { s.ended.append(ticket) }
            s.live.remove(ticket)
        }
    }
}

/// A development copy started with `--data-dir` and `--home`: its endpoint (the real one the app
/// makes, `HeadOfficeEndpoint.live`) answers from the stand-in home, not the real one. Isolation is
/// once per process, so this runs again in a fresh copy of the test runner, as `HomeProbe` does.
@Suite struct IsolatedEndpointTests {
    static let homeVariable = "BINMAN_TEST_ISOLATED_HOME"
    static let dataVariable = "BINMAN_TEST_ISOLATED_DATA"
    static let ran = "binman-isolated-endpoint-ran"
    static let marker = "isolated-marker.txt"

    @Test(.enabled(if: runBySwiftTest)) func anIsolatedCopysEndpointAnswersFromItsOwnFolders() throws {
        let environment = ProcessInfo.processInfo.environment
        if let home = environment[Self.homeVariable], let data = environment[Self.dataVariable] {
            return try Self.check(home: home, data: data)
        }
        let dir = try TempDir()
        try dir.dir("data")
        try dir.file("home/" + Self.marker)
        let run = try HomeProbe.rerun(test: "anIsolatedCopysEndpointAnswersFromItsOwnFolders", environment: [
            Self.homeVariable: dir.path("home").path, Self.dataVariable: dir.path("data").path,
        ])
        #expect(run.status == 0, "\(run.output)")
        #expect(run.output.contains(Self.ran), "\(run.output)")
    }

    /// In the fresh process.
    static func check(home: String, data: String) throws {
        AppPaths.isolate(AppPaths.Isolation(dataDirectory: URL(fileURLWithPath: data, isDirectory: true),
                                            home: URL(fileURLWithPath: home, isDirectory: true)))
        #expect(AppPaths.home.path == home)
        #expect(SupportFiles.defaultDirectory.path == data)

        let endpoint = HeadOfficeEndpoint.live(verifier: Trusting())
        defer { endpoint.stop() }
        let socketPath = try endpoint.prepare()
        let ticket = TurnTicket()
        endpoint.begin(MCPEndpoint.Turn(ticket: ticket, claudePID: getppid(), claudeArguments: ["claude"], trust: .any))
        let client = try Client(socketPath)
        client.hello(ticket, version: AppVersion.current)
        client.send(MCPEndpointTests.initialize)
        #expect(client.receive()?["result"]?["serverInfo"]?["name"] == "binman")
        client.send(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_folder","arguments":{"path":"~"}}}"#)
        let listing = client.receive()?["result"]?["content"]?[0]?["text"]?.string ?? ""
        #expect(listing.contains(marker), "\(listing.prefix(500))")
        print(ran)
    }
}

/// The tidy-up at launch of endpoint folders that copies which have since ended left behind. Only
/// ever in a test folder of its own.
@Suite struct LeftoverSweepTests {
    let parent: ShortTempDir
    let elsewhere: ShortTempDir
    /// Pids the tests say are running; nothing else is.
    static let running: Set<pid_t> = [4001]

    init() throws {
        parent = try ShortTempDir()
        elsewhere = try ShortTempDir()
    }

    func sweep() -> [String] {
        MCPEndpoint.sweepLeftovers(in: parent.path, isRunning: { Self.running.contains($0) })
    }

    /// A folder as a crashed copy leaves it: private, holding a socket nobody listens on.
    @discardableResult
    func leftover(_ name: String, in folder: String? = nil, mode: mode_t = 0o700) throws -> String {
        let socket = try ListeningSocket(in: folder ?? parent.path, name: name, mode: mode)
        socket.stopListening()
        return socket.folder
    }

    func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    @Test func aDeadCopysFolderGoesAndNothingElseDoes() throws {
        let dead = "BinMan-4002-aB3dE6gH"
        let deadFolder = try leftover(dead)
        // Still running, by its pid.
        let live = try leftover("BinMan-4001-aaaaaaaa")
        // This very process.
        let mine = try leftover("BinMan-\(getpid())-aaaaaaaa")
        // Its pid's gone (reused, say), but something is listening there.
        let listening = try ListeningSocket(in: parent.path, name: "BinMan-4003-aaaaaaaa")
        // Something else in it besides the socket.
        let extra = try leftover("BinMan-4004-aaaaaaaa")
        #expect(FileManager.default.createFile(atPath: extra + "/note", contents: Data("x".utf8)))
        // Not private.
        let open = try leftover("BinMan-4005-aaaaaaaa", mode: 0o755)
        // Nothing in it at all.
        let empty = parent.path + "/BinMan-4006-aaaaaaaa"
        #expect(mkdir(empty, 0o700) == 0)
        // Names that aren't quite ours.
        let names = ["BinMan-4007-aaaaaaa", "BinMan-4007-aaaaaaaaa", "BinMan-x4007-aaaaaaaa", "BinMan--aaaaaaaa",
                     "binman-4007-aaaaaaaa", "BinMan-4007-aaaa.aaa", "bmt-4007-aaaaaaaa"]
        let lookalikes = try names.map { try leftover($0) }

        #expect(sweep() == [dead])
        #expect(!exists(deadFolder))
        for kept in [live, mine, listening.folder, extra, open, empty] + lookalikes {
            #expect(exists(kept), "\(kept)")
        }
        #expect(exists(extra + "/s") && exists(extra + "/note"))
        // A second sweep finds nothing more.
        #expect(sweep().isEmpty)
    }

    @Test func linksAreNeverFollowed() throws {
        // A link with our name, to a dead copy's folder somewhere else.
        let target = try leftover("BinMan-4010-aaaaaaaa", in: elsewhere.path)
        let link = parent.path + "/BinMan-4011-aaaaaaaa"
        #expect(symlink(target, link) == 0)
        // `s` a link to a dead socket.
        let linkedSocket = parent.path + "/BinMan-4012-aaaaaaaa"
        #expect(mkdir(linkedSocket, 0o700) == 0)
        #expect(symlink(target + "/s", linkedSocket + "/s") == 0)
        // `s` a plain file.
        let plain = parent.path + "/BinMan-4013-aaaaaaaa"
        #expect(mkdir(plain, 0o700) == 0)
        #expect(FileManager.default.createFile(atPath: plain + "/s", contents: Data("x".utf8)))

        #expect(sweep().isEmpty)
        for kept in [link, linkedSocket, linkedSocket + "/s", plain + "/s", target, target + "/s"] {
            #expect(exists(kept), "\(kept)")
        }
        var info = stat()
        #expect(lstat(link, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK)
    }

    @Test func aRealEndpointIsLeftAloneAndItsFolderGoesWhenItStops() throws {
        let mac = try FakeMac()
        let endpoint = try MCPEndpoint(server: MCPServer(tools: mac.tools()), version: "1", verifier: Trusting(), parent: parent.path)
        // Named for this process, so it stays even if this process were said to be gone.
        #expect(MCPEndpoint.sweepLeftovers(in: parent.path, isRunning: { _ in false }).isEmpty)
        #expect(exists(endpoint.socketPath))
        endpoint.stop()
        #expect(!exists(endpoint.directory))
    }
}
