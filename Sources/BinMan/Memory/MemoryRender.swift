import AppKit
import BinManCore
import SwiftUI

/// `--render-memory out.png`: the Memory panel in each pressure state at the narrowest window
/// (940 pt, and 560 pt with the chat open), the menu bar glance's memory lines and the toolbar
/// gauge, light (`out.png`) and dark (`out-dark.png`). All from a pretend Mac: nothing real is read.
@MainActor
enum MemoryRender {
    static func write(to url: URL) {
        var models: [MemoryPressureLevel: AppModel] = [:]
        for level in MemoryPressureLevel.allCases { models[level] = prepared(level) }
        let base = url.deletingPathExtension()
        for (suffix, name) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua)] {
            guard let look = NSAppearance(named: name) else { continue }
            let sheet = VStack(alignment: .leading, spacing: 18) {
                ForEach(MemoryPressureLevel.allCases, id: \.self) { level in
                    if let app = models[level] {
                        caption("Panel, \(level.rawValue), 940 pt")
                        panel(app, width: 940)
                    }
                }
                if let app = models[.warning] {
                    caption("Panel, warning, 560 pt (chat open at the narrowest window)")
                    panel(app, width: 560)
                }
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        caption("Toolbar gauge")
                        ForEach(MemoryPressureLevel.allCases, id: \.self) { level in
                            if let app = models[level] {
                                MemoryGauge().environment(app.memory)
                                    .padding(6)
                                    .background(.bar, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                    ForEach([MemoryPressureLevel.normal, .critical], id: \.self) { level in
                        if let app = models[level] {
                            VStack(alignment: .leading, spacing: 8) {
                                caption("Menu bar glance, \(level.rawValue)")
                                MenuBarView(pretend: .init())
                                    .environment(app)
                                    .environment(app.model)
                                    .environment(app.memory)
                                    .background(Color(nsColor: .windowBackgroundColor))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            }
            .padding(16)
            .background(Color(nsColor: .underPageBackgroundColor))
            ChatRender.snapshot(sheet, appearance: look, to: URL(fileURLWithPath: base.path + suffix + ".png"))
        }
    }

    private static func caption(_ text: String) -> some View {
        Text(text).font(.caption.monospaced()).foregroundStyle(.secondary)
    }

    private static func panel(_ app: AppModel, width: Double) -> some View {
        MemoryPanel()
            .environment(app.memory)
            .frame(width: width, height: 560)
            .background(Color(nsColor: .windowBackgroundColor))
            .border(Color.gray.opacity(0.3))
    }

    /// An in-memory app on the pretend Mac at `level`, looked at twice so growth shows.
    private static func prepared(_ level: MemoryPressureLevel) -> AppModel {
        let app = AppModel(persist: false)
        app.model.skipLaunch()
        app.memory.simulate(level)
        settle { await app.memory.refresh() }
        if level == .critical, let world = app.memoryFixture {
            // Slack has put on weight since he first saw it: the "might be a leak" reason.
            world.grow(502, by: 1_500 << 20)
            settle { await app.memory.refresh() }
            settle {
                if let slack = app.memory.census.apps.first(where: { $0.pid == 502 }) { await app.memory.quit(slack) }
            }
        }
        return app
    }

    static func settle(_ work: @escaping @MainActor () async -> Void) {
        var done = false
        Task { @MainActor in
            await work()
            done = true
        }
        let deadline = Date().addingTimeInterval(20)
        while !done, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }
}

/// `--memory-probe`: the real census and pressure on this Mac, read-only, printed as a table. Both
/// ways of finding apps are shown (`NSRunningApplication`, as the app does it, and Info.plists, as
/// head office's tool does), with the cost of each.
@MainActor
enum MemoryProbe {
    static func run() -> Int32 {
        guard let reading = SystemMemoryReader().read() else {
            print("Couldn't read memory figures.")
            return 1
        }
        let b = reading.breakdown
        print("Pressure: \(reading.level.rawValue) (kern.memorystatus_vm_pressure_level)")
        print("Installed \(b.physical.memoryString) · app \(b.app.memoryString) · wired \(b.wired.memoryString) · compressed \(b.compressed.memoryString) · cached files \(b.cachedFiles.memoryString) · free \(b.free.memoryString) · used \(b.used.memoryString) · swap \(b.swapUsed.memoryString) of \(b.swapTotal.memoryString)")

        let table = SystemProcessTable()
        var tableTimes: [Double] = [], buildTimes: [Double] = []
        var census = MemoryCensus.empty
        var processes: [ProcessRecord] = []
        let appsStart = DispatchTime.now()
        let apps = RunningApps.current()
        let appsMS = Double(DispatchTime.now().uptimeNanoseconds - appsStart.uptimeNanoseconds) / 1e6
        for _ in 0..<15 {
            let t0 = DispatchTime.now()
            processes = table.processes()
            let t1 = DispatchTime.now()
            census = MemoryCensus.build(processes: processes, apps: apps, selfPID: getpid(), ownBundlePath: MemoryLook.ownBundlePath)
            let t2 = DispatchTime.now()
            tableTimes.append(Double(t1.uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6)
            buildTimes.append(Double(t2.uptimeNanoseconds - t1.uptimeNanoseconds) / 1e6)
        }
        func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }
        var appsTimes: [Double] = []
        for _ in 0..<15 {
            let a0 = DispatchTime.now()
            _ = RunningApps.current()
            appsTimes.append(Double(DispatchTime.now().uptimeNanoseconds - a0.uptimeNanoseconds) / 1e6)
        }
        var readTimes: [Double] = []
        for _ in 0..<15 {
            let r0 = DispatchTime.now()
            _ = SystemMemoryReader().read()
            readTimes.append(Double(DispatchTime.now().uptimeNanoseconds - r0.uptimeNanoseconds) / 1e6)
        }
        print(String(format: "Running apps afterwards %.2f ms, pressure + breakdown %.3f ms (medians of 15)", median(appsTimes), median(readTimes)))
        print(String(format: "Census: %d of your processes, %d running apps; running apps %.1f ms (first call), process table %.1f ms, grouping %.2f ms (median of 15)",
                     processes.count, apps.count, appsMS, median(tableTimes), median(buildTimes)))
        let advice = MemoryAdvice.make(level: reading.level, census: census,
                                       context: MemoryAdvice.Context(installed: b.physical))
        print("Advice: " + (advice.nothingToDo ? "nothing to do" : advice.picks.map { "\($0.name): \(MemoryFormat.reason($0.reason))" }.joined(separator: "; ")))
        print("")
        printTable(census, now: reading.takenAt)
        // `--pids`: every pid of the top five, to check the totals against footprint(1) or top(1).
        if CommandLine.arguments.contains("--pids") {
            for app in census.apps.prefix(5) {
                print("PIDS \(app.name)|\(app.footprint)|" + app.pids.map(String.init).joined(separator: " "))
            }
        }

        let inferredStart = DispatchTime.now()
        let inferred = MemoryCensus.build(processes: processes, apps: RunningAppInfo.inferred(from: processes), selfPID: getpid(),
                                          ownBundlePath: MemoryLook.ownBundlePath)
        let inferredMS = Double(DispatchTime.now().uptimeNanoseconds - inferredStart.uptimeNanoseconds) / 1e6
        print("")
        print(String(format: "Head office's way (Info.plists, no AppKit), %.1f ms:", inferredMS))
        printTable(inferred, now: reading.takenAt, limit: 10)
        return 0
    }

    private static func printTable(_ census: MemoryCensus, now: Date, limit: Int = 40) {
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n)) : s + String(repeating: " ", count: n - s.count) }
        print(pad("App", 34) + pad("Footprint", 12) + pad("Procs", 7) + pad("Open", 16) + "Pids (first 6)")
        for app in census.apps.prefix(limit) {
            let open = MemoryFormat.openFor(app.launched, now: now) ?? "?"
            print(pad(app.name + (app.kind == .menuBar ? " (menu bar)" : ""), 34) + pad(app.footprint.memoryString, 12)
                  + pad("\(app.processCount)", 7) + pad(open, 16) + app.pids.prefix(6).map(String.init).joined(separator: ","))
        }
        if census.apps.count > limit { print("… and \(census.apps.count - limit) more") }
        print(pad("macOS and background items", 34) + pad(census.background.memoryString, 12) + "\(census.backgroundProcesses)")
        print("Total counted: \(census.total.memoryString)")
    }
}
