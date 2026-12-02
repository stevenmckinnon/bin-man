import Darwin
import Foundation
import os

/// `BinMan --mcp <socket> <ticket>`: what `claude` starts as head office's MCP server. It answers
/// nothing itself. It connects to the running app's endpoint (`MCPEndpoint`), says which turn it's
/// for (`RelayHello`), then copies bytes both ways between its stdin/stdout and that socket until
/// either side closes. The app answers every tool call, with its own records and permissions.
///
/// So it holds no authority of its own: started by anyone else, it can reach nothing the app
/// doesn't hand it, and the app hands nothing to a relay its own turn's `claude` didn't start (the
/// endpoint asks the kernel who's connecting). It never looks at Bin Man's records, preferences,
/// home folder or tools: everything here is sockets and bytes, plus the version string and the
/// code-signing check below. `MCPRelayTests` holds it to that by reading this file.
///
/// It checks the other end too: the socket must be in an endpoint's folder in this user's own
/// temporary folder, and whoever is listening on it must be running this app's code (its audit
/// token, from the kernel), so a socket another program put there can't pass itself off as the
/// app to `claude`. Any of that failing ends it at once, having relayed nothing.
///
/// `claude` 2.1 gives its stdio servers Unix sockets on fds 0, 1 and 2, not pipes, and ends them
/// with SIGINT; pipes work the same here (tests use them, and another version might).
public enum MCPRelay {
    /// The exit status when it wouldn't start (`EX_UNAVAILABLE`).
    public static let refusedStatus: Int32 = 69

    public enum Refusal: Error, Equatable, Sendable, CustomStringConvertible {
        /// The path isn't `<this user's temporary folder>/BinMan-<pid>-XXXXXXXX/s`.
        case notTheSocketFolder
        /// What's at the path isn't a private folder of ours holding a socket of ours.
        case notAnEndpoint
        case couldNotConnect(HeadOfficeSocket.Errno)
        /// The program listening isn't running this app's code.
        case notTheApp
        case helloNotSent

        public var description: String {
            switch self {
            case .notTheSocketFolder: "the socket isn't in head office's folder in this user's temporary folder"
            case .notAnEndpoint: "there's no private head-office socket of this user's there"
            case .couldNotConnect(let error): "couldn't connect to the app: \(error)"
            case .notTheApp: "whatever is listening there isn't Bin Man"
            case .helloNotSent: "the app closed the connection before it could be told which turn this is"
            }
        }
    }

    /// Why the copying stopped.
    public enum Ending: Equatable, Sendable {
        /// `claude`'s side closed (its end of stdin).
        case claudeClosed
        /// The app's side closed (the turn ended, or the app went).
        case appClosed
        case readFailed
        case writeFailed
        /// The other direction finished first. Never what `pump` returns.
        case stopped
    }

    /// What the relay asks the system, so tests can stand in for parts of it.
    public struct Checks: Sendable {
        /// The folder endpoints' folders must be in.
        public var temporaryFolder: @Sendable () -> String?
        /// Whether whoever listens on the other end of this connected socket is running our code.
        public var listenerIsOurs: @Sendable (Int32) -> Bool

        public init(temporaryFolder: @escaping @Sendable () -> String?, listenerIsOurs: @escaping @Sendable (Int32) -> Bool) {
            self.temporaryFolder = temporaryFolder
            self.listenerIsOurs = listenerIsOurs
        }

