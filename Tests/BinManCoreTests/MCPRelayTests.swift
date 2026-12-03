import Darwin
import Foundation
import os
import Testing
@testable import BinManCore

/// The relay `claude` starts as head office's server: real sockets and pipes in throwaway folders.
/// The checks on the other end are the real ones where a test says so; elsewhere the folder it must
/// be in is a test folder, and whether the listener is our code is answered by the test.
@Suite struct MCPRelayTests {
    static let version = "relay-test 1"

    // MARK: Copying

    @Test func everyByteGoesBothWaysUnchangedInLargeAmounts() throws {
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let (claudeWrites, relayReads) = try pipePair()
        let (relayWrites, claudeReads) = try pipePair()
        defer { [relayReads, relayWrites, claudeReads].forEach { close($0) } }
        // The relay's output can't hold more than a pipe's worth: it has to wait, not give up.
        _ = fcntl(relayWrites, F_SETFL, fcntl(relayWrites, F_GETFL) | O_NONBLOCK)

        let ticket = TurnTicket()
        let run = RelayRun(socketPath: app.socketPath, ticket: ticket.value, input: relayReads, output: relayWrites,
                           checks: .inFolder(folder.path))
        let connection = try #require(app.accept())
        defer { close(connection) }

        let fromClaude = randomBytes(3_000_017)
        let fromApp = randomBytes(2_500_003)
        let hello = RelayHello(ticket: ticket, version: Self.version).line()
        let atApp = Received(), atClaude = Received()
        let group = DispatchGroup()
        concurrently(group) { MCPServer.writeAll(fromClaude, to: claudeWrites) }
        concurrently(group) { MCPServer.writeAll(fromApp, to: connection) }
        // Read in small bites with pauses, so writes on the other side land in pieces.
        concurrently(group) { atApp.set(readExactly(connection, hello.count + fromClaude.count, bite: 7000, pauseEvery: 50)) }
        concurrently(group) { atClaude.set(readExactly(claudeReads, fromApp.count, bite: 5000, pauseEvery: 50)) }
        #expect(group.wait(timeout: .now() + 60) == .success)

        let reachedApp = try #require(atApp.value)
        #expect(reachedApp.prefix(hello.count) == hello)
        #expect(reachedApp.dropFirst(hello.count) == fromClaude)
        #expect(atClaude.value == fromApp)

        close(claudeWrites)
        #expect(run.wait() == .success(.claudeClosed))
        // And the app sees the end of it, with nothing more.
        #expect(readExactly(connection, 1).isEmpty)
    }

    @Test func theHelloComesFirstAndOnlyOnce() throws {
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let (claudeWrites, relayReads) = try pipePair()
        let (relayWrites, claudeReads) = try pipePair()
        defer { [relayReads, relayWrites, claudeReads].forEach { close($0) } }
        let ticket = TurnTicket()
        let run = RelayRun(socketPath: app.socketPath, ticket: ticket.value, input: relayReads, output: relayWrites,
                           checks: .inFolder(folder.path))
        let connection = try #require(app.accept())
        defer { close(connection) }

        // Before claude has said anything, the hello is there already.
        let hello = RelayHello(ticket: ticket, version: Self.version).line()
        #expect(readExactly(connection, hello.count) == hello)
        MCPServer.writeAll(Data("one\ntwo\n".utf8), to: claudeWrites)
        close(claudeWrites)
        #expect(run.wait() == .success(.claudeClosed))
        // Everything after it is claude's, unchanged; no second hello.
        #expect(readExactly(connection, 1 << 20) == Data("one\ntwo\n".utf8))
    }

    @Test func socketsWorkAsWellAsPipes() throws {
        // How claude 2.1 starts a stdio server: a Unix socket on each of fds 0, 1 and 2. Both one
        // socket for reading and writing and a socket each.
        for shared in [true, false] {
            let folder = try ShortTempDir()
            let app = try ListeningSocket(in: folder.path)
            let (claudeIn, relayIn) = try socketPair()
            let (claudeOut, relayOut) = shared ? (claudeIn, relayIn) : try socketPair()
            defer { Set([claudeIn, relayIn, claudeOut, relayOut]).forEach { close($0) } }
            let ticket = TurnTicket()
            let run = RelayRun(socketPath: app.socketPath, ticket: ticket.value, input: relayIn, output: relayOut,
                               checks: .inFolder(folder.path))
            let connection = try #require(app.accept())
            defer { close(connection) }
            let hello = RelayHello(ticket: ticket, version: Self.version).line()
            #expect(readExactly(connection, hello.count) == hello)

            MCPServer.writeAll(Data("request\n".utf8), to: claudeIn)
            #expect(readExactly(connection, 8) == Data("request\n".utf8))
            MCPServer.writeAll(Data("reply\n".utf8), to: connection)
            #expect(readExactly(claudeOut, 6) == Data("reply\n".utf8))

            shutdown(claudeIn, SHUT_WR)
            #expect(run.wait() == .success(.claudeClosed), "shared: \(shared)")
        }
    }

