import Foundation

/// A child process started with `posix_spawn` in a process group of its own, so the whole tree it
/// starts (the CLI and the `BinMan --mcp` server under it) can be stopped with one `killpg`.
/// Foundation's `Process` can't put a child in its own group.
struct ChildProcess: Sendable {
    let pid: pid_t
    /// Our ends of its stdin, stdout and stderr. The caller closes them.
    let stdin: Int32
    let stdout: Int32
    let stderr: Int32

    struct SpawnError: Error, CustomStringConvertible {
        let code: Int32
        var description: String { "Couldn't start the process: \(String(cString: strerror(code)))" }
    }

    /// It was started, wasn't what it should be, and was ended before any of it ran.
    struct NotTrusted: Error {}

    /// `trust` is asked about the process once it exists and before it runs.
    static func spawn(executable: String, arguments: [String], environment: [String: String],
                      directory: String, trust: CLITrust) throws -> ChildProcess {
        var inPipe: [Int32] = [-1, -1], outPipe: [Int32] = [-1, -1], errPipe: [Int32] = [-1, -1]
        guard pipe(&inPipe) == 0 else { throw SpawnError(code: errno) }
        guard pipe(&outPipe) == 0 else { close(inPipe[0]); close(inPipe[1]); throw SpawnError(code: errno) }
        guard pipe(&errPipe) == 0 else {
            [inPipe[0], inPipe[1], outPipe[0], outPipe[1]].forEach { close($0) }
            throw SpawnError(code: errno)
        }
        // Our ends never leak into other children; writing to a child that died must not SIGPIPE us.
        for fd in [inPipe[1], outPipe[0], errPipe[0]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        _ = fcntl(inPipe[1], F_SETNOSIGPIPE, 1)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, inPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addchdir_np(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Own process group (pgid = its pid); every other descriptor closed in the child; default
        // signal handling and an empty mask whatever we have.
        // Started stopped, and only let go once it's been checked.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_START_SUSPENDED | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                    | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t(), empty = sigset_t()
        sigemptyset(&empty)
        sigemptyset(&defaults)
        for sig in [SIGPIPE, SIGINT, SIGTERM, SIGHUP] { sigaddset(&defaults, sig) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &empty)

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        close(inPipe[0]); close(outPipe[1]); close(errPipe[1])
        guard status == 0 else {
            close(inPipe[1]); close(outPipe[0]); close(errPipe[0])
            throw SpawnError(code: status)
        }
        guard trust.allows(process: pid) else {
            kill(pid, SIGKILL)
            var ended: Int32 = 0
            while waitpid(pid, &ended, 0) < 0, errno == EINTR {}
            close(inPipe[1]); close(outPipe[0]); close(errPipe[0])
            throw NotTrusted()
        }
        kill(pid, SIGCONT)
        return ChildProcess(pid: pid, stdin: inPipe[1], stdout: outPipe[0], stderr: errPipe[0])
    }

    /// Signals everything in the child's process group (the child and whatever it started that
    /// didn't leave the group).
    func terminateGroup(signal: Int32 = SIGTERM) {
        if killpg(pid, signal) != 0 { kill(pid, signal) }
    }

    /// Waits for the child to exit. Returns its exit status, or 128 + signal if a signal ended it.
    func wait() -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { return -1 }
        }
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }

    /// Writes everything, then closes. Errors (the child already gone) are ignored.
    static func writeAndClose(_ data: Data, to fd: Int32) {
        MCPServer.writeAll(data, to: fd)
        close(fd)
    }

    /// Reads until end of input, then closes.
    static func readAll(_ fd: Int32, limit: Int = 4 * 1024 * 1024) -> Data {
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0, errno == EINTR { continue }
            if n <= 0 { break }
            if out.count < limit { out.append(contentsOf: chunk[0..<n]) }
        }
        close(fd)
        return out
    }
}
