import Darwin
import Foundation
import os
import Testing
@testable import BinManCore

/// The app's own MCP endpoint, over real Unix sockets in a throwaway folder. Who may connect is
/// decided by an injected verifier everywhere but the last few tests, which use the real one with
/// this test process as the peer.
@Suite struct MCPEndpointTests {
    let mac: FakeMac
    let server: MCPServer
    let folder: ShortTempDir
    let events = Events()

    init() throws {
        mac = try FakeMac()
        server = MCPServer(tools: mac.tools(), version: "9.9.9")
        folder = try ShortTempDir()
    }

    func endpoint(verifier: any PeerVerifier = Trusting(), limits: MCPEndpoint.Limits = .init()) throws -> MCPEndpoint {
        let events = self.events
        return try MCPEndpoint(server: server, version: "9.9.9", verifier: verifier, limits: limits,
                               parent: folder.path, report: { events.add($0) })
    }

    func turn(claudePID: pid_t = 4242, arguments: [String] = ["/usr/local/bin/claude", "-p"], trust: CLITrust = .any) -> MCPEndpoint.Turn {
        MCPEndpoint.Turn(ticket: TurnTicket(), claudePID: claudePID, claudeArguments: arguments, trust: trust)
    }

    /// A turn whose `claude` started at `started` (for the verifier's made-up facts).
    func turn(claudePID: pid_t, started: ProcessStart?, arguments: [String] = ["/usr/local/bin/claude", "-p"],
              trust: CLITrust = .any) -> MCPEndpoint.Turn {
        MCPEndpoint.Turn(ticket: TurnTicket(), claudePID: claudePID, claudeArguments: arguments, trust: trust, claudeStarted: started)
    }

    static let claudeStart = ProcessStart(seconds: 1_800_000_000, microseconds: 123_456)

    static let initialize = #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#
    static let ping = #"{"jsonrpc":"2.0","id":"p","method":"ping"}"#

    // MARK: The conversation

