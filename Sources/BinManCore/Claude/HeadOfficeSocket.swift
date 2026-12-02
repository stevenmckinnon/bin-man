import Darwin

/// Where head office's socket lives, and how it's named: the one place the app's endpoint (which
/// makes it), the relay (which connects to it) and the launch-time tidy-up (which removes ones that
/// crashed instances left behind) all agree on.
///
/// `<the user's temporary folder>/BinMan-<pid>-XXXXXXXX/s`: a folder of its own for each endpoint,
/// made by `mkdtemp` with mode 0700, named with the pid of the app that made it (so a leftover can
/// be told from a live one), holding nothing but the socket, called `s` to keep the whole path
/// inside a socket's 104-byte limit.
///
/// Only Darwin calls here, on purpose: the relay uses this, and the relay must have nothing to do
/// with the app's records, preferences or paths.
public enum HeadOfficeSocket {
    static let folderPrefix = "BinMan-"
    static let socketName = "s"
    /// What `mkdtemp` fills in at the end of the folder's name.
    static let randomLength = 8

    /// `sizeof(sun_path)`, the most a socket's path can be, its terminating zero included.
    static let pathCapacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

    static func fits(socketPath: String) -> Bool {
        socketPath.utf8.count < pathCapacity
    }

    /// The per-user temporary folder from the system (`confstr(_CS_DARWIN_USER_TEMP_DIR)`, under
    /// `/var/folders`), not from `TMPDIR`, which whoever starts the program chooses.
    static func userTemporaryDirectory() -> String? {
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, size) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// A path with every link in it followed (`/var` is a link to `/private/var`), or nil if it
    /// doesn't exist.
    static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// The `mkdtemp` template for an endpoint made by `pid` inside `parent` (already resolved).
    static func folderTemplate(parent: String, pid: pid_t = getpid()) -> String {
        parent + "/" + folderPrefix + String(pid) + "-" + String(repeating: "X", count: randomLength)
    }

    /// The pid in a folder name of exactly our shape, `BinMan-<pid>-<8 letters or digits>`, or nil
    /// for any other name.
    static func pid(inFolderName name: String) -> pid_t? {
        guard name.hasPrefix(folderPrefix) else { return nil }
        let rest = name.dropFirst(folderPrefix.count)
        guard let dash = rest.firstIndex(of: "-") else { return nil }
        let digits = rest[rest.startIndex..<dash]
        let random = rest[rest.index(after: dash)...]
        guard !digits.isEmpty, digits.count <= 10, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              random.count == randomLength, random.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let pid = Int32(digits), pid > 0 else { return nil }
        return pid
    }

    /// The pid in the folder name of a socket path, or nil if it isn't of our shape. Only the
    /// spelling: `isSocketPath` says whether it's in the right place.
    static func pid(inSocketPath path: String) -> pid_t? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[parts.count - 1] == socketName else { return nil }
        return pid(inFolderName: String(parts[parts.count - 2]))
    }

    /// Whether `path` is exactly `<temporaryFolder>/BinMan-<pid>-XXXXXXXX/s`, with the temporary
    /// folder resolved: no other folder, no `..`, no extra slashes, nothing longer than a socket's
    /// path can be. Only the spelling; `checkOnDisk` looks at what's there.
    static func isSocketPath(_ path: String, temporaryFolder: String) -> Bool {
        guard fits(socketPath: path), let base = resolved(temporaryFolder) else { return false }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(prefix) else { return false }
        let parts = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && pid(inFolderName: String(parts[0])) != nil && parts[1] == socketName
    }

    /// Whether what's at `path` looks like an endpoint's: the folder a real folder (not a link),
    /// ours, mode 0700, and the socket a socket, ours. Not a proof of who's listening (the relay
    /// asks the kernel that once connected), just a refusal of anything plainly something else.
    static func checkOnDisk(socketPath path: String) -> Bool {
        guard let slash = path.lastIndex(of: "/") else { return false }
        let folder = String(path[path.startIndex..<slash])
        var info = stat()
        guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              info.st_mode & 0o7777 == 0o700 else { return false }
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid() else { return false }
        return true
    }

    /// The `sockaddr_un` for `path`, or nil if it's too long.
    static func address(_ path: String) -> sockaddr_un? {
        let bytes = Array(path.utf8)
        guard bytes.count < pathCapacity else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    /// Connects a new stream socket to `path`. Returns the socket, or the errno that stopped it.
    static func connect(_ path: String) -> Result<Int32, Errno> {
        guard var address = address(path) else { return .failure(Errno(ENAMETOOLONG)) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(Errno(errno)) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else {
            let code = errno
            close(fd)
            return .failure(Errno(code))
        }
        return .success(fd)
    }

    /// An errno, as an error.
    public struct Errno: Error, Equatable, CustomStringConvertible {
        public let code: Int32
        init(_ code: Int32) { self.code = code }
        public var description: String { String(cString: strerror(code)) }
    }
}
