import Darwin
import Foundation
import os

/// Where a head-office turn's tool calls are answered, as `ClaudeSession` sees it: a socket for the
/// relay to connect to, and the turn registered and ended around each `claude` run. The app's is
/// `HeadOfficeEndpoint`; tests pass their own.
public protocol TurnEndpoint: Sendable {
    /// The socket path the relay is to connect to, setting the endpoint up first if it isn't yet.
    /// Throws, with the reason for the log, when it can't be: that turn then fails, and nothing
    /// else is tried instead.
    func prepare() throws -> String
    /// The turn whose relay may now connect (see `MCPEndpoint.begin`).
    func begin(_ turn: MCPEndpoint.Turn)
    /// The turn is over, however it ended. Harmless for a ticket that isn't live.
    func end(_ ticket: TurnTicket)
}

extension MCPEndpoint: TurnEndpoint {
    public func prepare() throws -> String {
        guard !isStopped else { throw SetupError(description: "Head office's endpoint has been stopped") }
        return socketPath
    }
}

/// The app's one endpoint, made the first time head office is asked something and kept until the
/// app quits (`stop`). Made then, not at launch, so a Bin Man nobody chats to never listens on a
/// socket at all, and a second copy that's about to hand over to the first never makes one.
///
/// If making it fails (no temporary folder, a path too long for a socket), that turn fails and the
/// next one tries again. Once stopped it stays stopped: a turn after that fails.
public final class HeadOfficeEndpoint: TurnEndpoint {
    private let make: @Sendable () throws -> MCPEndpoint
    private let state = OSAllocatedUnfairLock<(endpoint: MCPEndpoint?, stopped: Bool)>(initialState: (nil, false))

    public init(make: @escaping @Sendable () throws -> MCPEndpoint) {
        self.make = make
    }

    /// Answered from this process: its home folder, records and preferences (`ToolEnvironment.live`),
    /// so an isolated development copy answers from its own folders. Relays must be this app's own
    /// code, started by the turn's `claude`, and say `version`.
    public static func live(version: String = AppVersion.current, verifier: any PeerVerifier = SystemPeerVerifier()) -> HeadOfficeEndpoint {
        HeadOfficeEndpoint {
            let server = MCPServer(tools: MCPTools(environment: .live()), version: version)
            return try MCPEndpoint(server: server, version: version, verifier: verifier)
        }
    }

    public func prepare() throws -> String {
        let (existing, stopped) = state.withLock { ($0.endpoint, $0.stopped) }
        if stopped { throw MCPEndpoint.SetupError(description: "Head office's endpoint has been stopped") }
        if let existing { return try existing.prepare() }
        // Made outside the lock (it makes a folder and reads the disk), then kept if nothing beat it to it.
        let fresh = try make()
        let (kept, spare): (MCPEndpoint?, MCPEndpoint?) = state.withLock { s in
            if s.stopped { return (nil, fresh) }
            if let existing = s.endpoint { return (existing, fresh) }
            s.endpoint = fresh
            return (fresh, nil)
        }
        spare?.stop()
        guard let kept else { throw MCPEndpoint.SetupError(description: "Head office's endpoint has been stopped") }
        return try kept.prepare()
    }

    public func begin(_ turn: MCPEndpoint.Turn) {
        state.withLock { $0.endpoint }?.begin(turn)
    }

    public func end(_ ticket: TurnTicket) {
        state.withLock { $0.endpoint }?.end(ticket)
    }

    /// For quitting: closes everything, removes the socket and its folder, and makes no more.
    public func stop() {
        let endpoint: MCPEndpoint? = state.withLock { s in
            s.stopped = true
            defer { s.endpoint = nil }
            return s.endpoint
        }
        endpoint?.stop()
    }

    /// The endpoint's folder, once there is one (the UI smoke run checks it's gone after quitting).
    public var folder: String? { state.withLock { $0.endpoint?.directory } }
}

// MARK: Leftovers

extension MCPEndpoint {
    /// Removes endpoint folders left behind in `parent` (the user's temporary folder unless a test
    /// says otherwise) by Bin Mans that have since ended without stopping theirs, which is what a
    /// crash does. Returns the names it removed.
    ///
    /// Careful about what counts: only a folder named exactly as an endpoint names its folder, that
    /// is a real folder (never a link, and never followed), ours, mode 0700, holding nothing but a
    /// socket of ours called `s`; whose pid in its name isn't running; and whose socket refuses a
    /// connection (nobody is listening). Anything else is left alone, including a folder of a copy
    /// that's still running or one that's half made.
    @discardableResult
    public static func sweepLeftovers(in parent: String? = nil,
                                      isRunning: (pid_t) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> [String] {
        guard let base = parent ?? HeadOfficeSocket.userTemporaryDirectory(),
              let resolved = HeadOfficeSocket.resolved(base) else { return [] }
        let parentFD = open(resolved, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parentFD >= 0 else { return [] }
        defer { close(parentFD) }
        var removed: [String] = []
        for name in names(in: parentFD) {
            guard let pid = HeadOfficeSocket.pid(inFolderName: name), pid != getpid(), !isRunning(pid) else { continue }
            if removeLeftover(name, in: parentFD, socketPath: resolved + "/" + name + "/" + HeadOfficeSocket.socketName) {
                removed.append(name)
            }
        }
        if !removed.isEmpty {
            Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "endpoint")
                .notice("Removed \(removed.count) head-office socket folder(s) left by copies that had ended")
        }
        return removed
    }

    private static func removeLeftover(_ name: String, in parentFD: Int32, socketPath: String) -> Bool {
        var info = stat()
        guard fstatat(parentFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o7777 == 0o700 else { return false }
        let folderFD = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folderFD >= 0 else { return false }
        defer { close(folderFD) }
        // The folder opened is the one looked at, not something put in its place since.
        var opened = stat()
        guard fstat(folderFD, &opened) == 0, opened.st_dev == info.st_dev, opened.st_ino == info.st_ino else { return false }
        guard names(in: folderFD) == [HeadOfficeSocket.socketName] else { return false }
        var socketInfo = stat()
        guard fstatat(folderFD, HeadOfficeSocket.socketName, &socketInfo, AT_SYMLINK_NOFOLLOW) == 0,
              socketInfo.st_mode & S_IFMT == S_IFSOCK, socketInfo.st_uid == getuid() else { return false }
        // Nobody listening: the connection is refused. Anything else (it connects, or some other
        // error) and it stays.
        switch HeadOfficeSocket.connect(socketPath) {
        case .success(let fd):
            close(fd)
            return false
        case .failure(let error):
            guard error.code == ECONNREFUSED else { return false }
        }
        guard unlinkat(folderFD, HeadOfficeSocket.socketName, 0) == 0 else { return false }
        return unlinkat(parentFD, name, AT_REMOVEDIR) == 0
    }

    /// The names in an open folder, `.` and `..` left out. Read through a copy of the descriptor,
    /// which the listing closes.
    private static func names(in folderFD: Int32) -> [String] {
        let copy = dup(folderFD)
        guard copy >= 0, let stream = fdopendir(copy) else {
            if copy >= 0 { close(copy) }
            return []
        }
        defer { closedir(stream) }
        rewinddir(stream)
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if name != ".", name != ".." { names.append(name) }
        }
        return names
    }
}
