import Darwin
import Foundation
import os
import Testing
@testable import BinManCore

/// `claude` started on its own (`Responsibility`, `ChildProcess.spawn`): the attribute is asked for
/// where the call exists, anything short of it falls back to the old way with the reason said, the
/// checks still come before the child runs, and a real child of this process started that way is
/// responsible for itself. Children here are system tools and `/bin/sh` scripts in a temp folder.
@Suite(.serialized) struct DisclaimTests {
    let dir: TempDir
    let env = ["PATH": "/usr/bin:/bin"]

    init() throws {
        dir = try TempDir()
    }

    /// Every call the stand-in got: the spawn flags on the attributes it was handed.
    final class Calls: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: [Int16]())
        var flags: [Int16] { state.withLock { $0 } }
        func add(_ flags: Int16) { state.withLock { $0.append(flags) } }
    }

    /// A stand-in for the call that says yes (and records what it was given) but doesn't set
    /// anything, with no way to ask macOS who's responsible.
    static func saysYes(_ calls: Calls? = nil, result: Int32 = 0,
                        responsible: (@Sendable (pid_t) -> pid_t)? = nil) -> Responsibility {
        Responsibility(setDisclaim: { attributes in
            var flags: Int16 = 0
            posix_spawnattr_getflags(attributes, &flags)
            calls?.add(flags)
            return result
        }, responsiblePID: responsible)
    }

    func run(_ child: ChildProcess) -> (output: String, status: Int32) {
        close(child.stdin)
        close(child.stderr)
        let output = String(decoding: ChildProcess.readAll(child.stdout), as: UTF8.self)
        return (output, child.wait())
    }

    @Test(.timeLimit(.minutes(1))) func theAttributeIsAskedForWhereTheCallExists() throws {
        let calls = Calls()
        var held: [pid_t] = []
        let child = try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env,
                                           directory: dir.url.path, trust: .any, responsibility: Self.saysYes(calls)) { held.append($0) }
        #expect(run(child) == ("hello\n", 0))
        // Once, on the attributes of a start that's suspended, in a group of its own.
        #expect(calls.flags.count == 1)
        let flags = calls.flags.first ?? 0
        #expect(flags & Int16(POSIX_SPAWN_START_SUSPENDED) != 0 && flags & Int16(POSIX_SPAWN_SETPGROUP) != 0)
        #expect(held == [child.pid])
        #expect(child.isolation == .onItsOwn)
    }

    @Test(.timeLimit(.minutes(1))) func withoutTheCallItsStartedTheOldWayAndSaysSo() throws {
        let missing = try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env,
                                             directory: dir.url.path, trust: .any, responsibility: .unavailable)
        #expect(run(missing) == ("hello\n", 0))
        #expect(missing.isolation == .withBinMansAccess(.unavailable))

        let calls = Calls()
        let refused = try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env,
                                             directory: dir.url.path, trust: .any, responsibility: Self.saysYes(calls, result: EINVAL))
        #expect(run(refused) == ("hello\n", 0))
        #expect(calls.flags.count == 1)
        #expect(refused.isolation == .withBinMansAccess(.refused(EINVAL)))
        #expect(HeadOfficeIsolation.expected(.unavailable) == .withBinMansAccess(.unavailable))
        #expect(HeadOfficeIsolation.expected(Self.saysYes()) == .onItsOwn)
    }

    /// macOS names somebody else responsible: that child is ended before it's run a line, and the
    /// old way starts the one that runs. `whileHeld` hears only of that one.
    @Test(.timeLimit(.minutes(1))) func aChildMacOSWontConfirmIsEndedUnrunAndStartedTheOldWay() throws {
        let note = dir.path("runs").path
        let script = dir.path("count")
        try Data("#!/bin/sh\necho ran >> '\(note)'\necho hello\n".utf8).write(to: script)
        chmod(script.path, 0o755)
        let other = getpid()
        var held: [pid_t] = []
        let child = try ChildProcess.spawn(executable: script.path, arguments: [], environment: env, directory: dir.url.path,
                                           trust: .any, responsibility: Self.saysYes(responsible: { _ in other })) { held.append($0) }
        #expect(run(child) == ("hello\n", 0))
        #expect(child.isolation == .withBinMansAccess(.notConfirmed(other)))
        #expect(try String(contentsOfFile: note, encoding: .utf8) == "ran\n")   // once: the first never ran
        #expect(held == [child.pid])
        // -1, macOS couldn't say: not confirmed, so the same.
        held = []
        let couldntSay = try ChildProcess.spawn(executable: script.path, arguments: [], environment: env, directory: dir.url.path,
                                                trust: .any, responsibility: Self.saysYes(responsible: { _ in -1 })) { held.append($0) }
        #expect(run(couldntSay) == ("hello\n", 0))
        #expect(couldntSay.isolation == .withBinMansAccess(.notConfirmed(-1)))
        #expect(try String(contentsOfFile: note, encoding: .utf8) == "ran\nran\n")
        #expect(held == [couldntSay.pid])
        // A child macOS gives 0 for is taken at its word.
        let unsure = try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env, directory: dir.url.path,
                                            trust: .any, responsibility: Self.saysYes(responsible: { _ in 0 }))
        #expect(run(unsure) == ("hello\n", 0))
        #expect(unsure.isolation == .onItsOwn)
    }

    /// On its own, a program that isn't Anthropic's is checked while it's suspended and killed
    /// unrun, and never started again the old way.
    @Test(.timeLimit(.minutes(1))) func onItsOwnAnImpostorIsKilledBeforeItRuns() throws {
        let note = dir.path("ran").path
        try Data("#!/bin/sh\ntouch '\(note)'\n".utf8).write(to: dir.path("sh"))
        chmod(dir.path("sh").path, 0o755)
        for responsibility in [Self.saysYes(), Responsibility.live] where responsibility.setDisclaim != nil {
            for (program, arguments) in [("/usr/bin/touch", [note]), (dir.path("sh").path, [])] {
                var held = false
                #expect(throws: ChildProcess.NotTrusted.self) {
                    try ChildProcess.spawn(executable: program, arguments: arguments, environment: env, directory: dir.url.path,
                                           trust: .anthropic, responsibility: responsibility) { _ in held = true }
                }
                #expect(!held)
                #expect(!dir.exists("ran"), "\(program)")
            }
        }
    }

    /// A start that fails on its own (anything another program could bring about, such as the file
    /// coming and going) is an error, and isn't tried again the old way.
    @Test(.timeLimit(.minutes(1))) func aStartThatFailsIsntTriedAgainTheOldWay() throws {
        // Missing.
        let calls = Calls()
        #expect(throws: ChildProcess.SpawnError.self) {
            try ChildProcess.spawn(executable: dir.path("nothing").path, arguments: [], environment: env, directory: dir.url.path,
                                   trust: .any, responsibility: Self.saysYes(calls))
        }
        #expect(calls.flags.count == 1)
        // A start that would work the old way but fails this way (the stand-in asks for a process
        // group that doesn't exist, so `posix_spawn` refuses): an error, not a second start.
        var group: pid_t = 0
        for candidate in stride(from: pid_t(99_991), to: 50_000, by: -7) where kill(candidate, 0) != 0 && killpg(candidate, 0) != 0 {
            group = candidate
            break
        }
        try #require(group > 0)
        let failing = Responsibility(setDisclaim: { [group] attributes in posix_spawnattr_setpgroup(attributes, group) },
                                     responsiblePID: nil)
        var held = false
        #expect(throws: ChildProcess.SpawnError.self) {
            try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env, directory: dir.url.path,
                                   trust: .any, responsibility: failing) { _ in held = true }
        }
        #expect(!held)
    }

    // MARK: Run before it was checked

    /// A run check that lets the child go for a moment (as another program of the user's could),
    /// stops it again, then reads the real counts. Records the pid it saw.
    static func letGoEarly(_ seen: OSAllocatedUnfairLock<pid_t>) -> RunCheck {
        RunCheck(counters: { pid in
            seen.withLock { $0 = pid }
            kill(pid, SIGCONT)
            usleep(100_000)
            kill(pid, SIGSTOP)
            return RunCheck.systemCalls(of: pid)
        }, isAvailable: { true })
    }

    /// One that has run anything before it's let go is refused and ended, on its own or the old
    /// way, and `whileHeld` never hears of it.
    @Test(.timeLimit(.minutes(1))) func aChildThatRanBeforeItWasCheckedIsRefused() throws {
        for responsibility in [Self.saysYes(), Responsibility.unavailable] {
            let seen = OSAllocatedUnfairLock<pid_t>(initialState: 0)
            var held = false
            #expect(throws: ChildProcess.NotTrusted.self) {
                try ChildProcess.spawn(executable: "/bin/sleep", arguments: ["30"], environment: env, directory: dir.url.path,
                                       trust: .any, responsibility: responsibility, runCheck: Self.letGoEarly(seen)) { _ in held = true }
            }
            #expect(!held)
            // Killed and reaped: there's no such process now.
            let pid = seen.withLock { $0 }
            #expect(pid > 0 && kill(pid, 0) != 0 && errno == ESRCH)
        }
        // Counts that can't be read, where they should be readable: refused too.
        let unreadable = RunCheck(counters: { _ in nil }, isAvailable: { true })
        #expect(throws: ChildProcess.NotTrusted.self) {
            try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env, directory: dir.url.path,
                                   trust: .any, responsibility: Self.saysYes(), runCheck: unreadable)
        }
        // Untouched, the real counts are 0 and 0 on a Mac where the check is made at all.
        if RunCheck.live.isAvailable() {
            let child = try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env,
                                               directory: dir.url.path, trust: .any, responsibility: Self.saysYes())
            #expect(run(child) == ("hello\n", 0))
            #expect(child.checkedUnrun)
        }
    }

    /// Where this Mac can't tell (an untouched suspended start doesn't read 0 and 0), the check is
    /// skipped rather than turning everything away, and the child says it wasn't made.
    @Test(.timeLimit(.minutes(1))) func whereThisMacCantTellTheCheckIsSkipped() throws {
        let busy = RunCheck(counters: { _ in (unix: 7, mach: 7) }, isAvailable: { false })
        let child = try ChildProcess.spawn(executable: "/bin/sh", arguments: ["-c", "echo hello"], environment: env,
                                           directory: dir.url.path, trust: .any, responsibility: Self.saysYes(), runCheck: busy)
        #expect(run(child) == ("hello\n", 0))
        #expect(!child.checkedUnrun)
        #expect(child.isolation == .onItsOwn)

        // Calibration: a system program started suspended, read, then killed and reaped.
        let seen = OSAllocatedUnfairLock<[pid_t]>(initialState: [])
        func counting(_ counts: (unix: Int32, mach: Int32)?) -> (pid_t) -> (unix: Int32, mach: Int32)? {
            { pid in seen.withLock { $0.append(pid) }; return counts }
        }
        #expect(!RunCheck.calibrate(counters: counting((unix: 1, mach: 0))))
        #expect(!RunCheck.calibrate(counters: counting((unix: 0, mach: 1))))
        #expect(!RunCheck.calibrate(counters: counting(nil)))
        #expect(RunCheck.calibrate(counters: counting((unix: 0, mach: 0)), responsibility: .unavailable))
        // The real reading agrees with what `live` decided.
        #expect(RunCheck.calibrate(counters: { RunCheck.systemCalls(of: $0) }) == RunCheck.live.isAvailable())
        for pid in seen.withLock({ $0 }) { #expect(pid > 0 && kill(pid, 0) != 0 && errno == ESRCH) }
        #expect(seen.withLock { $0.count } == 4)
    }

    @Test(.timeLimit(.minutes(1)),
          .enabled(if: Responsibility.live.setDisclaim != nil && Responsibility.live.responsiblePID != nil,
                   "this macOS has no responsibility_spawnattrs_setdisclaim or responsibility_get_pid_responsible_for_pid"))
    func aRealChildStartedOnItsOwnIsResponsibleForItself() throws {
        let ask = try #require(Responsibility.live.responsiblePID)
        let child = try ChildProcess.spawn(executable: "/bin/sleep", arguments: ["30"], environment: env, directory: dir.url.path,
                                           trust: .any, responsibility: .live)
        defer {
            child.terminateGroup(signal: SIGKILL)
            _ = child.wait()
            [child.stdin, child.stdout, child.stderr].forEach { close($0) }
        }
        #expect(child.isolation == .onItsOwn)
        #expect(ask(child.pid) == child.pid)
        // The old way, it's whoever is responsible for this process.
        let counted = try ChildProcess.spawn(executable: "/bin/sleep", arguments: ["30"], environment: env, directory: dir.url.path,
                                             trust: .any, responsibility: .unavailable)
        defer {
            counted.terminateGroup(signal: SIGKILL)
            _ = counted.wait()
            [counted.stdin, counted.stdout, counted.stderr].forEach { close($0) }
        }
        #expect(ask(counted.pid) == ask(getpid()))
        #expect(ask(counted.pid) != counted.pid)
    }

    /// Both calls are taken only from the system's own library; on a Mac that has them, that's
    /// where they are.
    @Test func theCallsComeFromTheSystemsLibrary() {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        #expect((dlsym(everywhere, "responsibility_spawnattrs_setdisclaim") != nil) == (Responsibility.live.setDisclaim != nil))
        #expect((dlsym(everywhere, "responsibility_get_pid_responsible_for_pid") != nil) == (Responsibility.live.responsiblePID != nil))
    }

    // MARK: The status line

    @Test func theStatusSaysWhichPlainly() {
        let lines = [HeadOfficeIsolation.onItsOwn.settingsLine(started: true), HeadOfficeIsolation.onItsOwn.settingsLine(started: false),
                     HeadOfficeIsolation.withBinMansAccess(.unavailable).settingsLine(started: false),
                     HeadOfficeIsolation.withBinMansAccess(.notConfirmed(1)).settingsLine(started: true)]
        #expect(Set(lines).count == lines.count)
        for line in lines { #expect(line.count < 140 && line.hasSuffix("."), "\(line)") }
        #expect(lines[0].contains("on its own") && lines[2].contains("with the access you've given Bin Man"))
        #expect(HeadOfficeIsolation.withBinMansAccess(.notConfirmed(-1)).description.contains("couldn't confirm"))
        #expect(!HeadOfficeIsolation.withBinMansAccess(.notConfirmed(-1)).description.contains("-1"))
    }

    /// A Claude Code folder macOS keeps `claude` out of is said plainly, with the CLI's words after,
    /// and nobody is told to give `claude` access.
    @Test func aRefusalFromMacOSReachesTheUserAsASentence() {
        let stderr = "Error: EPERM: operation not permitted, open '/Users/x/Documents/claude-home/settings.json'\n    at stack"
        guard case .cliError(let message) = ClaudeStreamParser().finish(exitStatus: 1, stderr: stderr, cancelled: false) else {
            Issue.record("expected cliError"); return
        }
        #expect(message.hasPrefix("macOS wouldn't let Claude Code into a folder it needs: it no longer borrows Bin Man's access."))
        #expect(message.contains("somewhere outside those"))
        #expect(!message.contains("System Settings") && !message.contains("allow"))
        #expect(!message.contains("—"))
        #expect(message.hasSuffix("It said: Error: EPERM: operation not permitted, open '/Users/x/Documents/claude-home/settings.json'"))
        #expect(!message.contains("at stack"))

        // Either of macOS's own wordings, on its own.
        for said in ["cat: x: Operation not permitted", "Error: EPERM: open '/x'"] {
            guard case .cliError(let m) = ClaudeStreamParser().finish(exitStatus: 1, stderr: said, cancelled: false) else {
                Issue.record("expected cliError"); continue
            }
            #expect(m.hasPrefix("macOS wouldn't let Claude Code") && m.hasSuffix("It said: \(said)"), "\(said)")
        }
        // Not just the letters somewhere.
        for said in ["keeperminutes went wrong", "eperm", "Error: EPERM"] {
            guard case .cliError(let m) = ClaudeStreamParser().finish(exitStatus: 1, stderr: said, cancelled: false) else {
                Issue.record("expected cliError"); continue
            }
            #expect(!m.hasPrefix("macOS"), "\(said)")
        }
    }

    // MARK: The probe

    /// The probe against folders of the test's own: one it can open, one it can't. (Never a private
    /// place; the developer runs the real one.)
    @Test(.timeLimit(.minutes(1))) func theProbeSaysWhatItSawAndNothingMore() throws {
        try dir.dir("open")
        let allowed = TCCProbe.run(folder: dir.path("open").path, responsibility: .live)
        #expect(allowed.counted?.outcome == .allowed && allowed.counted?.errorName == "EISDIR")
        if Responsibility.live.setDisclaim != nil {
            #expect(allowed.onItsOwn?.outcome == .allowed)
            #expect(allowed.verdict.hasPrefix("NOT ISOLATED"))   // an ordinary folder is open to anyone
            if Responsibility.live.responsiblePID != nil, let own = allowed.onItsOwn { #expect(own.responsible == own.child) }
        }

        try dir.dir("shut")
        chmod(dir.path("shut").path, 0)
        defer { chmod(dir.path("shut").path, 0o755) }
        let denied = TCCProbe.run(folder: dir.path("shut").path, responsibility: .live)
        #expect(denied.counted?.outcome == .denied && denied.counted?.errorName == "EACCES")
        #expect(denied.verdict.hasPrefix("Inconclusive: this build doesn't have Full Disk Access itself"))

        let missing = TCCProbe.run(folder: dir.path("nothing").path, responsibility: .unavailable)
        #expect(missing.counted?.outcome == .missing && missing.onItsOwn == nil)
        #expect(missing.text.contains("(b) on its own: not run"))

        #expect(TCCProbe.classify(status: 1, stderr: "cat: x: Operation not permitted\n") == (.denied, "EPERM"))
        #expect(TCCProbe.classify(status: 1, stderr: "something else") == (.unclear, "unknown"))
        // What the real one tries: Full Disk Access's own folder, in the real home.
        #expect(TCCProbe.protectedFolder == AppPaths.realHome.path + "/Library/Safari")
    }
}