        public static let live = Checks(
            temporaryFolder: { HeadOfficeSocket.userTemporaryDirectory() },
            listenerIsOurs: { socket in PeerToken.read(socket: socket).map(OwnCode.matches) ?? false })
    }

    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "relay")

    // MARK: The program

    /// The whole of `BinMan --mcp <socket> <ticket>`, from `Launcher`. Returns the exit status.
    public static func run(socketPath: String, ticket: String) -> Int32 {
        prepareSignals()
        leaveIfOrphaned()
        let version = AppVersion.current
        switch relay(socketPath: socketPath, ticket: ticket, version: version, input: STDIN_FILENO, output: STDOUT_FILENO,
                     checks: .live, waitForBoth: false) {
        case .failure(let refusal):
            log.error("Head office relay refused: \(refusal.description, privacy: .public) (\(socketPath, privacy: .private))")
            FileHandle.standardError.write(Data("BinMan \(version): head office's relay didn't start: \(refusal)\n".utf8))
            return refusedStatus
        case .success(let ending):
            log.info("Head office relay finished: \(String(describing: ending), privacy: .public)")
            return 0
        }
    }

    /// `claude` ends its servers with SIGINT; whatever it or anyone else set up for those signals
    /// before starting us, they end us now. Writing to a side that's gone is an error to handle,
    /// not a signal.
    static func prepareSignals() {
        signal(SIGPIPE, SIG_IGN)
        var ending = sigset_t()
        sigemptyset(&ending)
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_DFL)
            sigaddset(&ending, sig)
        }
        sigprocmask(SIG_UNBLOCK, &ending, nil)
    }

    /// If `claude` goes without closing our side (a crash that leaves the socket held elsewhere),
    /// go too rather than linger.
    static func leaveIfOrphaned() {
        let parent = getppid()
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 2)
                if getppid() != parent { _exit(0) }
            }
        }
    }

    // MARK: Relaying

    /// Connects and checks the other end, sends the hello, then copies until either side closes.
    /// `waitForBoth: false` returns as soon as one direction has stopped (the program then exits,
    /// which ends the other); tests wait for both, so no thread outlives them.
    static func relay(socketPath: String, ticket: String, version: String, input: Int32, output: Int32,
                      checks: Checks, waitForBoth: Bool = true) -> Result<Ending, Refusal> {
        let socket: Int32
        switch connect(socketPath: socketPath, checks: checks) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let fd): socket = fd
        }
        let hello = RelayHello(ticket: TurnTicket(value: ticket), version: version).line()
        let sent = hello.withUnsafeBytes { writeAll(socket, $0.baseAddress!, $0.count) }
        guard sent else {
            close(socket)
            return .failure(.helloNotSent)
        }
        log.info("Head office relay connected")
        let ending = pump(input: input, output: output, socket: socket, waitForBoth: waitForBoth)
        if waitForBoth { close(socket) }
        return .success(ending)
    }

    /// The socket at `socketPath`, connected, once everything about it checks out.
    static func connect(socketPath: String, checks: Checks) -> Result<Int32, Refusal> {
        guard let temporary = checks.temporaryFolder(),
              HeadOfficeSocket.isSocketPath(socketPath, temporaryFolder: temporary) else { return .failure(.notTheSocketFolder) }
        guard HeadOfficeSocket.checkOnDisk(socketPath: socketPath) else { return .failure(.notAnEndpoint) }
        switch HeadOfficeSocket.connect(socketPath) {
        case .failure(let error):
            return .failure(.couldNotConnect(error))
        case .success(let fd):
            guard checks.listenerIsOurs(fd) else {
                close(fd)
                return .failure(.notTheApp)
            }
            return .success(fd)
        }
    }

    /// Copies `input` to `socket` and `socket` to `output`, each on a thread of its own (so neither
    /// direction can hold the other up), until one of them stops. Then the other is stopped too:
    /// woken from waiting, and the socket shut both ways so a write to it fails. Returns why the
    /// first one stopped.
    static func pump(input: Int32, output: Int32, socket: Int32, waitForBoth: Bool = true) -> Ending {
        var wake: [Int32] = [-1, -1]
        guard pipe(&wake) == 0 else { return .readFailed }
        let (wakeRead, wakeWrite) = (wake[0], wake[1])
        _ = fcntl(wakeRead, F_SETFD, FD_CLOEXEC)
        _ = fcntl(wakeWrite, F_SETFD, FD_CLOEXEC)
        let first = OSAllocatedUnfairLock<Ending?>(initialState: nil)
        let firstDone = DispatchSemaphore(value: 0)
        let allDone = DispatchGroup()
        for (from, to, closed) in [(input, socket, Ending.claudeClosed), (socket, output, Ending.appClosed)] {
            allDone.enter()
            let thread = Thread {
                let ending = copy(from: from, to: to, wake: wakeRead, endOfInput: closed)
                let isFirst = first.withLock { held -> Bool in
                    guard held == nil else { return false }
                    held = ending
                    return true
                }
                if isFirst { firstDone.signal() }
                allDone.leave()
            }
            thread.name = "head-office relay"
            thread.start()
        }
        firstDone.wait()
        var byte: UInt8 = 1
        _ = write(wakeWrite, &byte, 1)
        shutdown(socket, SHUT_RDWR)
        if waitForBoth {
            allDone.wait()
            close(wakeRead)
            close(wakeWrite)
        }
        return first.withLock { $0 } ?? .readFailed
    }

    /// One direction: whatever arrives on `source` goes to `destination`, as it arrives, until
    /// `source` ends, either side fails, or `wake` says stop.
    static func copy(from source: Int32, to destination: Int32, wake: Int32, endOfInput: Ending) -> Ending {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            switch waitUntilReadable(source, orWoken: wake) {
            case .woken: return .stopped
            case .failed: return .readFailed
            case .ready: break
            }
            let n = buffer.withUnsafeMutableBytes { read(source, $0.baseAddress, $0.count) }
            if n == 0 { return endOfInput }
            if n < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                return .readFailed
            }
            let written = buffer.withUnsafeBytes { writeAll(destination, $0.baseAddress!, n) }
            if !written { return .writeFailed }
        }
    }

    /// Writes all `count` bytes, however many goes it takes. A descriptor set not to block (whoever
    /// made it may have) is waited on rather than given up on. False when it can't be written to.
    static func writeAll(_ fd: Int32, _ base: UnsafeRawPointer, _ count: Int) -> Bool {
        var offset = 0
        while offset < count {
            let n = write(fd, base + offset, count - offset)
            if n > 0 {
                offset += n
                continue
            }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN {
                guard waitUntilWritable(fd) else { return false }
                continue
            }
            return false
        }
        return true
    }

    // MARK: Waiting

    // `select`, not `poll`: macOS's `poll` never reports the end of a named pipe (a FIFO) once its
    // last writer has gone, so a relay given one for stdin would wait for ever. `select` does.

    enum Readiness { case ready, woken, failed }

    /// Waits until `source` has something to read (or has ended), or `wake` has.
    static func waitUntilReadable(_ source: Int32, orWoken wake: Int32) -> Readiness {
        guard fitsInSet(source), fitsInSet(wake) else { return .failed }
        while true {
            var readable = fd_set()
            mark(source, in: &readable)
            mark(wake, in: &readable)
            if select(max(source, wake) + 1, &readable, nil, nil, nil) < 0 {
                if errno == EINTR { continue }
                return .failed
            }
            if isMarked(wake, in: &readable) { return .woken }
            if isMarked(source, in: &readable) { return .ready }
        }
    }

    /// Waits until `fd` can be written to. False if it can't be waited on.
    static func waitUntilWritable(_ fd: Int32) -> Bool {
        guard fitsInSet(fd) else { return false }
        while true {
            var writable = fd_set()
            mark(fd, in: &writable)
            if select(fd + 1, nil, &writable, nil, nil) >= 0 { return true }
            if errno != EINTR { return false }
        }
    }

    /// `FD_SETSIZE`: an `fd_set` holds descriptors below this. The relay's are a handful of small ones.
    private static let setSize = Int32(MemoryLayout<fd_set>.size * 8)

    private static func fitsInSet(_ fd: Int32) -> Bool { fd >= 0 && fd < setSize }

    /// `FD_SET`, which Swift doesn't import: bit `fd % 32` of word `fd / 32`.
    private static func mark(_ fd: Int32, in set: inout fd_set) {
        withUnsafeMutableBytes(of: &set.fds_bits) { raw in
            raw.bindMemory(to: Int32.self)[Int(fd / 32)] |= Int32(bitPattern: UInt32(1) << UInt32(fd % 32))
        }
    }

    /// `FD_ISSET`.
    private static func isMarked(_ fd: Int32, in set: inout fd_set) -> Bool {
        withUnsafeBytes(of: &set.fds_bits) { raw in
            raw.bindMemory(to: Int32.self)[Int(fd / 32)] & Int32(bitPattern: UInt32(1) << UInt32(fd % 32)) != 0
        }
    }
}
