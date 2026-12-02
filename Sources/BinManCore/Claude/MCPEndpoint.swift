import Darwin
import Foundation
import os

/// Head office's tools, answered by the running app itself over a Unix domain socket, rather than
/// by a second copy of Bin Man that anything running as the user could start and borrow the app's
/// permissions through. `claude` starts `BinMan --mcp <socket> <ticket>` (`MCPRelay`), which only
/// copies bytes between `claude` and this socket and can reach nothing on its own.
///
/// How a turn uses it: the app registers the turn (`begin`) with a fresh `TurnTicket` and the pid of
/// the `claude` it started; the relay that `claude` starts connects, the endpoint checks with the
/// kernel who it is (`PeerVerifier`), reads its hello (`RelayHello`: the ticket and the app's
/// version), and from then on answers MCP exactly as the stdio server does, through the same
/// `MCPServer` and `MCPTools`, within `Limits`. Anything that doesn't fit is closed without a word:
/// no live turn, a refused peer, a bad hello, a second connection for the same turn, the same
/// ticket again. One turn at a time; ending it (`end`, or `begin` of the next) closes its
/// connection. `stop()` closes everything and removes the socket and its folder.
///
/// The socket lives in a folder of its own, made fresh for each endpoint with mode 0700, inside the
/// per-user temporary folder macOS gives each account (`confstr(_CS_DARWIN_USER_TEMP_DIR)`, under
/// `/var/folders`), named as `HeadOfficeSocket` says. That folder is the user's own, its path
/// doesn't come from the environment (as `TMPDIR` would, which whoever starts the app controls),
/// and it's short enough for a socket's 104-byte path limit, which a folder under Application
/// Support might not be. The 0700 mode only keeps other users out; programs running as this user
/// are kept out by the peer check. A crash leaves the folder behind; `sweepLeftovers` tidies those.
///
/// Programs running as this user can also rename, replace or link things in that folder and in the
/// temporary folder above it, so the endpoint never trusts a path twice: it holds descriptors to
/// both folders from the moment it makes its own, sets the mode and removes things through them
/// (`fchmod`, `unlinkat`), never by following a path that might now lead somewhere else; and
/// `bind`, which only takes a path, is checked before and after against the folder it holds, with
/// anything else a failure to set up.
///
/// Threads: connections are accepted and checked on one serial queue, which never waits on a
/// client; each admitted connection is then served on a thread of its own, at the priority of
/// work the user is waiting for, with a stack well beyond what parsing a request needs. Only one
/// connection is admitted per turn, but one isn't always alone: a connection cut while it's inside
/// a tool call finishes that call (each has a time budget, `ToolEnvironment.timeBudget`) and its
/// reply goes nowhere, so for that long the next turn's calls can run beside it. That's safe:
/// `MCPTools` is a value with no shared state, and its calls only read. Nothing here touches the
/// main actor.
public final class MCPEndpoint: Sendable {
    /// What one turn's connection may use. Over a limit, the connection ends or the request gets a
    /// JSON-RPC error with a plain sentence the model can pass on.
    public struct Limits: Sendable, Equatable {
        /// The longest line accepted from the relay. A request is a tool name and a few small
        /// arguments; the biggest, `propose_cleanup` with its 50 items, is tens of kilobytes. 1 MiB
        /// is far past anything real and still stops a client that never sends a newline.
        public var maxLineBytes: Int
        /// `tools/call` requests answered in one turn. The CLI runs at most 16 agent turns per
        /// message (`ClaudeSession.Configuration.maxTurns`), a few calls each at the outside; 64
        /// leaves room for that, and stops a runaway loop from walking the disk all afternoon.
        public var maxCalls: Int
        /// Bytes in and out together over the whole connection. The largest single results are tens
        /// of kilobytes, so 64 calls rarely come to 4 MiB; twice that is headroom, and a ceiling on
        /// how much of the disk's names one turn can carry off.
        public var maxBytes: Int
        /// How long the connection may sit with nothing arriving, the hello included. Between tool
        /// calls the model may think and write for a while, so this is generous; it's there so a
        /// relay that's wedged doesn't hold the turn's only connection and its thread for good. The
        /// turn ending closes it sooner. Time spent answering a call doesn't count.
        public var idleTimeout: TimeInterval

        public init(maxLineBytes: Int = 1 << 20, maxCalls: Int = 64, maxBytes: Int = 8 << 20, idleTimeout: TimeInterval = 300) {
            self.maxLineBytes = maxLineBytes
            self.maxCalls = maxCalls
            self.maxBytes = maxBytes
            self.idleTimeout = idleTimeout
        }
    }