    @Test func aTurnIsAnsweredExactlyAsTheStdioServerAnswersIt() throws {
        try mac.file("Downloads/thing.zip", bytes: 8192)
        let requests = [
            // What Claude Code sends first, before initialize; not in the protocol.
            #"{"jsonrpc":"2.0","id":"server-discover-probe-1","method":"server/discover","params":{}}"#,
            Self.initialize,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_folder","arguments":{"path":"~/Downloads"}}}"#,
            Self.ping,
        ]
        let expected = try stdioReplies(requests)
        #expect(expected.count == 5)

        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        requests.forEach(client.send)
        let replies = (0..<expected.count).compactMap { _ in client.receive() }
        #expect(replies == expected)
        #expect(replies[0]["error"]?["code"] == -32601)
        #expect(replies[2]["result"]?["tools"]?.array?.count == MCPTools.definitions.count)
        let listing = try JSONValue.parse(try #require(replies[3]["result"]?["content"]?[0]?["text"]?.string))
        #expect(listing["items"]?[0]?["name"] == "thing.zip")

        client.shut()
        #expect(events.wait(for: .finished(.inputClosed)), "\(events.all)")
        #expect(events.all == [.finished(.inputClosed)])
    }

    @Test func serverDiscoverBeforeInitializeDoesNotUpsetTheSession() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(#"{"jsonrpc":"2.0","id":"server-discover-probe-1","method":"server/discover","params":{}}"#)
        let discover = try #require(client.receive())
        #expect(discover["id"] == "server-discover-probe-1")
        #expect(discover["error"]?["code"] == -32601)
        client.send(Self.initialize)
        #expect(client.receive()?["result"]?["serverInfo"]?["name"] == "binman")
    }

    // MARK: Who gets a hearing

    @Test func noLiveTurnMeansNoReply() throws {
        let endpoint = try endpoint()
        let client = try Client(endpoint.socketPath)
        client.hello(TurnTicket())
        client.send(Self.ping)
        #expect(client.closedWithoutReply())
        #expect(events.all == [.refused(.noLiveTurn)])

        // Nor once the turn is over.
        let turn = turn()
        endpoint.begin(turn)
        endpoint.end(turn.ticket)
        let late = try Client(endpoint.socketPath)
        late.hello(turn.ticket)
        #expect(late.closedWithoutReply())
        #expect(events.all.last == .refused(.noLiveTurn))
    }

    @Test func aWrongTicketIsClosedAndSpendsTheTurn() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(TurnTicket())
        client.send(Self.ping)
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .refused(.wrongTicket)), "\(events.all)")

        // The turn had its one connection.
        let again = try Client(endpoint.socketPath)
        again.hello(turn.ticket)
        #expect(again.closedWithoutReply())
        #expect(events.all == [.refused(.wrongTicket), .refused(.turnTaken)])
    }

    @Test func aTicketWorksOnce() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let first = try Client(endpoint.socketPath)
        first.hello(turn.ticket)
        first.send(Self.ping)
        #expect(first.receive()?["id"] == "p")
        first.shut()
        #expect(events.wait(for: .finished(.inputClosed)), "\(events.all)")

        let second = try Client(endpoint.socketPath)
        second.hello(turn.ticket)
        second.send(Self.ping)
        #expect(second.closedWithoutReply())
        #expect(events.all == [.finished(.inputClosed), .refused(.turnTaken)])
    }

    @Test func aSecondConnectionInOneTurnIsRefusedAndTheFirstCarriesOn() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let first = try Client(endpoint.socketPath)
        first.hello(turn.ticket)
        first.send(Self.ping)
        #expect(first.receive()?["id"] == "p")

        let second = try Client(endpoint.socketPath)
        second.hello(turn.ticket)
        second.send(Self.ping)
        #expect(second.closedWithoutReply())
        #expect(events.all == [.refused(.turnTaken)])

        first.send(Self.ping)
        #expect(first.receive()?["id"] == "p")
    }

    @Test func aDifferentVersionIsClosed() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.send(data: RelayHello(ticket: turn.ticket, version: "0.0.1").line())
        client.send(Self.ping)
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .refused(.versionMismatch)), "\(events.all)")
    }

    @Test func somethingThatIsntAHelloIsClosed() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.send(Self.initialize)
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .refused(.badHello)), "\(events.all)")
    }

    @Test(arguments: [PeerRefusal.notOurCode, .wrongParent, .claudeGone, .claudeNotTrusted, .unknownPeer])
    func theVerifiersRefusalsCloseTheConnection(_ refusal: PeerRefusal) throws {
        // The real verifier's decisions, with the system's answers made up.
        let claude: pid_t = 4242
        let facts = SystemPeerVerifier.Facts(
            token: { _ in refusal == .unknownPeer ? nil : Self.token(pid: 777) },
            parent: { _ in refusal == .wrongParent ? 1 : claude },
            // The pid now names a process that started later: the turn's claude was reaped and
            // its pid given to something else.
            started: { _ in refusal == .claudeGone ? ProcessStart(seconds: Self.claudeStart.seconds + 5, microseconds: 0) : Self.claudeStart },
            isOurCode: { _ in refusal != .notOurCode },
            claudeTrusted: { _, _, _ in refusal != .claudeNotTrusted })
        let endpoint = try endpoint(verifier: SystemPeerVerifier(facts: facts))
        let turn = turn(claudePID: claude, started: Self.claudeStart)
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(Self.ping)
        #expect(client.closedWithoutReply())
        #expect(events.all == [.refused(.peer(refusal))])
    }

    @Test func theRealDecisionLetsInOnlyWhatPassesEveryCheck() {
        let claude: pid_t = 4242
        let turn = turn(claudePID: claude, started: Self.claudeStart, arguments: ["/c", "-p"], trust: .anthropic)
        let asked = Asked()
        let facts = SystemPeerVerifier.Facts(
            token: { _ in Self.token(pid: 777) },
            parent: { pid in asked.note("parent \(pid)"); return claude },
            started: { pid in asked.note("started \(pid)"); return Self.claudeStart },
            isOurCode: { token in asked.note("code \(PeerToken.pid(token))"); return true },
            claudeTrusted: { pid, arguments, trust in
                asked.note("claude \(pid) \(arguments) \(trust)"); return true })
        #expect(SystemPeerVerifier(facts: facts).verify(socket: -1, turn: turn) == nil)
        // The parent by pid first, then that the pid is still the turn's claude (after, so a match
        // means it was when the parent was read), then the code by token (which fails if that pid
        // has since been reused).
        #expect(asked.all == ["parent 777", "started 4242", "code 777", "claude 4242 [\"/c\", \"-p\"] anthropic"])

        // A turn whose claude's start couldn't be read lets nothing in.
        let unknown = self.turn(claudePID: claude, started: nil, arguments: ["/c", "-p"], trust: .anthropic)
        #expect(SystemPeerVerifier(facts: facts).verify(socket: -1, turn: unknown) == .claudeGone)
    }

    @Test func aTurnKnowsWhenItsClaudeStarted() throws {
        // Read when the turn is made (the session makes it while claude is held).
        let mine = turn(claudePID: getpid())
        let started = try #require(mine.claudeStarted)
        #expect(started == ProcessStart.of(getpid()))
        #expect(ProcessStart.of(getppid()) != nil && ProcessStart.of(getppid()) != started)
        // No such process: nothing to compare with, so nothing gets in.
        #expect(turn(claudePID: 99_999_999).claudeStarted == nil)
    }

    @Test func aReapedClaudesPidGetsNothing() throws {
        // A real child of this process, reaped as Foundation's Process reaps claude, whose pid is
        // then compared with what the turn recorded: whatever has that pid now (nothing, or a
        // process that started later) isn't it.
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        let pid = child.processIdentifier
        let turn = turn(claudePID: pid)
        #expect(turn.claudeStarted != nil)
        #expect(ProcessStart.of(pid) == turn.claudeStarted)
        child.terminate()
        child.waitUntilExit()
        #expect(ProcessStart.of(pid) != turn.claudeStarted)
        // The verifier, told the relay's parent is that pid (as a relay orphaned at that moment
        // would have read it) and that its code is ours, still refuses.
        let facts = SystemPeerVerifier.Facts(token: { _ in Self.token(pid: 777) }, parent: { _ in pid },
                                             started: { ProcessStart.of($0) }, isOurCode: { _ in true },
                                             claudeTrusted: { _, _, _ in true })
        #expect(SystemPeerVerifier(facts: facts).verify(socket: -1, turn: turn) == .claudeGone)
    }

    @Test func anImpostorTurnedAwayDoesNotSpendTheTurn() throws {
        let gate = Gate(.wrongParent)
        let endpoint = try endpoint(verifier: gate)
        let turn = turn()
        endpoint.begin(turn)
        let impostor = try Client(endpoint.socketPath)
        impostor.hello(turn.ticket)
        #expect(impostor.closedWithoutReply())

        gate.set(nil)
        let relay = try Client(endpoint.socketPath)
        relay.hello(turn.ticket)
        relay.send(Self.ping)
        #expect(relay.receive()?["id"] == "p")
        #expect(events.all == [.refused(.peer(.wrongParent))])
    }

    // MARK: Limits

    @Test func anOverLongLineEndsTheConnection() throws {
        let endpoint = try endpoint(limits: .init(maxLineBytes: 200))
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        // The ping before it in the same write is still answered; nothing of the long line is.
        client.send(Self.ping + "\n" + #"{"jsonrpc":"2.0","id":9,"method":"ping","params":{"pad":""# + String(repeating: "x", count: 300) + #""}}"#)
        #expect(client.receive()?["id"] == "p")
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .finished(.lineTooLong)), "\(events.all)")
    }

    @Test func aLongLineWithNoNewlineYetIsStoppedWithoutWaitingForTheRest() throws {
        let endpoint = try endpoint(limits: .init(maxLineBytes: 200))
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(data: Data(String(repeating: "x", count: 1000).utf8))
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .finished(.lineTooLong)), "\(events.all)")
    }

    @Test func toolCallsOverTheCapGetAnErrorAndTheRestCarriesOn() throws {
        try mac.dir("Downloads")
        let endpoint = try endpoint(limits: .init(maxCalls: 2))
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        for id in 1...3 {
            client.send(#"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"measure","arguments":{"path":"~/Downloads"}}}"#)
        }
        let replies = (1...3).compactMap { _ in client.receive() }
        #expect(replies.map { $0["id"] } == [1, 2, 3])
        #expect(replies[0]["result"]?["isError"] == false)
        #expect(replies[1]["result"]?["isError"] == false)
        #expect(replies[2]["result"] == nil)
        #expect(replies[2]["error"]?["code"] == -32000)
        #expect(replies[2]["error"]?["message"]?.string?.contains("Tell the user") == true)
        client.send(Self.ping)
        #expect(client.receive()?["id"] == "p")
        #expect(events.all.isEmpty)
    }

    @Test func runningOutOfBytesAnswersWithAnErrorThenCloses() throws {
        let endpoint = try endpoint(limits: .init(maxBytes: 3000))
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(Self.initialize)
        #expect(client.receive()?["result"] != nil)
        // The tool list is several kilobytes: over the allowance.
        client.send(#"{"jsonrpc":"2.0","id":"list","method":"tools/list"}"#)
        let reply = try #require(client.receive())
        #expect(reply["id"] == "list")
        #expect(reply["error"]?["code"] == -32000)
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .finished(.byteLimit)), "\(events.all)")
    }

    @Test func aQuietConnectionTimesOut() throws {
        // The endpoint is held at the door until the hello and the ping are both in its socket, so
        // however slowly this test is scheduled, the only wait of 0.2 s is the one after the reply.
        let door = Latch()
        let endpoint = try endpoint(verifier: door, limits: .init(idleTimeout: 0.2))
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(Self.ping)
        #expect(door.waitUntilKnocked())
        door.open()
        #expect(client.receive()?["id"] == "p")
        let started = Date()
        // It closes by itself, well before the client's own 30 s would have given up.
        #expect(client.closedWithoutReply())
        #expect(Date().timeIntervalSince(started) < 20)
        #expect(events.wait(for: .finished(.idle)), "\(events.all)")
    }

    @Test func noHelloInTimeIsClosed() throws {
        let endpoint = try endpoint(limits: .init(idleTimeout: 0.2))
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .refused(.badHello)), "\(events.all)")
    }

    // MARK: Connections that can't be used

    @Test func aConnectionWhoseOtherEndHasAlreadyGoneIsNotUsed() throws {
        // The first connection holds the door (its check waits); meanwhile a second connects and
        // closes. By the time it's accepted its other end has gone, its options can't be set (so
        // it could raise SIGPIPE), and it's refused as unusable, not served or even checked.
        let door = Latch()
        let endpoint = try endpoint(verifier: door)
        let turn = turn()
        endpoint.begin(turn)
        let first = try Client(endpoint.socketPath)
        #expect(door.waitUntilKnocked())
        let gone = try #require(try? HeadOfficeSocket.connect(endpoint.socketPath).get())
        close(gone)
        door.open()
        #expect(events.wait(for: .refused(.unusable)), "\(events.all)")
        #expect(door.knocks == 1)
        // The first carries on.
        first.hello(turn.ticket)
        first.send(Self.ping)
        #expect(first.receive()?["id"] == "p")
    }

    @Test func socketsAcceptedFromTheListenerCantRaiseSIGPIPE() throws {
        // What the endpoint relies on, from the kernel: an accepted socket has the listener's
        // SO_NOSIGPIPE from the start, and the option can't be set once the other end has closed.
        let place = try ShortTempDir()
        let path = place.path + "/s"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(listener) }
        var one: Int32 = 1
        #expect(setsockopt(listener, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0)
        var address = try #require(HeadOfficeSocket.address(path))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        #expect(bound == 0 && listen(listener, 4) == 0)
        let client = try #require(try? HeadOfficeSocket.connect(path).get())
        let accepted = accept(listener, nil, nil)
        #expect(accepted >= 0)
        var value: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        #expect(getsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &value, &size) == 0 && value != 0)
        close(client)
        // Now its other end has gone: setting an option fails.
        #expect(waitUntil(5) { setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) != 0 })
        // And writing to it is an error, not a signal.
        var byte: UInt8 = 0
        #expect(write(accepted, &byte, 1) < 0)
        close(accepted)
    }

    // MARK: Nesting

    @Test func deeplyNestedJSONIsRefusedWithoutCrashing() {
        // On a thread with the default 512 KiB stack, as the endpoint's and the session's threads
        // were: a few hundred levels used to end the process.
        func nested(_ depth: Int, object: Bool) -> Data {
            object ? Data((String(repeating: #"{"a":"#, count: depth) + "1" + String(repeating: "}", count: depth)).utf8)
                   : Data((String(repeating: "[", count: depth) + String(repeating: "]", count: depth)).utf8)
        }
        let results = OSAllocatedUnfairLock(initialState: [String]())
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            for object in [false, true] {
                for depth in [1, JSONValue.maxDepth - 1, JSONValue.maxDepth, JSONValue.maxDepth + 1, 300, 100_000] {
                    let outcome: String
                    do {
                        _ = try JSONValue.parse(nested(depth, object: object))
                        outcome = "parsed"
                    } catch is JSONValue.TooDeep {
                        outcome = "too deep"
                    } catch {
                        outcome = "error"
                    }
                    results.withLock { $0.append("\(object ? "object" : "array") \(depth) \(outcome)") }
                }
            }
            // Brackets in strings don't count, escaped quotes included.
            let quoted = #"{"a":"\"[[[[[[[[[[\\"# + String(repeating: "[", count: 500) + #"","b":[1]}"#
            results.withLock { $0.append("in a string: \((try? JSONValue.parse(quoted))?["b"]?[0] == 1)") }
            done.signal()
        }
        thread.start()
        #expect(done.wait(timeout: .now() + 60) == .success)
        let limit = JSONValue.maxDepth
        var expected: [String] = []
        for kind in ["array", "object"] {
            expected += ["\(kind) 1 parsed", "\(kind) \(limit - 1) parsed", "\(kind) \(limit) parsed",
                         "\(kind) \(limit + 1) too deep", "\(kind) 300 too deep", "\(kind) 100000 too deep"]
        }
        expected.append("in a string: true")
        #expect(results.withLock { $0 } == expected)
    }

    @Test func aDeeplyNestedRequestGetsAParseErrorAndTheTurnCarriesOn() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        let deep = String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)
        client.send(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"measure","arguments":{"q":"# + deep + "}}}")
        let reply = try #require(client.receive())
        #expect(reply["error"]?["code"] == -32700)
        client.send(Self.ping)
        #expect(client.receive()?["id"] == "p")
    }

    @Test func claudesStreamWithDeepNestingDoesntCrashTheSession() {
        // The session parses claude's output on a thread of its own; a tool's input is whatever the
        // model wrote, so it can be nested as deeply as anything.
        let done = DispatchSemaphore(value: 0)
        let count = OSAllocatedUnfairLock(initialState: -1)
        let thread = Thread {
            var parser = ClaudeStreamParser()
            let deep = String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)
            let line = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t","name":"x","input":{"q":"# + deep + "}}]}}\n"
            let outputs = parser.consume(Data(line.utf8)) + parser.consume(Data(#"{"type":"system","subtype":"init","session_id":"s"}"#.utf8 + [0x0A]))
            count.withLock { $0 = outputs.count }
            done.signal()
        }
        thread.start()
        #expect(done.wait(timeout: .now() + 60) == .success)
        // The deep line is skipped; the next one still comes through.
        #expect(count.withLock { $0 } >= 1)
    }

    // MARK: Ending

    @Test func endingTheTurnClosesItsConnection() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(Self.initialize)
        #expect(client.receive()?["id"] == 0)
        endpoint.end(turn.ticket)
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .cancelled), "\(events.all)")
    }

    @Test func theNextTurnEndsTheLastOne() throws {
        let endpoint = try endpoint()
        let first = turn()
        endpoint.begin(first)
        let client = try Client(endpoint.socketPath)
        client.hello(first.ticket)
        client.send(Self.ping)
        #expect(client.receive()?["id"] == "p")
        let second = turn()
        endpoint.begin(second)
        #expect(client.closedWithoutReply())
        #expect(events.wait(for: .cancelled), "\(events.all)")

        let next = try Client(endpoint.socketPath)
        next.hello(second.ticket)
        next.send(Self.ping)
        #expect(next.receive()?["id"] == "p")
    }

    @Test func endingSomeOtherTicketChangesNothing() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        endpoint.end(TurnTicket())
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(Self.ping)
        #expect(client.receive()?["id"] == "p")
    }

    @Test func stoppingRemovesTheSocketAndItsFolderAndClosesTheConnection() throws {
        let endpoint = try endpoint()
        let turn = turn()
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(Self.ping)
        #expect(client.receive()?["id"] == "p")

        #expect(FileManager.default.fileExists(atPath: endpoint.socketPath))
        endpoint.stop()
        #expect(client.closedWithoutReply())
        #expect(!FileManager.default.fileExists(atPath: endpoint.socketPath))
        #expect(!FileManager.default.fileExists(atPath: endpoint.directory))
        #expect(events.wait(for: .cancelled), "\(events.all)")
        #expect(throws: (any Error).self) { try Client(endpoint.socketPath) }
        endpoint.stop()   // twice is fine
        endpoint.begin(self.turn())   // and a turn after it goes nowhere
    }

    @Test func theFolderIsPrivateAndTheSocketIsInIt() throws {
        let endpoint = try endpoint()
        var info = stat()
        #expect(lstat(endpoint.directory, &info) == 0)
        #expect(info.st_mode & S_IFMT == S_IFDIR)
        #expect(info.st_mode & 0o777 == 0o700)
        #expect(info.st_uid == getuid())
        #expect(lstat(endpoint.socketPath, &info) == 0)
        #expect(info.st_mode & S_IFMT == S_IFSOCK)
        #expect((endpoint.socketPath as NSString).deletingLastPathComponent == endpoint.directory)
        #expect(endpoint.directory.hasPrefix(folder.path + "/BinMan-"))
    }

    @Test func aFolderSwappedForALinkBeforeStoppingLeavesWhereItLeadsAlone() throws {
        let endpoint = try endpoint()
        // Somewhere else, with a file called `s` in it.
        let victim = folder.path + "/victim"
        #expect(mkdir(victim, 0o755) == 0)
        #expect(FileManager.default.createFile(atPath: victim + "/s", contents: Data("keep me".utf8)))
        // The endpoint's folder moved away and a link to that put in its place.
        let moved = endpoint.directory + "-moved"
        #expect(rename(endpoint.directory, moved) == 0)
        #expect(symlink(victim, endpoint.directory) == 0)

        endpoint.stop()
        // Nothing through the link was touched.
        #expect(FileManager.default.contents(atPath: victim + "/s") == Data("keep me".utf8))
        var info = stat()
        #expect(lstat(victim, &info) == 0 && info.st_mode & 0o777 == 0o755)
        #expect(lstat(endpoint.directory, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK)
        // Its own socket went, from the folder it made, wherever that is now.
        #expect(lstat(moved + "/s", &info) != 0)
        #expect(lstat(moved, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR)
    }

    @Test func aFolderSwappedForALinkWhileBeingSetUpIsRefusedAndWhereItLeadsIsLeftAlone() throws {
        let victim = folder.path + "/victim"
        #expect(mkdir(victim, 0o755) == 0)
        let moved = OSAllocatedUnfairLock<String?>(initialState: nil)
        #expect(throws: MCPEndpoint.SetupError.self) {
            try MCPEndpoint(server: server, version: "9.9.9", verifier: Trusting(), limits: .init(), parent: folder.path,
                            report: { _ in }, onceFolderIsMade: { made in
                                #expect(rename(made, made + "-moved") == 0)
                                #expect(symlink(victim, made) == 0)
                                moved.withLock { $0 = made + "-moved" }
                            })
        }
        // Its mode wasn't changed through the link, and no socket was made in it.
        var info = stat()
        #expect(lstat(victim, &info) == 0 && info.st_mode & 0o777 == 0o755)
        #expect(try FileManager.default.contentsOfDirectory(atPath: victim).isEmpty)
        // The folder it made is still private, and empty.
        let made = try #require(moved.withLock { $0 })
        #expect(lstat(made, &info) == 0 && info.st_mode & 0o777 == 0o700)
        #expect(try FileManager.default.contentsOfDirectory(atPath: made).isEmpty)
    }

    @Test func eachEndpointHasItsOwnFolder() throws {
        let one = try endpoint()
        let two = try endpoint()
        #expect(one.directory != two.directory)
    }

    @Test func aPathTooLongForASocketIsRefusedBeforeAnythingIsMade() throws {
        let deep = folder.path + "/" + String(repeating: "d", count: 100)
        try FileManager.default.createDirectory(atPath: deep, withIntermediateDirectories: true)
        #expect(throws: MCPEndpoint.SetupError.self) {
            try MCPEndpoint(server: server, version: "9.9.9", verifier: Trusting(), parent: deep)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: deep).isEmpty)
    }

    @Test func theDefaultFolderIsTheUsersOwnTemporaryFolder() throws {
        let temporary = try #require(HeadOfficeSocket.userTemporaryDirectory())
        #expect(temporary.hasPrefix("/var/folders/") || temporary.hasPrefix("/private/var/folders/"))
        // With room to spare for "BinMan-<the longest pid>-XXXXXXXX/s".
        let resolved = try #require(HeadOfficeSocket.resolved(temporary))
        #expect(HeadOfficeSocket.fits(socketPath: HeadOfficeSocket.folderTemplate(parent: resolved, pid: 99_999) + "/s"))
        // An endpoint made there is named for this process, where the relay will look for it.
        let endpoint = try MCPEndpoint(server: server, version: "9.9.9", verifier: Trusting())
        defer { endpoint.stop() }
        #expect(endpoint.directory.hasPrefix(resolved + "/BinMan-\(getpid())-"))
        #expect(HeadOfficeSocket.pid(inFolderName: (endpoint.directory as NSString).lastPathComponent) == getpid())
        #expect(HeadOfficeSocket.isSocketPath(endpoint.socketPath, temporaryFolder: temporary))
        #expect(HeadOfficeSocket.checkOnDisk(socketPath: endpoint.socketPath))
    }

    // MARK: The hello and the ticket

    @Test func helloRoundTripsAndRejectsAnythingElse() {
        let ticket = TurnTicket()
        let hello = RelayHello(ticket: ticket, version: "0.16.0")
        let line = hello.line()
        #expect(line.last == 0x0A)
        #expect(RelayHello.parse(line.dropLast()) == hello)
        #expect(String(decoding: line, as: UTF8.self) == #"{"binman_relay":1,"ticket":"\#(ticket.value)","version":"0.16.0"}"# + "\n")

        for bad in [
            #"{"binman_relay":2,"ticket":"t","version":"1"}"#,
            #"{"ticket":"t","version":"1"}"#,
            #"{"binman_relay":1,"ticket":"t","version":"1","extra":true}"#,
            #"{"binman_relay":1,"ticket":7,"version":"1"}"#,
            #"["binman_relay",1]"#,
            "hello",
            #"{"binman_relay":1,"ticket":""# + String(repeating: "t", count: 2000) + #"","version":"1"}"#,
        ] {
            #expect(RelayHello.parse(Data(bad.utf8)) == nil, "\(bad.prefix(60))")
        }
    }

    @Test func ticketsAreFreshAndPlain() {
        let tickets = (0..<100).map { _ in TurnTicket().value }
        #expect(Set(tickets).count == 100)
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        for ticket in tickets {
            #expect(ticket.count == 22)
            #expect(ticket.allSatisfy(allowed.contains))
            #expect(!ticket.hasPrefix("-"))   // it's an argument on the relay's command line
        }
    }

    // MARK: The line reader's cap

    @Test func theLineReaderKeepsToItsCap() {
        var fds: [Int32] = [-1, -1]
        #expect(pipe(&fds) == 0)
        MCPServer.writeAll(Data("short\n\(String(repeating: "y", count: 50))\nafter\n".utf8), to: fds[1])
        close(fds[1])
        var reader = LineReader(fd: fds[0], maxLineLength: 10)
        #expect(reader.next() == Data("short".utf8))
        #expect(reader.next() == nil)
        #expect(reader.stop == .tooLong)
        close(fds[0])

        // No cap, as on stdio: anything goes, and the last line without a newline counts.
        #expect(pipe(&fds) == 0)
        let writeEnd = fds[1]
        // More than a pipe holds, so written alongside the reading.
        Thread.detachNewThread {
            MCPServer.writeAll(Data("\(String(repeating: "y", count: 200_000))\nend".utf8), to: writeEnd)
            close(writeEnd)
        }
        var open = LineReader(fd: fds[0])
        #expect(open.next()?.count == 200_000)
        #expect(open.next() == Data("end".utf8))
        #expect(open.next() == nil)
        #expect(open.stop == .endOfInput)
        close(fds[0])
    }

    // MARK: The real verifier, with this test process as the peer

    @Test func theRealVerifierKnowsThisProcess() throws {
        var pair: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { close(pair[0]); close(pair[1]) }
        let token = try #require(PeerToken.read(socket: pair[0]))
        #expect(PeerToken.pid(token) == getpid())
        #expect(PeerToken.parent(of: getpid()) == getppid())
        // The peer is this very process, so it's running our code by any requirement.
        #expect(OwnCode.requirement != nil)
        #expect(OwnCode.matches(token))

        let verifier = SystemPeerVerifier()
        let parent = getppid()
        #expect(verifier.verify(socket: pair[0], turn: turn(claudePID: parent, trust: .any)) == nil)
        #expect(verifier.verify(socket: pair[0], turn: turn(claudePID: parent == 1 ? 2 : 1, trust: .any)) == .wrongParent)
        // The parent isn't Anthropic's claude started with these arguments, whatever it is.
        #expect(verifier.verify(socket: pair[0], turn: turn(claudePID: parent, arguments: ["/nowhere/claude", "--not-this"], trust: .anthropic))
                == .claudeNotTrusted)
        // Not a socket at all.
        #expect(verifier.verify(socket: -1, turn: turn(claudePID: parent, trust: .any)) == .unknownPeer)
    }

    @Test func theRealVerifierLetsThisProcessThroughTheEndpoint() throws {
        let endpoint = try endpoint(verifier: SystemPeerVerifier())
        let turn = turn(claudePID: getppid(), trust: .any)
        endpoint.begin(turn)
        let client = try Client(endpoint.socketPath)
        client.hello(turn.ticket)
        client.send(Self.ping)
        #expect(client.receive()?["id"] == "p")

        // And not when the turn's claude is someone else.
        let other = self.turn(claudePID: getppid() == 1 ? 2 : 1, trust: .any)
        endpoint.begin(other)
        let refused = try Client(endpoint.socketPath)
        refused.hello(other.ticket)
        #expect(refused.closedWithoutReply())
        #expect(events.wait(for: .refused(.peer(.wrongParent))), "\(events.all)")
    }

    // MARK: Helpers

    /// What the stdio server says to the same lines, over pipes.
    func stdioReplies(_ lines: [String]) throws -> [JSONValue] {
        var input: [Int32] = [-1, -1], output: [Int32] = [-1, -1]
        #expect(pipe(&input) == 0 && pipe(&output) == 0)
        let server = self.server
        let done = DispatchSemaphore(value: 0)
        let (serverIn, serverOut) = (input[0], output[1])
        Thread.detachNewThread {
            server.serve(input: serverIn, output: serverOut)
            close(serverOut)
            done.signal()
        }
        MCPServer.writeAll(Data(lines.map { $0 + "\n" }.joined().utf8), to: input[1])
        close(input[1])
        let out = ChildProcess.readAll(output[0])
        done.wait()
        close(input[0])
        return try String(decoding: out, as: UTF8.self).split(separator: "\n").map { try JSONValue.parse(String($0)) }
    }

    static func token(pid: pid_t) -> audit_token_t {
        var token = audit_token_t()
        token.val.5 = UInt32(bitPattern: pid)
        return token
    }
}

