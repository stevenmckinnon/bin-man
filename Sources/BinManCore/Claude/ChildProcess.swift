import Foundation
import os

/// A child process in a process group of its own, so the whole tree it starts (the CLI and the
/// `BinMan --mcp` relay under it) can be stopped with one `killpg`.
///
/// How it's started depends on what this Mac offers (`spawn` decides, each time):
///
/// - **On its own** (`spawnStopped` with the disclaim attribute, `Responsibility`), wherever macOS
///   has the call, on every version: `posix_spawn` starts it already suspended, from its first
///   instruction, and responsible for itself, so macOS judges what it opens as `claude`'s own doing
///   and it holds none of the access the user has given Bin Man. While it's suspended it's checked
///   (`CLITrust.allows`: Anthropic's program, arguments and all), macOS is asked who's responsible
///   for it (where it can be asked; anyone else but itself, or no answer, and it's ended and started
///   the old way), it's checked not to have run anything yet (`RunCheck`), `whileHeld` is told its
///   pid, and only then is it let go with SIGCONT.
/// - **The old way**, only where macOS refuses the attribute or won't confirm it took. From macOS
///   14.4 (`launch`) it's started by Foundation's `Process` with a launch requirement, so the kernel
///   won't run anything but Anthropic's program; it's then running, and is stopped with SIGSTOP
///   straight after (it may have run a little by then) while it's checked the same way, then let
///   go. Before 14.4 it's `spawnStopped` without the attribute, with every check above. Either way
///   it counts as Bin Man, with Bin Man's access. A start that simply fails (the file missing, not
///   executable) is an error, never a reason to try the old way: another program could cause that.
///
/// The trade on the first path, from 14.4: the kernel's launch requirement can't be given with
/// public API except through `Process`, which has no way to disclaim, so the kernel's refusal is
/// given up. That's only in exchange for the child holding none of Bin Man's access, and the app's
/// own checks stay, made while the child is suspended. A program running as the user that swaps the
/// file between it being found and started gets a process that's suspended, fails the check, and is
/// killed, never having held anything of Bin Man's. One that lets it go early (any process of the
/// user's can send SIGCONT) gets its program running as itself, not as Bin Man; it could then put
/// Anthropic's program in its place under the same pid, which would pass `CLITrust.allows`. That's
/// what `RunCheck` is for: an untouched suspended process has made no system calls, and exec keeps
/// the counts, so one that has run anything at all is refused and killed with its group. Where this
/// Mac doesn't let that be told (calibrated once, `RunCheck.live`), the check is skipped and the
/// log says so.
///
/// Reaping: `Process` reaps the child as soon as it exits, by itself, so from 14.4 on the old way
/// its pid can be free before `wait()` is called. `posix_spawn`'s child is only reaped by `wait()`.
/// Neither disposition of ours reaches the child: `Process` resets every signal to the default
/// (checked: SIGPIPE ignored here is SIG_DFL there), and `spawnStopped` does the same.
///
/// A test's `claude` (`CLITrust.any`, a script) is always started by `spawnStopped`, suspended by the
/// kernel from its first instruction, so `whileHeld` runs before any line of the script does, on
/// every macOS: the same order the real one has.
struct ChildProcess: @unchecked Sendable {
    let pid: pid_t
    /// Our ends of its stdin, stdout and stderr. The caller closes them.
    let stdin: Int32
    let stdout: Int32
    let stderr: Int32
    /// Whether it holds any of Bin Man's access, as it was actually started.
    fileprivate(set) var isolation: HeadOfficeIsolation
    /// Whether it was seen not to have run anything before it was checked. False where it was
    /// already running (`launch`) or this Mac can't tell (`RunCheck`).
    let checkedUnrun: Bool
    /// The one Foundation started (and reaps), from macOS 14.4, the old way.
    private var process: Process? = nil

    private init(pid: pid_t, stdin: Int32, stdout: Int32, stderr: Int32, isolation: HeadOfficeIsolation,
                 checkedUnrun: Bool, process: Process? = nil) {
        self.pid = pid
        self.stdin = stdin
        self.stdout = stdout
        self.stderr = stderr
        self.isolation = isolation
        self.checkedUnrun = checkedUnrun
        self.process = process
    }