    @Test func namedPipesEndWhenTheirWriterCloses() throws {
        // A FIFO for stdin: macOS's poll never reports its end, which once left the relay waiting for ever.
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let fifo = folder.path + "/in"
        #expect(mkfifo(fifo, 0o600) == 0)
        let relayReads = open(fifo, O_RDONLY | O_NONBLOCK)
        let claudeWrites = open(fifo, O_WRONLY)
        #expect(relayReads >= 0 && claudeWrites >= 0)
        _ = fcntl(relayReads, F_SETFL, fcntl(relayReads, F_GETFL) & ~O_NONBLOCK)
        let (relayWrites, claudeReads) = try pipePair()
        defer { [relayReads, relayWrites, claudeReads].forEach { close($0) } }
        let ticket = TurnTicket()
        let run = RelayRun(socketPath: app.socketPath, ticket: ticket.value, input: relayReads, output: relayWrites,
                           checks: .inFolder(folder.path))
        let connection = try #require(app.accept())
        defer { close(connection) }
        let hello = RelayHello(ticket: ticket, version: Self.version).line()
        #expect(readExactly(connection, hello.count) == hello)
        MCPServer.writeAll(Data("request\n".utf8), to: claudeWrites)
        #expect(readExactly(connection, 8) == Data("request\n".utf8))
        close(claudeWrites)
        #expect(run.wait() == .success(.claudeClosed))
    }

    // MARK: Endings

    @Test func theAppClosingEndsIt() throws {
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let (claudeWrites, relayReads) = try pipePair()
        let (relayWrites, claudeReads) = try pipePair()
        defer { [claudeWrites, relayReads, relayWrites, claudeReads].forEach { close($0) } }
        let run = RelayRun(socketPath: app.socketPath, ticket: TurnTicket().value, input: relayReads, output: relayWrites,
                           checks: .inFolder(folder.path))
        let connection = try #require(app.accept())
        // As the endpoint does: the hello, then the rest.
        _ = readExactly(connection, RelayHello(ticket: TurnTicket(), version: Self.version).line().count)
        MCPServer.writeAll(Data("last words\n".utf8), to: connection)
        close(connection)
        // claude's side is still open, and it doesn't matter.
        #expect(run.wait() == .success(.appClosed))
        #expect(readExactly(claudeReads, 11) == Data("last words\n".utf8))
    }

    @Test func claudeClosingEndsItWithoutWaitingForTheApp() throws {
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let (claudeWrites, relayReads) = try pipePair()
        let (relayWrites, claudeReads) = try pipePair()
        defer { [relayReads, relayWrites, claudeReads].forEach { close($0) } }
        let run = RelayRun(socketPath: app.socketPath, ticket: TurnTicket().value, input: relayReads, output: relayWrites,
                           checks: .inFolder(folder.path))
        let connection = try #require(app.accept())
        defer { close(connection) }
        close(claudeWrites)
        // The app never closes: the relay shuts the socket itself.
        #expect(run.wait() == .success(.claudeClosed))
        var byte: UInt8 = 0
        // (The hello first, then the end.)
        _ = readExactly(connection, RelayHello(ticket: TurnTicket(), version: Self.version).line().count)
        #expect(read(connection, &byte, 1) == 0)
    }

    // MARK: What it won't connect to