/// Lets everyone in: for testing the protocol, not the peer check.
struct Trusting: PeerVerifier {
    func verify(socket: Int32, turn: MCPEndpoint.Turn) -> PeerRefusal? { nil }
}

/// Lets everyone in, but each check waits until `open()`: holds the endpoint's door (its accept
/// queue) so a test can line things up before anything is read.
final class Latch: PeerVerifier {
    private let opened = DispatchSemaphore(value: 0)
    private let count = OSAllocatedUnfairLock(initialState: 0)

    func verify(socket: Int32, turn: MCPEndpoint.Turn) -> PeerRefusal? {
        count.withLock { $0 += 1 }
        opened.wait()
        opened.signal()
        return nil
    }

    /// How many checks have started.
    var knocks: Int { count.withLock { $0 } }
    func waitUntilKnocked(timeout: TimeInterval = 30) -> Bool { waitUntil(timeout) { knocks > 0 } }
    func open() { opened.signal() }
}

/// Says whatever it's been told to, and can be told otherwise.
final class Gate: PeerVerifier {
    private let answer: OSAllocatedUnfairLock<PeerRefusal?>
    init(_ answer: PeerRefusal?) { self.answer = OSAllocatedUnfairLock(initialState: answer) }
    func set(_ answer: PeerRefusal?) { self.answer.withLock { $0 = answer } }
    func verify(socket: Int32, turn: MCPEndpoint.Turn) -> PeerRefusal? { answer.withLock { $0 } }
}

