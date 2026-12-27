import BinManCore
import Darwin
import Foundation

/// `--survey-probe`: the real weigh-in on this Mac, read-only. It polls the survey the way the
/// screen does, from the main thread, and reports the longest a poll took (the most the screen
/// could ever wait), how long the walk took and the process's peak memory.
@MainActor
enum SurveyProbe {
    static func run(_ args: [String]) {
        if args.contains("--store") { throughStore(); return }
        func number(_ flag: String) -> Int? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return Int(args[i + 1])
        }
        let keep = KeepListStore(directory: SupportFiles.defaultDirectory, readOnly: true).list
        let policy = PathPolicy(keep: keep)
        var options = SurveyOptions.weighIn(for: policy)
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
            let r = SurveyReckoning(used: used, found: p.bytes, system: SystemSpace.read(home: policy.home))
            print("Disk used \(used.bytesString), found \(p.bytes.bytesString), the rest \(r.rest?.bytesString ?? "none (more found than used)").")
            for line in r.lines { print("  \(line.kind)  \(line.bytes.bytesString)") }
            if let s = r.system { print("  (macOS could clear \(s.clearable.bytesString); Time Machine snapshots \(s.snapshots.map(String.init) ?? "unknown"))") }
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

    /// `--survey-probe --store`: the same walk through the screen's own store (an in-memory model:
    /// no kerb, no records), with a heartbeat on the main thread to catch anything that stalls it,
    /// then a drill into the biggest folder and back, and a stopped second walk.
    private static func throughStore() {
        let model = BinManModel(persist: false)
        model.skipLaunch()
        let store = SurveyStore(model: model)
        store.panelOpen = true
        var last = DispatchTime.now(), worst = 0.0, beats = 0
        func turn(until done: () -> Bool) {
            last = DispatchTime.now()
            while !done() {
                RunLoop.main.run(until: Date().addingTimeInterval(0.004))
                let now = DispatchTime.now()
                worst = max(worst, Double(now.uptimeNanoseconds - last.uptimeNanoseconds) / 1e6)
                last = now
                beats += 1
            }
        }
        store.start()
        turn { store.progress.isOver && store.reckoning != nil }
        print(String(format: "Store: walk of %@ files finished in %.1f s. Longest gap on the main thread %.1f ms over %d turns.",
                     store.progress.files.formatted(), store.progress.duration ?? 0, worst, beats))
        turn { !store.details.isEmpty }
        let verdicts = store.details.values
        print("Home: \(store.folder?.rows.count ?? 0) lines, \(verdicts.filter { $0.verdict.isAllowed }.count) of \(verdicts.count) could be put out (whole top-level folders never can).")
        if let biggest = store.folder?.rows.first(where: \.canDrillIn) {
            store.drillIn(biggest)
            turn { !store.details.isEmpty }
            print("Drilled in: \(store.path.count) deep, \(store.folder?.rows.count ?? 0) lines, adds up: \(store.folder.map { $0.rows.reduce(Int64(0)) { $0 + $1.bytes } == $0.bytes } ?? false)")
            store.goUp()
            print("Back up: \(store.path.isEmpty), selected the folder just left: \(store.selection == biggest.id)")
        }
        store.start()
        let soon = Date().addingTimeInterval(0.5)
        turn { Date() > soon }
        store.stop()
        turn { store.progress.isOver && store.reckoning != nil }
        print("Stopped a second walk: \(store.progress.isPartial ? "partial" : "finished"), \(store.progress.files.formatted()) files. Longest gap overall \(String(format: "%.1f", worst)) ms. Kerb: \(model.kerb.kerb.count).")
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