    @Test func aSocketOutsideTheFolderOrNotOfOurShapeIsRefused() throws {
        let folder = try ShortTempDir()
        let elsewhere = try ShortTempDir()
        let name = "BinMan-\(getpid())-abcdEFGH"
        let good = try ListeningSocket(in: folder.path, name: name)
        let outside = try ListeningSocket(in: elsewhere.path, name: name)
        let oddName = try ListeningSocket(in: folder.path, name: "BinMan-x1-abcdEFGH")
        let longer = try ListeningSocket(in: folder.path, name: "BinMan-\(getpid())-abcdEFGHI")
        let other = try ListeningSocket(in: folder.path, name: "Other-\(getpid())-abcdEFGH")
        let unresolved = folder.path.replacingOccurrences(of: "/private/var/", with: "/var/")
        #expect(unresolved != folder.path)

        let refusedPaths = [
            outside.socketPath,
            oddName.socketPath,
            longer.socketPath,
            other.socketPath,
            folder.path + "/" + name + "/../" + name + "/s",
            folder.path + "/" + name + "//s",
            folder.path + "//" + name + "/s",
            folder.path + "/" + name + "/s/",
            folder.path + "/" + name + "/t",
            unresolved + "/" + name + "/s",           // the same place, spelled through the /var link
            name + "/s",
            "",
        ]
        for path in refusedPaths {
            #expect(try attempt(path, checks: .inFolder(folder.path)) == .notTheSocketFolder, "\(path)")
        }
        // Nor anything when there's no temporary folder to compare with.
        #expect(try attempt(good.socketPath, checks: MCPRelay.Checks(temporaryFolder: { nil }, app: { getpid() },
                                                                     listener: { PeerToken.read(socket: $0) }, isOurCode: { _ in true }))
                == .notTheSocketFolder)
        // None of them was even connected to.
        for socket in [good, outside, oddName, longer, other] {
            #expect(socket.accept(timeout: 0) == nil)
        }
    }

    @Test func somethingThatIsntAPrivateSocketOfOursIsRefused() throws {
        let folder = try ShortTempDir()
        let pid = getpid()

        // A folder others can look in.
        let open = try ListeningSocket(in: folder.path, name: "BinMan-\(pid)-open0000", mode: 0o755)
        #expect(try attempt(open.socketPath, checks: .inFolder(folder.path)) == .notAnEndpoint)

        // A link to a real endpoint folder, in place of the folder: never followed.
        let real = try ListeningSocket(in: folder.path, name: "BinMan-\(pid)-real0000")
        let link = folder.path + "/BinMan-\(pid)-link0000"
        #expect(symlink(real.folder, link) == 0)
        #expect(try attempt(link + "/s", checks: .inFolder(folder.path)) == .notAnEndpoint)

        // `s` a link to a socket.
        let linked = folder.path + "/BinMan-\(pid)-slnk0000"
        #expect(mkdir(linked, 0o700) == 0)
        #expect(symlink(real.socketPath, linked + "/s") == 0)
        #expect(try attempt(linked + "/s", checks: .inFolder(folder.path)) == .notAnEndpoint)

        // `s` a plain file.
        let plain = folder.path + "/BinMan-\(pid)-file0000"
        #expect(mkdir(plain, 0o700) == 0)
        #expect(FileManager.default.createFile(atPath: plain + "/s", contents: Data("x".utf8)))
        #expect(try attempt(plain + "/s", checks: .inFolder(folder.path)) == .notAnEndpoint)

        // No such folder.
        #expect(try attempt(folder.path + "/BinMan-\(pid)-none0000/s", checks: .inFolder(folder.path)) == .notAnEndpoint)

        // A socket nobody listens on.
        let gone = try ListeningSocket(in: folder.path, name: "BinMan-\(pid)-gone0000", listens: false)
        #expect(try attempt(gone.socketPath, checks: .inFolder(folder.path)) == .couldNotConnect(HeadOfficeSocket.Errno(ECONNREFUSED)))

        #expect(real.accept(timeout: 0) == nil)
    }

    @Test func aListenerThatIsntOurCodeHearsNothing() throws {
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let asked = OSAllocatedUnfairLock(initialState: [pid_t]())
        let checks = MCPRelay.Checks(temporaryFolder: { folder.path }, app: { getpid() }, listener: { PeerToken.read(socket: $0) },
                                     isOurCode: { token in asked.withLock { $0.append(PeerToken.pid(token)) }; return false })
        #expect(try attempt(app.socketPath, checks: checks) == .notTheApp)
        // Asked once, about the listener (this process), which it then closed with nothing sent:
        // not even the hello.
        #expect(asked.withLock { $0 } == [getpid()])
        let connection = try #require(app.accept())
        defer { close(connection) }
        #expect(readExactly(connection, 1 << 20).isEmpty)
    }

    @Test func theRealCheckKnowsThisProcessAsTheListener() throws {
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let (claudeWrites, relayReads) = try pipePair()
        let (relayWrites, claudeReads) = try pipePair()
        defer { [relayReads, relayWrites, claudeReads].forEach { close($0) } }
        let checks = MCPRelay.Checks.real(in: folder.path)
        let ticket = TurnTicket()
        let run = RelayRun(socketPath: app.socketPath, ticket: ticket.value, input: relayReads, output: relayWrites, checks: checks)
        let connection = try #require(app.accept())
        defer { close(connection) }
        let hello = RelayHello(ticket: ticket, version: Self.version).line()
        #expect(readExactly(connection, hello.count) == hello)
        close(claudeWrites)
        #expect(run.wait() == .success(.claudeClosed))
    }

    @Test func theRealCheckRefusesAnotherProgramListening() throws {
        // nc, Apple's, listening where an endpoint's socket would be: not our code.
        let folder = try ShortTempDir()
        let name = "BinMan-\(getpid())-ncnc0000"
        let socketFolder = folder.path + "/" + name
        #expect(mkdir(socketFolder, 0o700) == 0)
        let socketPath = socketFolder + "/s"
        let output = try TempDir()
        let heard = output.path("heard")
        #expect(FileManager.default.createFile(atPath: heard.path, contents: nil))
        let nc = Process()
        nc.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        nc.arguments = ["-U", "-l", socketPath]
        nc.standardInput = FileHandle.nullDevice
        nc.standardOutput = try FileHandle(forWritingTo: heard)
        nc.standardError = FileHandle.nullDevice
        try nc.run()
        defer {
            if nc.isRunning { kill(nc.processIdentifier, SIGKILL) }
            nc.waitUntilExit()
        }
        #expect(waitUntil(5) { var info = stat(); return lstat(socketPath, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK })

        #expect(try attempt(socketPath, checks: .real(in: folder.path)) == .notTheApp)
        // nc prints whatever it's sent: nothing.
        kill(nc.processIdentifier, SIGTERM)
        nc.waitUntilExit()
        #expect(try Data(contentsOf: heard).isEmpty)
    }

    @Test(.enabled(if: runBySwiftTest)) func aListenerRunningOurCodeThatIsntTheAppHearsNothing() throws {
        // The attack the pid check is for: another process listening where the app's socket
        // should be, running this very program's code (here, this test runner started again).
        // Its audit token passes the code check; it isn't the app that started the relay's claude.
        let folder = try ShortTempDir()
        let socketFolder = folder.path + "/BinMan-\(getpid())-lstn0000"
        #expect(mkdir(socketFolder, 0o700) == 0)
        let impostor = try ListenerProcess(socketPath: socketFolder + "/s")
        #expect(waitUntil(30) { var info = stat(); return lstat(socketFolder + "/s", &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK },
                "\(impostor.errors)")

        // What the code check alone would have said: the listener is our code.
        let probe = try #require(try? HeadOfficeSocket.connect(socketFolder + "/s").get())
        let token = try #require(PeerToken.read(socket: probe))
        close(probe)
        #expect(PeerToken.pid(token) == impostor.pid)
        #expect(OwnCode.matches(token))

        #expect(try attempt(socketFolder + "/s", checks: .real(in: folder.path)) == .notTheApp)
        // It heard nothing: not the hello, nor anything after it.
        #expect(impostor.finish().isEmpty, "\(impostor.errors)")
    }

    @Test func aRelayNotStartedByTheAppThatMadeTheSocketConnectsToNothing() throws {
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        for parentsParent in [pid_t?.none, 1, getpid() + 1] {
            let checks = MCPRelay.Checks(temporaryFolder: { folder.path }, app: { parentsParent },
                                         listener: { PeerToken.read(socket: $0) }, isOurCode: { _ in true })
            #expect(try attempt(app.socketPath, checks: checks) == .notStartedByTheApp, "\(String(describing: parentsParent))")
        }
        // Not even connected to.
        #expect(app.accept(timeout: 0) == nil)
    }

    @Test func theAppMustStillBeThereOnceTheListenerHasBeenChecked() throws {
        // The relay's parent went (or its parent did) while the listener was being looked at: what
        // the token named can't be trusted to have been the app, so nothing is sent.
        let folder = try ShortTempDir()
        let app = try ListeningSocket(in: folder.path)
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let checks = MCPRelay.Checks(temporaryFolder: { folder.path },
                                     app: { asked.withLock { $0 += 1; return $0 == 1 ? getpid() : nil } },
                                     listener: { PeerToken.read(socket: $0) }, isOurCode: { _ in true })
        #expect(try attempt(app.socketPath, checks: checks) == .notStartedByTheApp)
        #expect(asked.withLock { $0 } == 2)
        let connection = try #require(app.accept())
        defer { close(connection) }
        #expect(readExactly(connection, 1 << 20).isEmpty)
    }

    @Test func theAppIsTheRelaysParentsParent() {
        #expect(PeerToken.grandparent() == PeerToken.parent(of: getppid()))
        #expect(PeerToken.grandparent() != nil)
    }

    @Test func theSocketPathsPidIsTheFolders() {
        #expect(HeadOfficeSocket.pid(inSocketPath: "/var/x/BinMan-123-abcdEFGH/s") == 123)
        #expect(HeadOfficeSocket.pid(inSocketPath: "/var/x/BinMan-123-abcdEFGH/t") == nil)
        #expect(HeadOfficeSocket.pid(inSocketPath: "BinMan-123-abcdEFGH") == nil)
        #expect(HeadOfficeSocket.pid(inSocketPath: "/var/x/BinMan-12x-abcdEFGH/s") == nil)
    }

    // MARK: As its own process

    @Test(.enabled(if: runBySwiftTest)) func endsAtOnceOnSIGINTOrSIGTERM() throws {
        let mac = try FakeMac()
        let folder = try ShortTempDir()
        for signal in [SIGINT, SIGTERM] {
            let events = Events()
            let endpoint = try MCPEndpoint(server: MCPServer(tools: mac.tools(), version: AppVersion.current), version: AppVersion.current,
                                           verifier: Trusting(), parent: folder.path, report: { events.add($0) })
            defer { endpoint.stop() }
            let ticket = TurnTicket()
            endpoint.begin(MCPEndpoint.Turn(ticket: ticket, claudePID: getpid(), claudeArguments: ["claude"], trust: .any))
            let relay = try RelayProcess(socketPath: endpoint.socketPath, ticket: ticket.value, folder: folder.path)
            relay.send(#"{"jsonrpc":"2.0","id":"p","method":"ping"}"#)
            let reply = relay.lines.next(timeout: 30)
            #expect(reply.flatMap { try? JSONValue.parse($0) }?["id"] == "p", "\(reply ?? "nothing"): \(relay.errors)")

            let sent = Date()
            kill(relay.pid, signal)
            #expect(relay.wait(timeout: 5))
            #expect(Date().timeIntervalSince(sent) < 5)
            #expect(relay.process.terminationReason == .uncaughtSignal)
            #expect(relay.process.terminationStatus == signal)
            #expect(events.wait(for: .finished(.inputClosed)), "\(events.all)")
        }
    }

    @Test(.enabled(if: runBySwiftTest)) func endsWhenEitherSideCloses() throws {
        let mac = try FakeMac()
        let folder = try ShortTempDir()
        let events = Events()
        let endpoint = try MCPEndpoint(server: MCPServer(tools: mac.tools(), version: AppVersion.current), version: AppVersion.current,
                                       verifier: Trusting(), parent: folder.path, report: { events.add($0) })
        defer { endpoint.stop() }

        // claude closes its end.
        let first = TurnTicket()
        endpoint.begin(MCPEndpoint.Turn(ticket: first, claudePID: getpid(), claudeArguments: ["claude"], trust: .any))
        let one = try RelayProcess(socketPath: endpoint.socketPath, ticket: first.value, folder: folder.path)
        one.send(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#)
        #expect(one.lines.next(timeout: 30) != nil, "\(one.errors)")
        one.closeInput()
        #expect(one.wait(timeout: 5))
        #expect(one.process.terminationReason == .exit && one.process.terminationStatus == 0)
        #expect(events.wait(for: .finished(.inputClosed)), "\(events.all)")

        // The app ends the turn.
        let second = TurnTicket()
        endpoint.begin(MCPEndpoint.Turn(ticket: second, claudePID: getpid(), claudeArguments: ["claude"], trust: .any))
        let two = try RelayProcess(socketPath: endpoint.socketPath, ticket: second.value, folder: folder.path)
        two.send(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#)
        #expect(two.lines.next(timeout: 30) != nil, "\(two.errors)")
        endpoint.end(second)
        #expect(two.wait(timeout: 5))
        #expect(two.process.terminationReason == .exit && two.process.terminationStatus == 0)
        #expect(two.lines.next(timeout: 1) == nil)
        #expect(events.wait(for: .cancelled), "\(events.all)")
    }

    @Test(.enabled(if: runBySwiftTest)) func refusingToStartSaysSoOnStderrAndNothingOnStdout() throws {
        let relay = try RelayProcess(socketPath: "/tmp/BinMan-1-abcdEFGH/s", ticket: TurnTicket().value)
        #expect(relay.wait(timeout: 30))
        #expect(relay.process.terminationReason == .exit)
        #expect(relay.process.terminationStatus == MCPRelay.refusedStatus)
        #expect(relay.lines.next(timeout: 1) == nil)
        #expect(relay.lines.leftover.isEmpty)
        #expect(relay.errors.contains("head office's relay didn't start: the socket isn't in head office's folder"), "\(relay.errors)")
        #expect(relay.errors.contains(AppVersion.current))
    }

    // MARK: What it is made of

    @Test func theRelayHasNothingToDoWithTheAppsRecordsOrTools() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let forbidden = ["AppPaths", "UserDefaults", "SupportFiles", "MCPTools", "MCPServer", "ToolEnvironment", "PathPolicy",
                         "KeepList", "KerbStore", "PreferencesStore", "FileManager", "NSHomeDirectory", "ProcessInfo",
                         "getenv", "environ", "HOME"]
        for file in ["BinManCore/Claude/MCPRelay.swift", "BinManCore/Claude/HeadOfficeSocket.swift", "BinManCore/AppVersion.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            // The code, not what its comments say about it.
            let code = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { line in line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line) }
                .joined(separator: "\n")
            for word in forbidden {
                #expect(!code.contains(word), "\(file) uses \(word)")
            }
            let imports = code.split(separator: "\n").filter { $0.hasPrefix("import ") }.map { String($0.dropFirst(7)) }
            #expect(Set(imports).isSubset(of: ["Darwin", "Foundation", "os", "MachO"]), "\(file): \(imports)")
        }

        // In the program, the relay comes before anything that works out a path, reads a preference or
        // opens a record, in either kind of build.
        let launcher = try String(contentsOf: sources.appendingPathComponent("BinMan/Launcher.swift"), encoding: .utf8)
        let relay = try #require(launcher.range(of: "ToolServerCommandLine.check(args)"))
        for later in ["AppPaths", "UserDefaults", "migrateOldBundleDefaults()", "BinManApp.main()", "#if !BINMAN_RELEASED"] {
            let first = try #require(launcher.range(of: later), "\(later)")
            #expect(relay.lowerBound < first.lowerBound, "\(later) comes before the relay")
        }
        #expect(launcher.contains("exit(MCPRelay.run(socketPath: socketPath, ticket: ticket))"))
        // And nothing in the program serves tools over stdio any more.
        let program = try FileManager.default.subpathsOfDirectory(atPath: sources.appendingPathComponent("BinMan").path)
            .filter { $0.hasSuffix(".swift") }
        for file in program {
            let text = try String(contentsOf: sources.appendingPathComponent("BinMan/" + file), encoding: .utf8)
            #expect(!text.contains(".serve("), "\(file)")
            #expect(!text.contains("serveStandardIO"), "\(file)")
        }
    }

    @Test func theProgramIgnoresSIGPIPEBeforeAnythingElse() throws {
        // In every mode (the relay, the probes, the app), before any socket or pipe is written to.
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let launcher = try String(contentsOf: sources.appendingPathComponent("BinMan/Launcher.swift"), encoding: .utf8)
        let main = try #require(launcher.range(of: "static func main() {"))
        let ignore = try #require(launcher.range(of: "signal(SIGPIPE, SIG_IGN)"))
        let firstCode = launcher[main.upperBound...].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("//") }
        #expect(firstCode == "signal(SIGPIPE, SIG_IGN)")
        #expect(ignore.lowerBound < (try #require(launcher.range(of: "ToolServerCommandLine.check(args)"))).lowerBound)
    }

    @Test func anUpdateStopsTheTurnButLeavesTheEndpoint() throws {
        // If the install is held back or fails, the app carries on: head office must still work.
        // Only quitting stops the endpoint (and removes its socket and folder).
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/BinMan")
        let model = try String(contentsOf: sources.appendingPathComponent("AppModel.swift"), encoding: .utf8)
        let start = try #require(model.range(of: "func prepareForUpdate() {"))
        let rest = model[start.upperBound...]
        let body = rest[..<(try #require(rest.range(of: "\n    }"))).lowerBound]
        #expect(body.contains("chat.stopForUpdate()"))
        #expect(!body.contains("shutdown"))
        // Who does stop it: quitting, and the smoke run's own end.
        var callers: [String] = []
        for file in try FileManager.default.subpathsOfDirectory(atPath: sources.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            if text.contains("chat.shutdown()") { callers.append(file) }
        }
        #expect(callers.sorted() == ["BinManApp.swift", "Dev/UISmoke.swift"])
    }

    @Test func theVersionComesFromTheBundleOrTheBuild() {
        #expect(AppVersion.describe(info: ["CFBundleShortVersionString": "0.16.0", "CFBundleVersion": "0.16.0"], binaryID: "U")
                == "0.16.0 (0.16.0)")
        #expect(AppVersion.describe(info: ["CFBundleShortVersionString": "0.16.0"], binaryID: "U") == "0.16.0")
        #expect(AppVersion.describe(info: nil, binaryID: "ABC") == "development ABC")
        #expect(AppVersion.describe(info: ["CFBundleShortVersionString": ""], binaryID: nil) == "development unknown")
        // This binary has a build UUID, and the version is worked out once.
        let uuid = AppVersion.mainBinaryUUID()
        #expect(uuid != nil)
        #expect(uuid == AppVersion.mainBinaryUUID())
        #expect(AppVersion.current == AppVersion.describe(info: Bundle.main.infoDictionary, binaryID: uuid))
    }

    // MARK: Helpers

    /// What the relay says to `path`, which mustn't get as far as relaying. A relay that does go
    /// ahead (a test failing) is ended, by claude closing its side, rather than left waiting.
    func attempt(_ path: String, checks: MCPRelay.Checks) throws -> MCPRelay.Refusal? {
        let (claudeWrites, relayReads) = try pipePair()
        let (relayWrites, claudeReads) = try pipePair()
        let run = RelayRun(socketPath: path, ticket: TurnTicket().value, input: relayReads, output: relayWrites, checks: checks)
        var result = run.wait(timeout: 10)
        close(claudeWrites)
        if result == nil { result = run.wait(timeout: 10) }
        guard let result else {
            Issue.record("the relay neither refused nor finished")
            return nil
        }
        close(relayReads)
        close(relayWrites)
        // Nothing reached claude. (Read to the end, which closes it.)
        #expect(ChildProcess.readAll(claudeReads).isEmpty)
        guard case .failure(let refusal) = result else { return nil }
        return refusal
    }
}

