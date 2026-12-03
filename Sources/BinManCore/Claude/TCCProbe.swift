#if !BINMAN_RELEASED
import Darwin
import Foundation

/// Developer check (`BinMan --tcc-probe <report file>`, never in a released copy) that starting a
/// child on its own (`Responsibility`) really keeps Bin Man's Full Disk Access from it, on this Mac
/// and this macOS.
///
/// It starts a harmless Apple program twice, the way head office's `claude` is started: (a) the
/// old way, counted as Bin Man, and (b) on its own. Each only tries to open a folder that only Full
/// Disk Access reaches (`~/Library/Safari`, from the account's real home): `/bin/cat <folder>`, with
/// its output thrown away. Opening a folder lists nothing and reads nothing from it; `cat` then gets
/// "Is a directory", which means it was let in, or "Operation not permitted", which means macOS kept
/// it out. Full Disk Access places never ask, so no permission is requested. Only the outcome is
/// kept: allowed or denied, the exit status, the name of the error, and which process macOS holds
/// responsible for the child (read while it's still suspended) against the app's own pid. No name
/// or content from inside the folder is ever read, printed or stored.
///
/// Only meaningful in a copy started by LaunchServices (`open "Bin Man Dev.app" --args --tcc-probe
/// /path/report.txt`), the one way the app is responsible for itself and holds the user's grants;
/// started from a terminal it's the terminal's grants that count, and the report says so.
public enum TCCProbe {
    public struct Attempt: Sendable, Equatable {
        public enum Outcome: String, Sendable, Equatable {
            case allowed, denied, missing, unclear
        }
        public var outcome: Outcome
        public var exitStatus: Int32
        /// EISDIR, EPERM, EACCES, ENOENT, or "unknown".
        public var errorName: String
        /// Who macOS held responsible for the child while it was suspended (0 or -1 if it couldn't say).
        public var responsible: pid_t
        public var child: pid_t
    }

    public struct Report: Sendable {
        public var folder: String
        public var app: pid_t
        /// Who macOS holds responsible for the app itself (0 or -1 if it couldn't say).
        public var appResponsible: pid_t
        public var counted: Attempt?
        /// Nil when this macOS can't start a child on its own.
        public var onItsOwn: Attempt?
        public var failure: String?

        /// The plain verdict, one paragraph.
        public var verdict: String {
            if let failure { return "Inconclusive: \(failure)" }
            guard let counted else { return "Inconclusive: the first child couldn't be started." }
            var notes: [String] = []
            // Another process is responsible for the app: it's that one's grants being tested, so
            // nothing about Bin Man's is proved.
            let borrowed = appResponsible > 0 && appResponsible != app
            if borrowed {
                notes.append("Note: macOS holds pid \(appResponsible), not this app (\(app)), responsible for it, so it's that process's grants being tested, not Bin Man's. Start the app with `open` so it's responsible for itself.")
            }
            let head: String
            switch counted.outcome {
            case .missing:
                head = "Inconclusive: \(folder) isn't there on this Mac, so nothing was proved."
            case .denied:
                head = "Inconclusive: this build doesn't have Full Disk Access itself (a child counted as it was kept out), so nothing was proved. Give \"Bin Man Dev\" Full Disk Access in System Settings › Privacy & Security and run it again."
            case .unclear:
                head = "Inconclusive: the first child's result couldn't be read (\(counted.errorName), exit \(counted.exitStatus))."
            case .allowed:
                guard let own = onItsOwn else {
                    head = "Not tested: this macOS has no way to start a child on its own, so head office's claude runs with Bin Man's access here."
                    break
                }
                switch own.outcome {
                case .denied where borrowed:
                    head = "Inconclusive: the child started on its own was kept out, but this app isn't responsible for itself, so Bin Man's own grants weren't what was tested."
                case .denied where own.responsible == own.child:
                    head = "Proved: a child counted as Bin Man gets Bin Man's Full Disk Access, and one started on its own (responsible for itself) doesn't. Head office's claude, started the same way, holds none of Bin Man's access."
                case .denied:
                    let named = own.responsible <= 0 ? "it couldn't say" : "it named \(own.responsible)"
                    head = "Mostly proved: the child started on its own was kept out, but macOS didn't confirm it was responsible for itself (\(named))."
                case .allowed:
                    head = "NOT ISOLATED: the child started on its own still got Full Disk Access. Disclaiming doesn't work on this macOS; head office's claude would hold Bin Man's access."
                case .missing, .unclear:
                    head = "Inconclusive: the second child's result couldn't be read (\(own.errorName), exit \(own.exitStatus))."
                }
            }
            return ([head] + notes).joined(separator: "\n")
        }