    /// The turn whose relay may connect.
    public struct Turn: Sendable {
        public let ticket: TurnTicket
        /// The `claude` the app started for this turn, which must be the relay's parent.
        public let claudePID: pid_t
        /// What it was started with, its path first, as given to `ChildProcess.spawn`: checked again
        /// with `CLITrust.allows` when the relay connects.
        public let claudeArguments: [String]
        public let trust: CLITrust
        /// When that `claude` started, read when the turn is made (while it's held, so it's
        /// certainly that process): the pid alone can name another process once it's been reaped.
        /// Nil if it couldn't be read, and then no relay is let in.
        public let claudeStarted: ProcessStart?

        /// Reads `claude`'s start time now: make it while `claude` is held.
        public init(ticket: TurnTicket, claudePID: pid_t, claudeArguments: [String], trust: CLITrust = .anthropic) {
            self.init(ticket: ticket, claudePID: claudePID, claudeArguments: claudeArguments, trust: trust,
                      claudeStarted: ProcessStart.of(claudePID))
        }

        public init(ticket: TurnTicket, claudePID: pid_t, claudeArguments: [String], trust: CLITrust, claudeStarted: ProcessStart?) {
            self.ticket = ticket
            self.claudePID = claudePID
            self.claudeArguments = claudeArguments
            self.trust = trust
            self.claudeStarted = claudeStarted
        }
    }

    /// Why a connection was closed before any MCP was spoken.
    public enum Refusal: Error, Sendable, Equatable {
        case noLiveTurn
        /// The turn already had its connection, or has had it.
        case turnTaken
        case peer(PeerRefusal)
        /// The first line wasn't a hello (or never came).
        case badHello
        case wrongTicket
        case versionMismatch
        /// The accepted socket couldn't be set up as it must be (not to raise SIGPIPE, timeouts):
        /// typically its other end had already closed.
        case unusable
    }

    /// What became of a connection, for the log and for tests.
    public enum Event: Sendable, Equatable {
        case refused(Refusal)
        /// It was served until this ended it.
        case finished(MCPServer.Ending)
        /// The app ended the turn (or stopped the endpoint) while it was connected.
        case cancelled
    }

    public struct SetupError: Error, CustomStringConvertible {
        public let description: String
    }

    /// The socket's path, for the relay's arguments.
    public let socketPath: String
    /// The per-launch folder holding it.
    public let directory: String
    let server: MCPServer
    let version: String
    let verifier: any PeerVerifier
    let limits: Limits
    let report: @Sendable (Event) -> Void