/// Run on its own by `RelayProcess` (and the end-to-end tests' stand-in `claude`), in a fresh copy of
/// the test runner: that copy is then the relay, exactly as `Launcher` runs it. Does nothing in a
/// normal test run.
@Suite struct RelayStandIn {
    static let variables = ["BINMAN_TEST_RELAY_1", "BINMAN_TEST_RELAY_2", "BINMAN_TEST_RELAY_3"]
    /// When set, the endpoint is in this folder rather than the user's temporary folder, and the
    /// test that started the relay (its parent, not its parent's parent) plays the app. Unset (the
    /// end-to-end tests, where a fake `claude` sits between them), every check is the real one.
    static let folderVariable = "BINMAN_TEST_RELAY_FOLDER"
    static let testName = "actsAsTheRelayWhenAskedTo"

    @Test func actsAsTheRelayWhenAskedTo() {
        let environment = ProcessInfo.processInfo.environment
        let given = Self.variables.compactMap { environment[$0] }
        guard given.count == Self.variables.count else { return }
        var checks = MCPRelay.Checks.live
        if let folder = environment[Self.folderVariable] {
            checks.temporaryFolder = { folder }
            checks.app = { getppid() }
        }
        switch ToolServerCommandLine.check(["BinMan"] + given) {
        case .relay(let socketPath, let ticket):
            exit(MCPRelay.run(socketPath: socketPath, ticket: ticket, checks: checks))
        case .refused, .notRequested:
            FileHandle.standardError.write(Data("stand-in relay: refused \(given)\n".utf8))
            exit(64)
        }
    }

