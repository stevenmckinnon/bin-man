import AppKit
import BinManCore
import SwiftUI

/// `--render-survey out.png`: the weigh-in from made-up contents, nothing walked. Every state (the
/// start, weighing, finished, a drilled-in folder, the simulators, stopped, places he couldn't look
/// in, empty) at the narrowest detail column (560 pt), the narrowest window (940 pt) and a wide one
/// (1300 pt): `out.png` light, `out-dark.png` dark, `out-contrast.png` increased contrast.
@MainActor
enum SurveyRender {
    static func write(to url: URL) {
        let base = url.deletingPathExtension().path
        for (suffix, name) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua), ("-contrast", .accessibilityHighContrastAqua)] {
            guard let look = NSAppearance(named: name) else { continue }
            ChatRender.snapshot(sheet.environment(\.highContrastRender, suffix == "-contrast"), appearance: look, to: URL(fileURLWithPath: base + suffix + ".png"))
        }
    }

    private static var sheet: some View {
        HStack(alignment: .top, spacing: 18) {
            column(width: 560, height: 520)
            column(width: 940, height: 520)
            column(width: 1300, height: 620)
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private static func column(width: Double, height: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(State.allCases, id: \.self) { state in
                Text("\(state.rawValue), \(Int(width)) pt").font(.caption.monospaced()).foregroundStyle(.secondary)
                panel(state).frame(width: width, height: height)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .border(Color.gray.opacity(0.3))
            }
        }
    }

    enum State: String, CaseIterable {
        case start = "Before the first", weighing = "Weighing", done = "Done", rest = "The rest", inside = "Inside a folder", simulators = "Simulators"
        case partial = "Stopped part-way", denied = "Places not looked in", empty = "Empty"
    }

    private static func panel(_ state: State) -> some View {
        let model = BinManModel(persist: false)
        let store = SurveyStore(model: model)
        fill(store, state)
        return SurveyPanel().environment(store).environment(model)
    }

    // MARK: Sample contents

    private static let home = AppPaths.home.path
    private static let bins = CleanupCategory.catalog(home: AppPaths.home)

    private static func row(_ kind: SurveyRow.Kind, _ path: String, _ bytes: Int64, _ files: Int = 1, modified days: Double? = nil,
                            _ change: (inout SurveyRow) -> Void = { _ in }) -> SurveyRow {
        var row = SurveyRow(kind: kind, name: (path as NSString).lastPathComponent, path: home + "/" + path, bytes: bytes, files: files,
                            modified: days.map { Date().addingTimeInterval(-$0 * 86_400) })
        change(&row)
        return row
    }

    private static func details(_ rows: [SurveyRow], out: Set<String> = [], kept: Set<String> = []) -> [String: SurveyStore.Detail] {
        var all: [String: SurveyStore.Detail] = [:]
        for row in rows where row.isItem {
            let relative = String(row.path.dropFirst(home.count + 1))
            var detail = SurveyStore.Detail()
            detail.place = SurveyPlace.known(relative)
            detail.bin = SurveyBins.bin(for: row.path, bins: bins)
            detail.isKept = kept.contains(row.name)
            if out.contains(row.name) {
                detail.verdict = .out
            } else if !relative.contains("/") {
                detail.verdict = .refused("That's a whole folder in your home (\(row.name)). Bin what's inside, not the folder.")
            } else {
                detail.verdict = SurveyPlace.handsOff(relative).map { .refused($0) } ?? .allowed
            }
            all[row.path] = detail
        }
        return all
    }

    private static func fill(_ store: SurveyStore, _ state: State) {
        let gb: Int64 = 1_000_000_000
        let started = Date().addingTimeInterval(-60)
        var progress = SurveyProgress(state: .finished, bytes: 356 * gb, files: 1_204_310, folders: 188_204, privatePlaces: 11,
                                      privateWhys: ["your mail", "your messages", "SSH keys", "a Photos library", "a browser profile", "iCloud Drive (deleting syncs everywhere)"],
                                      notLooked: [.needsFullDiskAccess: 3, .refused: 9], cloudFiles: 214,
                                      startedAt: started, endedAt: started.addingTimeInterval(9.4))
        let homeRows = [
            row(.folder, "Library", 148 * gb, 611_204) { $0.privateInside = 6; $0.notLookedInside = 12 },
            row(.folder, "Developer", 92 * gb, 402_118),
            row(.folder, "Movies", 61 * gb, 310),
            row(.folder, "Downloads", 24 * gb, 1_930),
            row(.folder, "Parallels", 18 * gb, 41),
            row(.folder, ".ollama", 8 * gb, 22),
            row(.folder, "Documents", 4_200_000_000, 8_122) { $0.cloudInside = 214 },
            row(.folder, "Pictures", 0, 0) { $0.privateInside = 1 },
            SurveyRow(kind: .smaller, name: "", path: home + "/s", bytes: 812_000_000, files: 64),
            SurveyRow(kind: .privatePlaces, name: "", path: home + "/p", files: 3),
        ]
        let finished = { (folder: [String], rows: [SurveyRow]) -> SurveyFolder in
            SurveyFolder(path: folder, url: AppPaths.home, bytes: rows.reduce(0) { $0 + $1.bytes }, files: 1, rows: rows)
        }
        let system = SystemSpace(macOS: 14 * gb, startup: 10 * gb, swap: 2 * gb, clearable: 8 * gb, snapshots: 3)
        let reckoning = SurveyReckoning(used: 612 * gb, found: 356 * gb, system: system)
        switch state {
        case .start:
            break
        case .weighing:
            progress.state = .walking
            progress.endedAt = nil
            progress.bytes = 71 * gb
            progress.files = 402_118
            progress.current = home + "/Library/Application Support/Paintbox/Brushes/Old"
            let rows = [row(.folder, "Library", 48 * gb, 311_204) { $0.isMeasuring = true }, row(.folder, "Movies", 21 * gb, 310),
                        row(.folder, "Developer", 2 * gb, 9_008) { $0.isMeasuring = true }, row(.folder, "Downloads", 0, 0) { $0.isMeasuring = true }]
            store.loadSample(progress: progress, folder: SurveyFolder(path: [], url: AppPaths.home, bytes: 71 * gb, files: 1, rows: rows, isMeasuring: true),
                             details: details(rows), line: "Heaving it all onto the scales…")
        case .done:
            store.loadSample(progress: progress, folder: finished([], homeRows), details: details(homeRows), reckoning: reckoning,
                             line: "356 GB weighed. Library's the heavy one, at 148 GB.", selection: home + "/Downloads")
        case .rest:
            // Few enough lumps that the foot of the list shows without scrolling.
            let few = Array(homeRows.prefix(2))
            store.loadSample(progress: progress, folder: finished([], few), details: details(few), reckoning: reckoning,
                             line: "356 GB weighed. Library's the heavy one, at 148 GB.")
        case .inside:
            let rows = [row(.folder, "Library/Application Support/Paintbox", 31 * gb, 4_012),
                        row(.folder, "Library/Application Support/Claude", 12 * gb, 901),
                        row(.folder, "Library/Application Support/MobileSync", 9 * gb, 22_000),
                        row(.folder, "Library/Application Support/A very long folder name that an app with no taste made for itself, twice over", 3 * gb, 12),
                        row(.package, "Library/Application Support/Old Sketches.band", 2_100_000_000, 48),
                        row(.file, "Library/Application Support/export-final-final.mov", 1_400_000_000, modified: 420),
                        row(.folder, "Library/Application Support/Notes", 700_000_000, 91),
                        SurveyRow(kind: .notLooked(.refused), name: "CallHistoryDB", path: home + "/c"),
                        SurveyRow(kind: .smaller, name: "", path: home + "/s", bytes: 412_000_000, files: 211),
                        SurveyRow(kind: .privatePlaces, name: "", path: home + "/p", files: 4)]
            store.loadSample(progress: progress, folder: finished(["Library", "Application Support"], rows),
                             details: details(rows, out: ["Paintbox"], kept: ["Notes"]), reckoning: reckoning, noted: [home + "/Library/Application Support/Paintbox"],
                             line: "Paintbox's on the kerb. I don't know what this is. You do.", selection: rows[5].path)
        case .simulators:
            let devices = "Library/Developer/CoreSimulator/Devices/"
            let rows = [row(.folder, devices + "0A1B2C3D-0000", 14 * gb, 8_000) { $0.simulator = SimulatorDevice(name: "iPhone 18 Pro", runtime: "iOS 27.1", lastBooted: Date().addingTimeInterval(-3 * 86_400)) },
                        row(.folder, devices + "1A1B2C3D-0000", 11 * gb, 7_000) { $0.simulator = SimulatorDevice(name: "iPad Air", runtime: "iOS 26.2", lastBooted: Date().addingTimeInterval(-300 * 86_400)) },
                        row(.folder, devices + "2A1B2C3D-0000", 6 * gb, 5_000) { $0.simulator = SimulatorDevice(name: "Apple Vision Pro", runtime: "visionOS 27.0", lastBooted: nil) },
                        row(.folder, devices + "3A1B2C3D-0000", 2 * gb, 900)]
            store.loadSample(progress: progress, folder: finished(["Library", "Developer", "CoreSimulator", "Devices"], rows), details: details(rows),
                             line: "All weighed: 356 GB. The biggest lump's Library, 148 GB.", selection: rows[1].path)
        case .partial:
            progress.state = .stopped
            progress.bytes = 71 * gb
            let rows = [row(.folder, "Library", 48 * gb, 311_204) { $0.isPartial = true }, row(.folder, "Movies", 21 * gb, 310),
                        row(.folder, "Developer", 2 * gb, 9_008) { $0.isPartial = true }]
            store.loadSample(progress: progress, folder: SurveyFolder(path: [], url: AppPaths.home, bytes: 71 * gb, files: 1, rows: rows, isPartial: true),
                             details: details(rows), reckoning: SurveyReckoning(used: 612 * gb, found: 71 * gb, system: system),
                             line: "Stopped there. 71 GB weighed so far, and there's more I didn't get to.")
        case .denied:
            progress.bytes = 3 * gb
            let rows = [row(.folder, "Public", 3 * gb, 90),
                        SurveyRow(kind: .notLooked(.refused), name: "Desktop", path: home + "/d1"),
                        SurveyRow(kind: .notLooked(.refused), name: "Documents", path: home + "/d2"),
                        SurveyRow(kind: .notLooked(.noPermission), name: "Shared by root", path: home + "/d3"),
                        SurveyRow(kind: .notLooked(.otherVolume), name: "Backup disk", path: home + "/d4"),
                        SurveyRow(kind: .notLooked(.cloud), name: "Old sync", path: home + "/d5"),
                        SurveyRow(kind: .privatePlaces, name: "", path: home + "/p", files: 3)]
            store.loadSample(progress: progress, folder: finished([], rows), details: details(rows), reckoning: SurveyReckoning(used: 612 * gb, found: 3 * gb),
                             line: "3 GB weighed. Public's the heavy one, at 3 GB.")
        case .empty:
            progress = SurveyProgress(state: .finished, startedAt: started, endedAt: started.addingTimeInterval(0.2))
            store.loadSample(progress: progress, folder: finished([], []), line: "Nothing to weigh here. Light as a feather.")
        }
    }
}