    struct SpawnError: Error, CustomStringConvertible {
        let code: Int32
        var description: String { "Couldn't start the process: \(String(cString: strerror(code)))" }
    }

    /// It wasn't what it should be, or had run before it was checked, and was ended.
    struct NotTrusted: Error {}

    /// It couldn't be started on its own; nothing of it ran. `spawn` starts it the old way instead.
    /// Only for what another program can't bring about: the call refusing, macOS not confirming.
    struct NotDisclaimed: Error {
        let reason: HeadOfficeIsolation.Reason
    }

    /// `whileHeld` gets the pid once the process has passed its checks and before it runs on; it
    /// must be quick and can't stop the start. It's called once, for the process that goes on to run.
    static func spawn(executable: String, arguments: [String], environment: [String: String],
                      directory: String, trust: CLITrust, responsibility: Responsibility = .live,
                      runCheck: RunCheck = .live, whileHeld: (pid_t) -> Void = { _ in }) throws -> ChildProcess {
        var reason = HeadOfficeIsolation.Reason.unavailable
        if responsibility.setDisclaim != nil {
            do {
                return try spawnStopped(executable: executable, arguments: arguments, environment: environment,
                                        directory: directory, trust: trust, disclaim: responsibility, runCheck: runCheck,
                                        whileHeld: whileHeld)
            } catch let fallback as NotDisclaimed {
                reason = fallback.reason
            }
        }
        var child: ChildProcess
        if #available(macOS 14.4, *), trust == .anthropic {
            child = try launch(executable: executable, arguments: arguments, environment: environment, directory: directory,
                               trust: trust, whileHeld: whileHeld)
        } else {
            child = try spawnStopped(executable: executable, arguments: arguments, environment: environment, directory: directory,
                                     trust: trust, runCheck: runCheck, whileHeld: whileHeld)
        }
        child.isolation = .withBinMansAccess(reason)
        return child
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
        let child = ChildProcess(pid: process.processIdentifier, stdin: inPipe[1], stdout: outPipe[0], stderr: errPipe[0],
                                 isolation: .withBinMansAccess(.unavailable), checkedUnrun: false, process: process)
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