    /// The runner, its arguments and environment for starting this test process again as the relay
    /// (add the variables for its three arguments). Throws when not run by `swift test`.
    static func command() throws -> (executable: String, arguments: [String], environment: [String: String]) {
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "--test-bundle-path"), flag + 1 < args.count else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "not run by swift test: \(args)"])
        }
        let bundle = args[flag + 1]
        var environment = ProcessInfo.processInfo.environment
        if let runtime = HomeProbe.sanitizerRuntime() {
            environment["DYLD_INSERT_LIBRARIES"] = [runtime, environment["DYLD_INSERT_LIBRARIES"]]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ":")
        }
        return (args[0], ["--test-bundle-path", bundle, bundle, "--testing-library", "swift-testing", "--filter", testName], environment)
    }
}

/// Run on its own by `ListenerProcess`: listens on the socket path it's given (in a folder the
/// test made), accepts one connection, and writes everything it hears to stdout. Plays a program
/// that isn't the app but runs the app's code. Does nothing in a normal test run.
@Suite struct ListenerStandIn {
    static let variable = "BINMAN_TEST_LISTEN_AT"
    static let testName = "listensWhenAskedTo"

    @Test func listensWhenAskedTo() {
        guard let path = ProcessInfo.processInfo.environment[Self.variable] else { return }
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var address = HeadOfficeSocket.address(path) else { exit(70) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(fd, 8) == 0 else { exit(71) }
        // The test connects once to look at the token, then the relay connects: hear both out.
        for _ in 0..<2 {
            let connection = accept(fd, nil, nil)
            guard connection >= 0 else { exit(72) }
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let n = read(connection, &buffer, buffer.count)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { break }
                _ = MCPServer.write(Data(buffer[..<n]), to: STDOUT_FILENO)
            }
            close(connection)
        }
        exit(0)
    }
}