/// What the endpoint reported, from whichever thread.
final class Events: Sendable {
    private let list = OSAllocatedUnfairLock(initialState: [MCPEndpoint.Event]())
    func add(_ event: MCPEndpoint.Event) { list.withLock { $0.append(event) } }
    var all: [MCPEndpoint.Event] { list.withLock { $0 } }

    /// Whether `event` turns up in time. The endpoint reports before it closes the socket, so after
    /// a client has seen the close it's normally there already. Generous, because with several copies
    /// of the suite at once the endpoint's threads have been seen to wait seconds for a core. Only a
    /// failing test waits that long.
    func wait(for event: MCPEndpoint.Event, timeout: TimeInterval = 30) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if all.contains(event) { return true }
            usleep(10_000)
        }
        return false
    }
}

/// Notes made from the verifier's closures, in order.
final class Asked: Sendable {
    private let list = OSAllocatedUnfairLock(initialState: [String]())
    func note(_ what: String) { list.withLock { $0.append(what) } }
    var all: [String] { list.withLock { $0 } }
}

/// A temporary folder with a short path: a socket's whole path has to fit in 104 bytes, which the
/// usual test folders (with a UUID in their name) leave too little room for.
final class ShortTempDir {
    let path: String

    init() throws {
        let base = HeadOfficeSocket.userTemporaryDirectory() ?? NSTemporaryDirectory()
        var template = Array(((PathPolicy.realPath(base) ?? base) as NSString).appendingPathComponent("bmt-XXXXXX").utf8CString)
        guard mkdtemp(&template) != nil else { throw CocoaError(.fileWriteUnknown) }
        path = String(cString: template)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }
}

/// The relay's end of the socket, played by the test.
final class Client {
    let fd: Int32
    private var reader: LineReader

    init(_ socketPath: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        // Before connecting: macOS won't set it once the other end has closed (and the endpoint
        // may close at once), and a write after that would end the test run with SIGPIPE.
        var one: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            close(fd)
            throw POSIXError(.EIO)
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path)
            raw[path.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        // A test that would otherwise hang fails instead (not too soon: see `Events.wait`).
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        self.fd = fd
        reader = LineReader(fd: fd)
    }

    deinit { close(fd) }

    func hello(_ ticket: TurnTicket, version: String = "9.9.9") {
        send(data: RelayHello(ticket: ticket, version: version).line())
    }

    func send(_ line: String) { send(data: Data((line + "\n").utf8)) }
    func send(data: Data) { MCPServer.write(data, to: fd) }

    func receive() -> JSONValue? {
        reader.next().flatMap { try? JSONValue.parse($0) }
    }

    /// The endpoint closed its end having said nothing (more).
    func closedWithoutReply() -> Bool {
        reader.next() == nil && reader.stop != .timedOut
    }

    /// Closes our sending side, as a relay does when `claude` ends it.
    func shut() { shutdown(fd, SHUT_WR) }
}
