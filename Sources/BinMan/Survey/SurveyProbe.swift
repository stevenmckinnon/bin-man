import BinManCore
import Darwin
import Foundation

/// `--survey-probe`: the real weigh-in on this Mac, read-only. It polls the survey the way the
/// screen does, from the main thread, and reports the longest a poll took (the most the screen
/// could ever wait), how long the walk took and the process's peak memory.
@MainActor
enum SurveyProbe {
    static func run(_ args: [String]) {
        func number(_ flag: String) -> Int? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return Int(args[i + 1])
        }
        let keep = KeepListStore(directory: SupportFiles.defaultDirectory, readOnly: true).list
        let policy = PathPolicy(keep: keep)
        var options = SurveyOptions(guarded: SurveyOptions.guardedPlaces(for: policy))
        if let threads = number("--threads") { options.threads = threads }
        print("Full Disk Access: \(policy.moveFacts.hasFullDiskAccess ? "yes" : "no") · not opened to avoid prompts: \(options.guarded.sorted().joined(separator: ", "))")
        let memoryBefore = footprint().now
        let survey = DiskSurvey(policy: policy, options: options)
        survey.start()
        var slowest = 0.0, polls = 0
        while !survey.progress.isOver {
            let t = DispatchTime.now()
            _ = survey.folder([])
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6
            slowest = max(slowest, ms)
            polls += 1
            if polls % 20 == 0 {
                let p = survey.progress
                print("  … \(p.files.formatted()) files, \(p.bytes.bytesString)")
            }
            Thread.sleep(forTimeInterval: 0.35)
        }
        let p = survey.progress
        let memory = footprint()
        print(String(format: "Took %.1f s, %d threads. Peak memory %.0f MB (now %.0f MB, before %.0f MB). Slowest of %d polls %.1f ms.",
                     p.duration ?? 0, options.threads, memory.peak, memory.now, memoryBefore, polls, slowest))
        print("\(p.files.formatted()) files in \(p.folders.formatted()) folders, \(p.bytes.bytesString) on disk. Held: \(p.kept.formatted()) folders and files, floor \(p.floor.bytesString).")
        print("Private, not looked in: \(p.privatePlaces). Not looked in: \(p.notLooked.map { "\($0.key.rawValue) \($0.value)" }.sorted().joined(separator: ", ")). In the cloud: \(p.cloudFiles).")
        if let used = SurveyReckoning.used(home: policy.home) {
            let r = SurveyReckoning(used: used, found: p.bytes)
            print("Disk used \(used.bytesString), found \(p.bytes.bytesString), the rest \(r.rest?.bytesString ?? "none (more found than used)").")
        }
        let names = args.contains("--names")
        if let home = survey.folder([]) {
            let sum = home.rows.reduce(Int64(0)) { $0 + $1.bytes }
            print("Home's rows come to \(sum.bytesString) (\(sum == home.bytes ? "adds up" : "DOESN'T ADD UP"))")
            for (i, row) in home.rows.prefix(names ? 40 : 12).enumerated() {
                print("  \(i + 1). \(names ? row.name : "—")  \(row.bytes.bytesString)  \(row.files.formatted()) files  \(row.kind)")
            }
        }
    }

    private static func footprint() -> (now: Double, peak: Double) {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        guard ok == 0 else { return (0, 0) }
        return (Double(info.ri_phys_footprint) / 1_048_576, Double(info.ri_lifetime_max_phys_footprint) / 1_048_576)
    }
}