// MARK: Helpers

/// Whether this is `swift test`'s runner, which a test can start again as the relay (see `RelayStandIn`).
let runBySwiftTest = ProcessInfo.processInfo.arguments.contains("--test-bundle-path")

/// A stand-in for the app's endpoint: a folder named as an endpoint's, with a socket listening in it.
final class ListeningSocket {
    let folder: String
    let socketPath: String
    private let listener = OSAllocatedUnfairLock<Int32>(initialState: -1)

    /// `listens: false` binds the socket and never listens on it, so every connection is refused,
    /// whatever else is going on in the process (a closed listener can live on a moment in a child
    /// that another test is starting, with a copy of the descriptors).
    init(in parent: String, name: String = "BinMan-\(getpid())-abcdEFGH", mode: mode_t = 0o700, listens: Bool = true) throws {
        folder = parent + "/" + name
        socketPath = folder + "/s"
        func failed(_ step: String) -> Error {
            CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "\(step) \(socketPath): \(String(cString: strerror(errno)))"])
        }
        guard mkdir(folder, 0o700) == 0, chmod(folder, mode) == 0 else { throw failed("mkdir") }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var address = HeadOfficeSocket.address(socketPath) else { throw failed("socket") }
        // On the listener, so every accepted socket has it from the start (setting it later fails
        // once the other end has closed, and a write would then raise SIGPIPE).
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, !listens || listen(fd, 8) == 0 else {
            let error = failed("bind")
            close(fd)
            throw error
        }
        listener.withLock { $0 = fd }
    }

    deinit { stopListening() }

    /// Closes the listening socket and leaves the socket file where it is.
    func stopListening() {
        let fd = listener.withLock { fd in defer { fd = -1 }; return fd }
        if fd >= 0 { close(fd) }
    }

    /// The next connection, if one comes within `timeout` seconds.
    func accept(timeout: TimeInterval = 10) -> Int32? {
        let fd = listener.withLock { $0 }
        var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, Int32(timeout * 1000)) == 1 else { return nil }
        let connection = Darwin.accept(fd, nil, nil)
        guard connection >= 0 else { return nil }
        return connection
    }
}