    /// How every suspended start here is set up: its own process group (pgid = its pid), every
    /// other descriptor closed in the child, every signal back to the default and an empty mask
    /// whatever we have, as `Process` does; and started stopped, only let go once it's been checked.
    fileprivate static func suspendedStart(_ attributes: inout posix_spawnattr_t?) {
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_START_SUSPENDED | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                    | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t(), empty = sigset_t()
        sigfillset(&defaults)
        sigemptyset(&empty)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &empty)
    }

    /// Started stopped, checked, let go: before macOS 14.4 the old way, and on every version when
    /// `disclaim` is given, which starts it responsible for itself. Given `disclaim`, the call
    /// refusing or macOS not confirming the child is responsible for itself is `NotDisclaimed`,
    /// thrown with nothing of it left running and before `whileHeld` is called. A start that fails
    /// is `SpawnError` either way; one that isn't what it should be, or has run before it's let go,
    /// is `NotTrusted`.
    static func spawnStopped(executable: String, arguments: [String], environment: [String: String],
                             directory: String, trust: CLITrust, disclaim: Responsibility? = nil,
                             runCheck: RunCheck = .live, whileHeld: (pid_t) -> Void = { _ in }) throws -> ChildProcess {
        let (inPipe, outPipe, errPipe) = try pipes()
        func closeTheirs() { close(inPipe[0]); close(outPipe[1]); close(errPipe[1]) }
        func closeOurs() { close(inPipe[1]); close(outPipe[0]); close(errPipe[0]) }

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
        suspendedStart(&attributes)
        // Responsible for itself, not counted as us.
        let disclaiming = disclaim?.setDisclaim
        if let disclaiming {
            let result = disclaiming(&attributes)
            guard result == 0 else {
                closeTheirs()
                closeOurs()
                throw NotDisclaimed(reason: .refused(result))
            }
        }

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        closeTheirs()
        guard status == 0 else {
            // Never a reason to start it the old way: a program that can make the file come and
            // go could otherwise choose which way `claude` is started.
            closeOurs()
            throw SpawnError(code: status)
        }
        // Ends it, and anything it started if somebody let it go early, and reaps it.
        func end() {
            killpg(pid, SIGKILL)
            kill(pid, SIGKILL)
            var ended: Int32 = 0
            while waitpid(pid, &ended, 0) < 0, errno == EINTR {}
            closeOurs()
        }
        guard trust.allows(process: pid, arguments: [executable] + arguments) else {
            end()
            throw NotTrusted()
        }
        // Where macOS can say who it holds responsible, it must be the child itself; an answer of
        // -1 (it couldn't say) isn't that. (0, or no way to ask at all: setting the attribute and
        // the start succeeding are what we go by.)
        if disclaiming != nil, let ask = disclaim?.responsiblePID {
            let responsible = ask(pid)
            if responsible < 0 || (responsible > 0 && responsible != pid) {
                end()
                throw NotDisclaimed(reason: .notConfirmed(responsible))
            }
        }
        // Last, so whatever it is now has been checked above: it must not have run anything. One
        // let go early could have put Anthropic's program in its own place, under the same pid,
        // after handing our pipes to something it started.
        let unrun = runCheck.isAvailable()
        if unrun {
            guard runCheck.hasNotRun(pid) else {
                end()
                throw NotTrusted()
            }
        }
        whileHeld(pid)
        kill(pid, SIGCONT)
        return ChildProcess(pid: pid, stdin: inPipe[1], stdout: outPipe[0], stderr: errPipe[0],
                            isolation: disclaiming != nil ? .onItsOwn : .withBinMansAccess(.unavailable), checkedUnrun: unrun)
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

/// Whether a suspended process has run anything yet, from its system-call counts
/// (`proc_pidinfo(PROC_PIDTASKINFO)`). One started suspended and left alone has made none, and
/// exec keeps the counts, so a process that was let go early and then put another program in its
/// own place still shows what it did. Measured on macOS 27.2 only, so `live` first checks, once per
/// process, that an untouched suspended start of a system program reads 0 and 0 here; if it
/// doesn't, or can't be read, the check is skipped (and the log says so once), rather than turning
/// every start away.
struct RunCheck: Sendable {
    /// Unix and Mach system calls the process has made so far. Nil when macOS won't say.
    var counters: @Sendable (pid_t) -> (unix: Int32, mach: Int32)?
    /// Whether the counts can be trusted on this Mac. False: the check is skipped.
    var isAvailable: @Sendable () -> Bool

    /// True only when it can be read and is 0 and 0.
    func hasNotRun(_ pid: pid_t) -> Bool {
        guard let counts = counters(pid) else { return false }
        return counts.unix == 0 && counts.mach == 0
    }

    static let live = RunCheck(counters: { systemCalls(of: $0) }, isAvailable: { calibrated })

    /// A Mac where it can't be told (tests).
    static let unavailable = RunCheck(counters: { _ in nil }, isAvailable: { false })

    static func systemCalls(of pid: pid_t) -> (unix: Int32, mach: Int32)? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return (info.pti_syscalls_unix, info.pti_syscalls_mach)
    }

    /// Worked out the first time it's needed, then kept (a `static let` is set once, safely
    /// across threads).
    private static let calibrated: Bool = {
        let works = calibrate(counters: systemCalls)
        if !works {
            Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "head-office")
                .notice("This Mac doesn't show whether a process started paused has run anything, so claude isn't checked for that before it's let go")
        }
        return works
    }()

    /// Starts `/usr/bin/true` suspended, the way `claude` is (on its own where this Mac can), reads
    /// its counts, then kills and reaps it: it never runs. True when they read 0 and 0.
    static func calibrate(counters: (pid_t) -> (unix: Int32, mach: Int32)?,
                          responsibility: Responsibility = .live) -> Bool {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        ChildProcess.suspendedStart(&attributes)
        if let disclaim = responsibility.setDisclaim { _ = disclaim(&attributes) }
        let program = "/usr/bin/true"
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup(program), nil]
        let envp: [UnsafeMutablePointer<CChar>?] = [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, program, nil, &attributes, argv, envp) == 0 else { return false }
        let counts = counters(pid)
        killpg(pid, SIGKILL)
        kill(pid, SIGKILL)
        var ended: Int32 = 0
        while waitpid(pid, &ended, 0) < 0, errno == EINTR {}
        guard let counts else { return false }
        return counts.unix == 0 && counts.mach == 0
    }
}
