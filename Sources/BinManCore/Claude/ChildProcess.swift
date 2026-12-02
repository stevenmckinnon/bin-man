import Foundation

/// A child process in a process group of its own, so the whole tree it starts (the CLI and the
/// `BinMan --mcp` relay under it) can be stopped with one `killpg`.
///
/// From macOS 14.4 (`launch`) it's started by Foundation's `Process` with a launch requirement, so
/// the kernel won't run anything but what `trust` asks for; it's then running, and is stopped with
/// SIGSTOP straight after (it may have run a little by then) while it's looked at, then let go with
/// SIGCONT. Before that (`spawnStopped`) it's started by `posix_spawn` already suspended, from its
/// first instruction, checked, and let go; a program running as the same user could let it go
/// sooner, so that's the weaker of the two. Either way what was started is checked again,
/// arguments and all (`CLITrust.allows`), and `whileHeld` is told its pid before it's let go (head
/// office registers the turn then, so the relay it starts finds the turn waiting).
///
/// Reaping: `Process` reaps the child as soon as it exits, by itself, so from 14.4 its pid can be
/// free before `wait()` is called. `posix_spawn`'s child is only reaped by `wait()`. Neither
/// disposition of ours reaches the child: `Process` resets every signal to the default (checked:
/// SIGPIPE ignored here is SIG_DFL there), and `spawnStopped` resets SIGPIPE, SIGINT, SIGTERM and
/// SIGHUP explicitly.
///
/// A test's `claude` (`CLITrust.any`, a script) is always started the second way, suspended by the
/// kernel from its first instruction, so `whileHeld` runs before any line of the script does, on
/// every macOS: the same order the real one has.
struct ChildProcess: @unchecked Sendable {
    let pid: pid_t
    /// Our ends of its stdin, stdout and stderr. The caller closes them.
    let stdin: Int32
    let stdout: Int32
    let stderr: Int32
    /// The one Foundation started (and reaps), from macOS 14.4.
    private var process: Process? = nil

    private init(pid: pid_t, stdin: Int32, stdout: Int32, stderr: Int32, process: Process? = nil) {
        self.pid = pid
        self.stdin = stdin
        self.stdout = stdout
        self.stderr = stderr
        self.process = process
    }

    struct SpawnError: Error, CustomStringConvertible {
        let code: Int32
        var description: String { "Couldn't start the process: \(String(cString: strerror(code)))" }
    }

    /// It wasn't what it should be, and was ended.
    struct NotTrusted: Error {}

    /// `whileHeld` gets the pid once the process has passed its checks and before it runs on; it
    /// must be quick and can't stop the start.
    static func spawn(executable: String, arguments: [String], environment: [String: String],
                      directory: String, trust: CLITrust, whileHeld: (pid_t) -> Void = { _ in }) throws -> ChildProcess {
        if #available(macOS 14.4, *), trust == .anthropic {
            return try launch(executable: executable, arguments: arguments, environment: environment, directory: directory,
                              trust: trust, whileHeld: whileHeld)
        }
        return try spawnStopped(executable: executable, arguments: arguments, environment: environment, directory: directory,
                                trust: trust, whileHeld: whileHeld)
    }

    private static func pipes() throws -> (input: [Int32], output: [Int32], error: [Int32]) {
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
        return (inPipe, outPipe, errPipe)
    }

    /// The kernel does the refusing.
    @available(macOS 14.4, *)
    static func launch(executable: String, arguments: [String], environment: [String: String],
                       directory: String, trust: CLITrust, whileHeld: (pid_t) -> Void = { _ in }) throws -> ChildProcess {
        let (inPipe, outPipe, errPipe) = try pipes()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        process.standardInput = FileHandle(fileDescriptor: inPipe[0], closeOnDealloc: false)
        process.standardOutput = FileHandle(fileDescriptor: outPipe[1], closeOnDealloc: false)
        process.standardError = FileHandle(fileDescriptor: errPipe[1], closeOnDealloc: false)
        func closeOurs() { close(inPipe[1]); close(outPipe[0]); close(errPipe[0]) }
        do {
            if trust == .anthropic { process.launchRequirement = try CLITrust.launchRequirement() }
            try process.run()
        } catch {
            close(inPipe[0]); close(outPipe[1]); close(errPipe[1])
            closeOurs()
            throw error
        }
        close(inPipe[0]); close(outPipe[1]); close(errPipe[1])
        let child = ChildProcess(pid: process.processIdentifier, stdin: inPipe[1], stdout: outPipe[0], stderr: errPipe[0], process: process)
        if trust == .anthropic {
            // Held while its arguments are looked at.
            kill(child.pid, SIGSTOP)
            guard trust.allows(process: child.pid, arguments: [executable] + arguments) else {
                child.terminateGroup(signal: SIGKILL)
                process.waitUntilExit()
                closeOurs()
                throw NotTrusted()
            }
            whileHeld(child.pid)
            kill(child.pid, SIGCONT)
        } else {
            // Only reached when a test calls this directly: nothing held it.
            whileHeld(child.pid)
        }
        return child
    }

    /// Before macOS 14.4: started stopped, checked, let go.
    static func spawnStopped(executable: String, arguments: [String], environment: [String: String],
                             directory: String, trust: CLITrust, whileHeld: (pid_t) -> Void = { _ in }) throws -> ChildProcess {
        let (inPipe, outPipe, errPipe) = try pipes()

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
        guard trust.allows(process: pid, arguments: [executable] + arguments) else {
            // The group: if somebody let it go early it may have started something.
            killpg(pid, SIGKILL)
            kill(pid, SIGKILL)
            var ended: Int32 = 0
            while waitpid(pid, &ended, 0) < 0, errno == EINTR {}
            close(inPipe[1]); close(outPipe[0]); close(errPipe[0])
            throw NotTrusted()
        }
        whileHeld(pid)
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
        if let process {
            process.waitUntilExit()
            return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
        }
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