        public var text: String {
            var lines = ["Bin Man --tcc-probe", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                         "Folder tried (opened only, nothing listed or read): \(folder)",
                         "App pid \(app), macOS holds responsible: \(appResponsible <= 0 ? "couldn't say" : String(appResponsible))", ""]
            func describe(_ label: String, _ attempt: Attempt?) {
                guard let attempt else {
                    lines.append("\(label): not run")
                    return
                }
                let whose = attempt.responsible <= 0 ? "couldn't say"
                    : attempt.responsible == attempt.child ? "itself (\(attempt.child))"
                    : attempt.responsible == app ? "this app (\(app))" : String(attempt.responsible)
                lines.append("\(label): \(attempt.outcome.rawValue.uppercased()) · exit \(attempt.exitStatus) · \(attempt.errorName) · child \(attempt.child), macOS holds responsible: \(whose)")
            }
            describe("(a) counted as Bin Man", counted)
            describe("(b) on its own", onItsOwn)
            lines += ["", verdict, ""]
            return lines.joined(separator: "\n")
        }
    }

    /// The folder only Full Disk Access reaches, in the account's real home.
    public static var protectedFolder: String { AppPaths.realHome.appendingPathComponent("Library/Safari").path }

    /// Both attempts against `folder`. Tests pass a folder of their own (never a private place).
    public static func run(folder: String = protectedFolder) -> Report {
        run(folder: folder, responsibility: .live)
    }

    static func run(folder: String, responsibility: Responsibility) -> Report {
        let me = getpid()
        var report = Report(folder: folder, app: me, appResponsible: responsibility.responsiblePID?(me) ?? 0)
        do {
            report.counted = try attempt(folder: folder, disclaim: nil, responsibility: responsibility)
            if responsibility.setDisclaim != nil {
                report.onItsOwn = try attempt(folder: folder, disclaim: responsibility, responsibility: responsibility)
            }
        } catch let refused as ChildProcess.NotDisclaimed {
            report.failure = "the second child couldn't be started on its own (\(HeadOfficeIsolation.withBinMansAccess(refused.reason)))."
        } catch {
            report.failure = "a child couldn't be started: \(error)"
        }
        return report
    }

    private static func attempt(folder: String, disclaim: Responsibility?, responsibility: Responsibility) throws -> Attempt {
        var responsible: pid_t = 0
        let child = try ChildProcess.spawnStopped(executable: "/bin/cat", arguments: [folder], environment: ["PATH": "/usr/bin:/bin"],
                                                  directory: "/", trust: .any, disclaim: disclaim) { pid in
            responsible = responsibility.responsiblePID?(pid) ?? 0
        }
        close(child.stdin)
        // Its output, whatever it is, is never looked at.
        let killer = DispatchWorkItem { child.terminateGroup(signal: SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: killer)
        _ = ChildProcess.readAll(child.stdout, limit: 0)
        let stderr = String(decoding: ChildProcess.readAll(child.stderr, limit: 4096), as: UTF8.self)
        let status = child.wait()
        killer.cancel()
        let (outcome, name) = classify(status: status, stderr: stderr)
        return Attempt(outcome: outcome, exitStatus: status, errorName: name, responsible: responsible, child: child.pid)
    }

    /// What `cat <folder>` said, as an outcome and an error name. Only the error's wording is
    /// matched; the message itself is dropped.
    static func classify(status: Int32, stderr: String) -> (Attempt.Outcome, String) {
        let known: [(Int32, String, Attempt.Outcome)] = [
            (EISDIR, "EISDIR", .allowed), (EPERM, "EPERM", .denied), (EACCES, "EACCES", .denied), (ENOENT, "ENOENT", .missing),
        ]
        for (code, name, outcome) in known where stderr.contains(String(cString: strerror(code))) {
            return (outcome, name)
        }
        return (status == 0 ? .allowed : .unclear, status == 0 ? "none" : "unknown")
    }

    /// `--tcc-probe <file>`: writes the report there. 0 when it's written.
    public static func main(output: String) -> Int32 {
        guard output.hasPrefix("/") else {
            FileHandle.standardError.write(Data("BinMan: --tcc-probe needs an absolute path for its report\n".utf8))
            return 64
        }
        let report = run()
        do {
            try Data(report.text.utf8).write(to: URL(fileURLWithPath: output))
            return 0
        } catch {
            FileHandle.standardError.write(Data("BinMan: couldn't write the report: \(error)\n".utf8))
            return 1
        }
    }
}
#endif