    private let listener: Int32
    /// The temporary folder and the endpoint's own folder in it, held from the moment it's made, and
    /// the folder's name in it: everything done to them after that is done through these.
    private let place: Place
    private let state = OSAllocatedUnfairLock(initialState: State())
    /// The user is waiting on whatever comes through here: not a background queue.
    private let door = DispatchQueue(label: "uk.co.stevenmckinnon.binman.endpoint", qos: .userInitiated)
    private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "endpoint")

    private struct State {
        var current: Live?
        var stopped = false
        /// Held here rather than in a `let` because it's cancelled from `stop()`.
        var source: DispatchSourceRead?
    }

    private struct Live {
        let turn: Turn
        var slot: Slot
    }

    private enum Slot {
        case open
        case taken(Connection)
        /// It had its connection; the ticket can't be used again.
        case spent
    }

    /// Starts listening. `version` is the app's, which the relay's hello must match. `parent` is
    /// where the per-launch folder goes (the user's temporary folder unless a test says otherwise).
    public convenience init(server: MCPServer, version: String, verifier: any PeerVerifier = SystemPeerVerifier(),
                            limits: Limits = Limits(), parent: String? = nil, report: @escaping @Sendable (Event) -> Void = { _ in }) throws {
        try self.init(server: server, version: version, verifier: verifier, limits: limits, parent: parent, report: report,
                      onceFolderIsMade: nil)
    }

    /// `onceFolderIsMade` (tests only) is called with the folder's path once it has been made and
    /// opened, before anything else is done to it: a test moves it there.
    init(server: MCPServer, version: String, verifier: any PeerVerifier, limits: Limits, parent: String?,
         report: @escaping @Sendable (Event) -> Void, onceFolderIsMade: ((String) -> Void)?) throws {
        self.server = server
        self.version = version
        self.verifier = verifier
        self.limits = limits
        self.report = report

        guard let base = parent ?? HeadOfficeSocket.userTemporaryDirectory() else {
            throw SetupError(description: "No temporary folder for head office's socket")
        }
        // Resolved, because the relay compares the path it's given with the resolved folder.
        let resolved = HeadOfficeSocket.resolved(base) ?? base
        let template = HeadOfficeSocket.folderTemplate(parent: resolved)
        // Checked before anything is made: the folder's name is as long as its template.
        guard HeadOfficeSocket.fits(socketPath: template + "/" + HeadOfficeSocket.socketName) else {
            throw SetupError(description: "The path for head office's socket would be too long: \(template)")
        }
        place = try Place.make(in: resolved)
        directory = resolved + "/" + place.name
        socketPath = directory + "/" + HeadOfficeSocket.socketName
        onceFolderIsMade?(directory)

        do {
            listener = try Self.listen(place: place, directory: directory, socketPath: socketPath)
        } catch {
            place.remove()
            place.close()
            throw error
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: door)
        let listener = self.listener
        source.setEventHandler { [weak self] in self?.acceptWaiting() }
        source.setCancelHandler { close(listener) }
        state.withLock { $0.source = source }
        source.resume()
        log.info("Head office endpoint listening")
    }

    deinit { stop() }

    // MARK: Turns

    /// Makes `turn` the live one: its relay may now connect, once. Ends any turn that was live.
    public func begin(_ turn: Turn) {
        let previous: Connection? = state.withLock { s in
            guard !s.stopped else { return nil }
            let previous = s.current.flatMap(Self.connection(of:))
            s.current = Live(turn: turn, slot: .open)
            return previous
        }
        previous?.cut()
    }

    /// Ends the turn with this ticket, if it's the live one, closing its connection.
    public func end(_ ticket: TurnTicket) {
        let connection: Connection? = state.withLock { s in
            guard let live = s.current, live.turn.ticket == ticket else { return nil }
            s.current = nil
            return Self.connection(of: live)
        }
        connection?.cut()
    }

    /// Stops listening, closes any connection, and removes the socket and its folder. Safe to call
    /// more than once.
    public func stop() {
        let (source, connection): (DispatchSourceRead?, Connection?) = state.withLock { s in
            guard !s.stopped else { return (nil, nil) }
            s.stopped = true
            let taken = (s.source, s.current.flatMap(Self.connection(of:)))
            s.source = nil
            s.current = nil
            return taken
        }
        guard let source else { return }
        source.cancel()
        connection?.cut()
        if !place.remove() {
            log.error("Couldn't remove head office's socket folder: it isn't where it was made, or isn't empty")
        }
        place.close()
    }

    /// Whether `stop()` has been called.
    public var isStopped: Bool { state.withLock { $0.stopped } }

    private static func connection(of live: Live) -> Connection? {
        if case .taken(let connection) = live.slot { return connection }
        return nil
    }

    // MARK: Connections

    /// Accepts everything waiting (the listener doesn't block), on the door queue.
    private func acceptWaiting() {
        while true {
            let fd = accept(listener, nil, nil)
            if fd < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            guard let connection = Connection(fd: fd, idleTimeout: limits.idleTimeout) else {
                // Typically the other end had already gone (the kernel won't change a socket's
                // options then). Writing to it could raise SIGPIPE, so it isn't used at all.
                Darwin.close(fd)
                log.notice("Head office endpoint refused a connection: \(String(describing: Refusal.unusable), privacy: .public)")
                report(.refused(.unusable))
                continue
            }
            admit(connection)
        }
    }

    /// Decides on a new connection: only one that the live turn's `claude` started, running our
    /// code, gets a thread and a hearing.
    private func admit(_ connection: Connection) {
        let candidate: Result<Turn, Refusal> = state.withLock { s in
            guard let live = s.current else { return .failure(.noLiveTurn) }
            guard case .open = live.slot else { return .failure(.turnTaken) }
            return .success(live.turn)
        }
        let turn: Turn
        switch candidate {
        case .failure(let refusal): return refuse(connection, refusal)
        case .success(let t): turn = t
        }
        if let refusal = verifier.verify(socket: connection.fd, turn: turn) {
            return refuse(connection, .peer(refusal))
        }
        // The turn may have ended, or been replaced, while the peer was checked.
        let claimed: Bool = state.withLock { s in
            guard var live = s.current, live.turn.ticket == turn.ticket, case .open = live.slot else { return false }
            live.slot = .taken(connection)
            s.current = live
            return true
        }
        guard claimed else { return refuse(connection, .turnTaken) }
        let thread = Thread { [self] in serve(connection, turn: turn) }
        thread.name = "head-office endpoint"
        // The user is waiting on every call.
        thread.qualityOfService = .userInitiated
        // Parsing is recursive. `JSONValue` refuses deep nesting before it starts, so this is a
        // second line: 8 MiB, as a main thread has (reserved, not used, until it's needed).
        thread.stackSize = Self.serviceStackSize
        thread.start()
    }

    private func refuse(_ connection: Connection, _ refusal: Refusal) {
        log.notice("Head office endpoint refused a connection: \(String(describing: refusal), privacy: .public)")
        report(.refused(refusal))
        connection.close()
    }

    /// The hello, then MCP until it ends; on the connection's own thread.
    private func serve(_ connection: Connection, turn: Turn) {
        var reader = LineReader(fd: connection.fd, maxLineLength: RelayHello.maxLength)
        let event: Event
        if let line = reader.next(), let hello = RelayHello.parse(line) {
            // Compared plainly: the ticket isn't a secret (see `TurnTicket`), so there's no timing to hide.
            if hello.ticket != turn.ticket.value {
                event = .refused(.wrongTicket)
            } else if hello.version != version {
                event = .refused(.versionMismatch)
            } else {
                log.info("Head office endpoint serving a turn")
                let ending = server.converse(reader: &reader, output: connection.fd, limits: limits)
                event = connection.wasCut ? .cancelled : .finished(ending)
            }
        } else {
            event = connection.wasCut ? .cancelled : .refused(.badHello)
        }
        state.withLock { s in
            guard var live = s.current, case .taken(let held) = live.slot, held === connection else { return }
            live.slot = .spent
            s.current = live
        }
        switch event {
        case .refused(let refusal): log.notice("Head office endpoint refused a connection: \(String(describing: refusal), privacy: .public)")
        default: log.info("Head office endpoint connection ended: \(String(describing: event), privacy: .public)")
        }
        report(event)
        connection.close()
    }

    // MARK: Setting up

    /// The serving thread's stack.
    static let serviceStackSize = 8 << 20

    /// Binds and listens in the folder `place` holds. Returns the listening socket, set not to
    /// block (it's read from a dispatch source), and not to raise SIGPIPE, which the sockets it
    /// accepts inherit.
    private static func listen(place: Place, directory: String, socketPath: String) throws -> Int32 {
        func failure(_ what: String) -> SetupError {
            SetupError(description: "\(what) for head office's socket: \(String(cString: strerror(errno)))")
        }
        guard var address = HeadOfficeSocket.address(socketPath) else {
            throw SetupError(description: "The path for head office's socket is too long")
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure("Couldn't make a socket") }
        // At once: a child started from another thread meanwhile mustn't inherit it.
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var one: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            let e = failure("Couldn't set up the socket"); close(fd); throw e
        }
        // `bind` only takes a path, which could have been pointed elsewhere since the folder was
        // made: it must still lead to the folder held, and nothing be called `s` in it yet.
        guard place.isAt(directory), !place.hasSocket else {
            close(fd)
            throw SetupError(description: "The folder for head office's socket was moved or changed before it could be used")
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { let e = failure("Couldn't bind"); close(fd); throw e }
        // And it landed there: a socket of ours, in the folder held, still at that path.
        guard place.hasSocket, place.isAt(directory) else {
            close(fd)
            throw SetupError(description: "The folder for head office's socket was moved while the socket was made")
        }
        guard Darwin.listen(fd, 8) == 0 else { let e = failure("Couldn't listen"); close(fd); throw e }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        return fd
    }
}