/// `MCPRelay.relay` on a thread of its own.
final class RelayRun: Sendable {
    private let result = OSAllocatedUnfairLock<Result<MCPRelay.Ending, MCPRelay.Refusal>?>(initialState: nil)
    private let done = DispatchSemaphore(value: 0)

    init(socketPath: String, ticket: String, input: Int32, output: Int32, checks: MCPRelay.Checks) {
        Thread.detachNewThread { [result, done] in
            let outcome = MCPRelay.relay(socketPath: socketPath, ticket: ticket, version: MCPRelayTests.version,
                                         input: input, output: output, checks: checks)
            result.withLock { $0 = outcome }
            done.signal()
        }
    }

    /// How it ended, or nil if it hasn't within `timeout` seconds.
    func wait(timeout: TimeInterval = 10) -> Result<MCPRelay.Ending, MCPRelay.Refusal>? {
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        done.signal()
        return result.withLock { $0 }
    }
}

/// The relay as its own process: this test runner started again as `RelayStandIn`, with pipes for
/// stdin and stdout as `claude` would give it.
final class RelayProcess {
    let process = Process()
    let lines: LineFeed
    private let input: FileHandle
    private let exited = DispatchSemaphore(value: 0)
    private let errorsFile: TempDir

    /// `folder`: where the endpoint is, instead of the user's temporary folder, with this test
    /// process playing the app (see `RelayStandIn.folderVariable`).
    init(socketPath: String, ticket: String, folder: String? = nil) throws {
        let (executable, arguments, base) = try RelayStandIn.command()
        var environment = base
        for (name, value) in zip(RelayStandIn.variables, ["--mcp", socketPath, ticket]) { environment[name] = value }
        if let folder { environment[RelayStandIn.folderVariable] = folder }
        errorsFile = try TempDir()
        let errors = errorsFile.path("stderr")
        FileManager.default.createFile(atPath: errors.path, contents: nil)
        let stdin = Pipe(), stdout = Pipe()
        // A write after it's gone is an error here, not a signal that ends the test run.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = try FileHandle(forWritingTo: errors)
        process.terminationHandler = { [exited] _ in exited.signal() }
        input = stdin.fileHandleForWriting
        lines = LineFeed(fd: stdout.fileHandleForReading.fileDescriptor)
        try process.run()
    }

    deinit {
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            _ = exited.wait(timeout: .now() + 5)
        }
    }

    var pid: pid_t { process.processIdentifier }

    func send(_ line: String) { _ = MCPServer.write(Data((line + "\n").utf8), to: input.fileDescriptor) }

    func closeInput() { try? input.close() }

    /// Whether it ended within `timeout` seconds.
    func wait(timeout: TimeInterval) -> Bool {
        guard exited.wait(timeout: .now() + timeout) == .success else { return false }
        exited.signal()
        return true
    }

    /// What it wrote to stderr so far.
    var errors: String { (try? String(contentsOf: errorsFile.path("stderr"), encoding: .utf8)) ?? "" }
}

/// Lines from a descriptor, each waited for no longer than it's asked to be.
final class LineFeed {
    let fd: Int32
    private(set) var leftover = Data()

    init(fd: Int32) { self.fd = fd }

    /// The next line without its newline, or nil at the end or after `timeout` seconds.
    func next(timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let newline = leftover.firstIndex(of: 0x0A) {
                let line = leftover[leftover.startIndex..<newline]
                leftover = Data(leftover[leftover.index(after: newline)...])
                return String(decoding: line, as: UTF8.self)
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let polled = poll(&ready, 1, Int32(max(1, remaining * 1000)))
            if polled < 0, errno == EINTR { continue }
            guard polled > 0 else { return nil }
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            let n = read(fd, &chunk, chunk.count)
            guard n > 0 else { return nil }
            leftover.append(contentsOf: chunk[..<n])
        }
    }
}

/// A value one thread sets and another reads.
final class Received: Sendable {
    private let box = OSAllocatedUnfairLock<Data?>(initialState: nil)
    func set(_ data: Data) { box.withLock { $0 = data } }
    var value: Data? { box.withLock { $0 } }
}

extension MCPRelay.Checks {
    /// The real code check never comes into it: endpoint folders are in `folder`, this test
    /// process is the app (as the stand-in listeners named for it are), and its code is ours.
    static func inFolder(_ folder: String) -> MCPRelay.Checks {
        MCPRelay.Checks(temporaryFolder: { folder }, app: { getpid() }, listener: { PeerToken.read(socket: $0) }, isOurCode: { _ in true })
    }

    /// The real checks on the listener (the kernel's token, our own code), with endpoint folders
    /// in `folder` and this test process as the app.
    static func real(in folder: String) -> MCPRelay.Checks {
        MCPRelay.Checks(temporaryFolder: { folder }, app: { getpid() }, listener: MCPRelay.Checks.live.listener,
                        isOurCode: MCPRelay.Checks.live.isOurCode)
    }
}

/// `ListenerStandIn` as its own process: this test runner started again, listening on `socketPath`.
final class ListenerProcess {
    let process = Process()
    private let output = Pipe()
    private let errorsFile: TempDir

    init(socketPath: String) throws {
        let (executable, _, base) = try RelayStandIn.command()
        var environment = base
        environment[ListenerStandIn.variable] = socketPath
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "--test-bundle-path"), flag + 1 < args.count else { throw POSIXError(.EINVAL) }
        let bundle = args[flag + 1]
        errorsFile = try TempDir()
        FileManager.default.createFile(atPath: errorsFile.path("stderr").path, contents: nil)
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["--test-bundle-path", bundle, bundle, "--testing-library", "swift-testing", "--filter", ListenerStandIn.testName]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = try FileHandle(forWritingTo: errorsFile.path("stderr"))
        try process.run()
    }

    deinit {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }

    var pid: pid_t { process.processIdentifier }

    /// Everything it heard, once it has finished (or been ended after 30 seconds).
    func finish() -> Data {
        let deadline = Date().addingTimeInterval(30)
        while process.isRunning, Date() < deadline { usleep(10_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        return output.fileHandleForReading.readDataToEndOfFile()
    }

    var errors: String { (try? String(contentsOf: errorsFile.path("stderr"), encoding: .utf8)) ?? "" }
}

func pipePair() throws -> (write: Int32, read: Int32) {
    var fds: [Int32] = [-1, -1]
    guard pipe(&fds) == 0 else { throw POSIXError(.EIO) }
    _ = fcntl(fds[1], F_SETNOSIGPIPE, 1)
    return (fds[1], fds[0])
}

func socketPair() throws -> (Int32, Int32) {
    var fds: [Int32] = [-1, -1]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw POSIXError(.EIO) }
    var one: Int32 = 1
    for fd in fds { setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) }
    return (fds[0], fds[1])
}

func randomBytes(_ count: Int) -> Data {
    var data = Data(count: count)
    data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, count) }
    return data
}

/// Exactly `count` bytes from `fd`, or fewer if it ends first or `timeout` seconds pass; read
/// `bite` at a time, pausing now and then if asked to.
func readExactly(_ fd: Int32, _ count: Int, bite: Int = 64 * 1024, pauseEvery: Int = 0, timeout: TimeInterval = 30) -> Data {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: bite)
    var reads = 0
    let deadline = Date().addingTimeInterval(timeout)
    while data.count < count {
        // A test that would otherwise hang fails instead.
        var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { break }
        let polled = poll(&ready, 1, Int32(max(1, remaining * 1000)))
        if polled < 0, errno == EINTR { continue }
        guard polled > 0 else { break }
        let n = read(fd, &buffer, min(bite, count - data.count))
        if n < 0, errno == EINTR || errno == EAGAIN { continue }
        guard n > 0 else { break }
        data.append(contentsOf: buffer[..<n])
        reads += 1
        if pauseEvery > 0, reads % pauseEvery == 0 { usleep(1000) }
    }
    return data
}

func concurrently(_ group: DispatchGroup, _ work: @escaping @Sendable () -> Void) {
    group.enter()
    Thread.detachNewThread {
        work()
        group.leave()
    }
}

/// Whether `condition` comes true within `timeout` seconds.
func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        usleep(10_000)
    }
    return condition()
}