/// The endpoint's folder, as descriptors: the temporary folder it's in, and the folder itself,
/// opened (never through a link) the moment it was made. Its mode is set, and the socket and the
/// folder removed, through these, so nothing put at the folder's path since (a link to somewhere
/// else, another folder) is ever changed or removed instead.
final class Place: Sendable {
    let parent: Int32
    let folder: Int32
    /// The folder's name in `parent`.
    let name: String
    private let closed = OSAllocatedUnfairLock(initialState: false)

    private init(parent: Int32, folder: Int32, name: String) {
        self.parent = parent
        self.folder = folder
        self.name = name
    }

    /// Makes `BinMan-<pid>-XXXXXXXX` in `parentPath` (already resolved), mode 0700, ours.
    static func make(in parentPath: String) throws -> Place {
        func failure(_ what: String) -> MCPEndpoint.SetupError {
            MCPEndpoint.SetupError(description: "\(what) for head office's socket: \(String(cString: strerror(errno)))")
        }
        let parent = open(parentPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parent >= 0 else { throw failure("Couldn't open the temporary folder") }
        let template = HeadOfficeSocket.folderPrefix + String(getpid()) + "-" + String(repeating: "X", count: HeadOfficeSocket.randomLength)
        var bytes = Array(template.utf8CString)
        guard mkdtempat_np(parent, &bytes) != nil else {
            let e = failure("Couldn't make a folder")
            Darwin.close(parent)
            throw e
        }
        let name = String(cString: bytes)
        let folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else {
            let e = failure("Couldn't open the folder it made")
            // Only if what's there now is still an empty folder (rmdir never follows a link).
            unlinkat(parent, name, AT_REMOVEDIR)
            Darwin.close(parent)
            throw e
        }
        let place = Place(parent: parent, folder: folder, name: name)
        var info = stat()
        guard fchmod(folder, 0o700) == 0, fstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o7777 == 0o700 else {
            place.remove()
            place.close()
            throw MCPEndpoint.SetupError(description: "The folder for head office's socket isn't private")
        }
        return place
    }

    /// Whether `path` leads to the folder held: the same file, reached without following a link
    /// at the end.
    func isAt(_ path: String) -> Bool {
        var held = stat(), there = stat()
        guard fstat(folder, &held) == 0, lstat(path, &there) == 0 else { return false }
        return there.st_mode & S_IFMT == S_IFDIR && there.st_dev == held.st_dev && there.st_ino == held.st_ino
    }

    /// Whether the folder held has a socket of ours called `s` in it.
    var hasSocket: Bool {
        var info = stat()
        return fstatat(folder, HeadOfficeSocket.socketName, &info, AT_SYMLINK_NOFOLLOW) == 0
            && info.st_mode & S_IFMT == S_IFSOCK && info.st_uid == getuid()
    }

    /// Removes the socket from the folder held (only a socket of ours), then the folder, by its
    /// name in the temporary folder held, only if that name is still this folder. True if the
    /// folder went.
    @discardableResult
    func remove() -> Bool {
        if hasSocket { unlinkat(folder, HeadOfficeSocket.socketName, 0) }
        var held = stat(), named = stat()
        guard fstat(folder, &held) == 0, fstatat(parent, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              named.st_mode & S_IFMT == S_IFDIR, named.st_dev == held.st_dev, named.st_ino == held.st_ino else { return false }
        return unlinkat(parent, name, AT_REMOVEDIR) == 0
    }

    /// Closes both descriptors, once.
    func close() {
        let first = closed.withLock { done -> Bool in
            defer { done = true }
            return !done
        }
        guard first else { return }
        Darwin.close(folder)
        Darwin.close(parent)
    }
}

/// One accepted socket. Only the thread serving it reads, writes and finally closes it; others may
/// only cut it short (`shutdown`, which wakes a blocked read), and both go through the lock, so a
/// descriptor number the kernel has already handed to something else is never shut down by mistake.
final class Connection: Sendable {
    let fd: Int32
    private let status = OSAllocatedUnfairLock(initialState: (open: true, cut: false))

    /// Sets the accepted socket up, or nil (and the caller closes it) if any of that can't be done.
    /// macOS refuses to change the options of a socket whose other end has already closed, so a
    /// connection that's gone by then fails here rather than being used.
    init?(fd: Int32, idleTimeout: TimeInterval) {
        self.fd = fd
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        // Inherited from the listener; if it somehow isn't, set it, and if that can't be done a
        // write could end the app with SIGPIPE (were it not ignored): refused.
        var noSigpipe: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        if getsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe, &size) != 0 || noSigpipe == 0 {
            var one: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return nil }
        }
        // Accepted sockets inherit the listener's non-blocking flag; this one blocks, with timeouts.
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == 0 else { return nil }
        let whole = max(0, idleTimeout)
        var timeout = timeval(tv_sec: Int(whole), tv_usec: Int32((whole - whole.rounded(.down)) * 1_000_000))
        if timeout.tv_sec == 0, timeout.tv_usec == 0 { timeout.tv_usec = 1 }   // zero would mean "never"
        guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else { return nil }
    }

    /// Ends the conversation from outside: the serving thread's next read sees end of input.
    func cut() {
        status.withLock { s in
            guard s.open else { return }
            s.cut = true
            shutdown(fd, SHUT_RDWR)
        }
    }

    var wasCut: Bool { status.withLock { $0.cut } }

    func close() {
        status.withLock { s in
            guard s.open else { return }
            s.open = false
            Darwin.close(fd)
        }
    }
}
