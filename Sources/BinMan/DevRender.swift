import AppKit
import BinManCore
import SwiftUI

/// Offscreen renders of Settings and the menu bar glance, with sample contents held in memory.
/// Nothing here saves anything or touches the disk except the PNG.
@MainActor
enum DevRender {
    static func settings(to url: URL) {
        let app = AppModel(persist: false)
        app.settings.binDay.enabled = true
        let home = AppPaths.realHome
        // In-memory keep list (the model isn't persisted), so nothing real changes.
        app.model.kerb.keep(home.appendingPathComponent("Downloads/Taxes 2019"))
        app.model.kerb.keep(home.appendingPathComponent("Movies/Wedding raw footage"))
        app.model.kerb.forgetUndo()
        sampleDecisions(app.model.kerb, home: home)
        var scan = app.settings.scan
        scan.disabledBins = ["backups"]
        app.settings.scan = scan

        func tab(_ title: String, _ view: some View) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).padding(.leading, 4)
                view
                    .environment(app)
                    .environment(app.model)
                    .environment(app.settings)
                    .environment(app.notifier)
                    .environment(app.loginItem)
                    .frame(width: 540)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .border(Color.gray.opacity(0.3))
            }
        }
        let sheet = HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                tab("Bin day", BinDaySettings().frame(height: 620))
                tab("Head office", HeadOfficeSettings().frame(height: 480))
            }
            VStack(alignment: .leading, spacing: 16) {
                tab("Keep list", KeepListSettings())
                tab("Turned down", TurnedDownSettings())
                tab("General", GeneralSettingsView().frame(height: 640))
                tab("Memory", MemorySettingsView().frame(height: 380))
            }
            tab("Scanning", ScanningSettings().frame(height: 1180))
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
        Snapshot.write(sheet, to: url)
        turnedDown(app: app, beside: url)
    }

    /// Sample "turned down" entries, one of each kind, in memory only (paths by spelling: nothing is
    /// looked at).
    private static func sampleDecisions(_ kerb: KerbModel, home: URL) {
        let now = Date()
        func path(_ relative: String) -> String { home.appendingPathComponent(relative).path }
        kerb.decide {
            $0.record(.putBack, resolvedPath: path("Library/Caches/com.example.Editor"), now: now.addingTimeInterval(-40 * 86_400))
            $0.record(.dismissed, resolvedPath: path("Downloads/Old installers"), now: now.addingTimeInterval(-17 * 86_400))
            $0.record(.takenIn, resolvedPath: path("Developer/website/node_modules"), now: now.addingTimeInterval(-6 * 86_400))
            $0.record(.unticked, resolvedPath: path("Library/Application Support/A Very Long Folder Name From Some Old App That Has Gone"),
                      now: now.addingTimeInterval(-86_400))
            $0.askLater(path("Movies/Holiday 2019 exports"), now: now.addingTimeInterval(-3_600))
        }
    }

    /// The Turned down page on its own, with entries and empty, light (`out-turned-down.png`) and
    /// dark (`out-turned-down-dark.png`).
    private static func turnedDown(app: AppModel, beside url: URL) {
        let empty = AppModel(persist: false)
        func page(_ app: AppModel) -> some View {
            TurnedDownSettings()
                .environment(app)
                .environment(app.model)
                .environment(app.settings)
                .frame(width: 540)
                .background(Color(nsColor: .windowBackgroundColor))
                .border(Color.gray.opacity(0.3))
        }
        let sheet = HStack(alignment: .top, spacing: 16) { page(app); page(empty) }
            .padding(16)
            .background(Color(nsColor: .underPageBackgroundColor))
        let base = url.deletingPathExtension().path + "-turned-down"
        Snapshot.write(sheet, to: URL(fileURLWithPath: base + ".png"), appearance: .aqua)
        Snapshot.write(sheet, to: URL(fileURLWithPath: base + "-dark.png"), appearance: .darkAqua)
    }

    /// The glance in every state, light (`out.png`), dark (`out-dark.png`) and both with increased
    /// contrast (`out-contrast.png`, `out-contrast-dark.png`). A pretend Mac: nothing real is read.
    static func menuBar(to url: URL) {
        let now = Date()
        let (kerb, hauls) = KerbRender.sampleKerb()
        let recent = Haul(date: now.addingTimeInterval(-20), trigger: .manual,
                          items: kerb.items.map { Haul.Item(originalPath: $0.path, bytes: $0.bytes, trashPath: "/x", binID: $0.binID) })

        func prepared(kerb contents: KerbStore = KerbStore(items: []), hauls: [Haul] = [], restorable: Set<UUID> = [],
                      saying line: String, disk: DiskStats? = DiskStats(total: 494_380_000_000, available: 119_310_000_000),
                      _ edit: (AppModel) -> Void = { _ in }) -> AppModel {
            let app = AppModel(persist: false)
            app.model.skipLaunch()
            app.model.disk = disk
            app.settings.binDay.enabled = true
            app.model.kerb.loadSample(kerb: contents, hauls: hauls, restorable: restorable)
            app.model.speech = line
            edit(app)
            return app
        }
        let waiting = "\(kerb.count) things on the kerb. \(kerb.totalBytes.bytesString) waiting for the lorry."
        let full = prepared(kerb: kerb, hauls: hauls, saying: waiting)
        let empty = prepared(saying: "Kerb's empty. Tick something and I'll carry it out.") { $0.settings.binDay.enabled = false }
        let scanning = prepared(kerb: kerb, hauls: hauls, saying: "Right then. Lids up, let's have a look.") {
            $0.model.isScanning = true
            $0.model.scanningBins = Set($0.model.bins.prefix(3).map(\.id))
        }
        let due = prepared(kerb: kerb, hauls: hauls, saying: Voice.binDayWaiting(count: kerb.count, bytes: kerb.totalBytes)) {
            $0.settings.binDayState = BinDayState(handledThrough: now, lastBinDay: now.addingTimeInterval(60))
        }
        let collected = prepared(hauls: hauls + [recent], restorable: [recent.id],
                                 saying: Voice.collected(recent.totalBytes, count: recent.itemCount))
        let critical = prepared(kerb: kerb, hauls: hauls, saying: waiting) { $0.memory.simulate(.critical) }
        MemoryRender.settle { await critical.memory.refresh() }
        let huge = prepared(kerb: KerbStore(items: [
            KerbItem(path: "/Users/someone/Movies/raw", bytes: 1_812_000_000_000, binID: "bigFiles", sourceID: "x", added: now, origin: .scan),
        ]), hauls: [Haul(date: now.addingTimeInterval(-40 * 86_400), trigger: .manual, items: recent.items)],
            saying: Voice.putOut(count: 1, kerbBytes: 1_812_000_000_000),
            disk: DiskStats(total: 2_000_400_000_000, available: 640_000_000)) { $0.settings.binDay.weekday = 4 }

        // Bareheaded unless a state says otherwise, so the sheet doesn't change with the season.
        typealias State = (name: String, app: AppModel, pretend: MenuBarView.Pretend, hat: Kit?)
        func state(_ name: String, _ app: AppModel, _ pretend: MenuBarView.Pretend = .init(), hat: Kit? = nil) -> State {
            (name, app, pretend, hat)
        }
        let columns: [[State]] = [
            [state("empty kerb, bin day off", empty), state("full kerb", full), state("after a collection", collected)],
            [state("confirming", full, .init(confirming: true)), state("collecting", full, .init(work: .collecting)),
             state("scanning", scanning)],
            [state("bin day due", due), state("memory critical", critical), state("putting back", collected, .init(work: .puttingBack))],
            [state("drop targeted", full, .init(dropTargeted: true)),
             state("drop targeted, lorry loading", full, .init(dropTargeted: true, work: .collecting)),
             state("Santa hat", full, hat: LostProperty.santa), state("nearly full disk, big numbers", huge)],
            [state("update waiting", full, .init(updateWaiting: "0.19.0")),
             state("update waiting, long version", empty, .init(updateWaiting: "12.345.6789-beta.12"))],
        ]
        func sheet(contrast: Bool) -> some View {
            HStack(alignment: .top, spacing: 20) {
                ForEach(columns.indices, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(columns[column], id: \.name) { one in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(one.name).font(.caption.monospaced()).foregroundStyle(.secondary)
                                MenuBarView(pretend: one.pretend)
                                    .environment(one.app)
                                    .environment(one.app.model)
                                    .environment(one.app.memory)
                                    .environment(\.wornHat, one.hat)
                                    .background(Color(nsColor: .windowBackgroundColor))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            }
            .padding(16)
            .background(Color(nsColor: .underPageBackgroundColor))
            .environment(\.pretendContrast, contrast)
        }
        let base = url.deletingPathExtension().path
        for (suffix, name) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua),
                               ("-contrast", .accessibilityHighContrastAqua), ("-contrast-dark", .accessibilityHighContrastDarkAqua)] {
            guard let look = NSAppearance(named: name) else { continue }
            ChatRender.snapshot(sheet(contrast: suffix.hasPrefix("-contrast")), appearance: look, to: URL(fileURLWithPath: base + suffix + ".png"))
        }
    }

    /// The update notice: the menu bar icon plain, dotted and dotted in a hat, on light and dark
    /// menu bars (drawn at 4×), and What's New from sample notes.
    static func updates(to url: URL) {
        let sample = """
        A bin for the AI tools.

        - **AI tools, a new green bin.** Claude Code keeps its old builds after every update, a few hundred MB apiece.
        - **What grew.** Open a bin that's put on weight since last week and I'll say by how much, and what mostly did it.
        - **A word when the disk's nearly full.** One notification when free space runs low. Once, not a nag.
        - A change with no lead-in, and `code` and *emphasis* in it.

        As always, nothing moves until you say.
        """
        func icons(dark: Bool) -> some View {
            HStack(spacing: 28) {
                ForEach(Array([(nil, false), (nil, true), (LostProperty.santa, true)].enumerated()), id: \.offset) { _, pair in
                    Image(nsImage: CrabIcon.menuBar(wearing: pair.0, dot: pair.1))
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 96, height: 64)
                }
            }
            .padding(20)
            .background(dark ? Color(white: 0.16) : Color(white: 0.93))
        }
        func window(_ notes: ReleaseNotes?) -> some View {
            WhatsNewView(notes: notes, version: "0.19.0")
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        // The parcel on the street: the van coming, the toss, sat on the wall (shut, glinting, at
        // night in the snow, with the crate and extras out), and opened.
        func street(_ width: Double, hour: Int = 11, elapsed: Double?, open: Bool = false, t: Double = 12.3,
                    almanac: Almanac = Almanac(season: .summer, occasion: nil, weather: .clear), crate: Int = 0, extras: Int = 0,
                    caption: String) -> some View {
            let safeties: [Safety] = [.safe, .safe, .safe, .safe, .safe, .review, .review, .review, .review, .review, .caution]
            let layout = StreetLayout(width: width, binCount: safeties.count)
            let bins = safeties.enumerated().map { StreetScene.Bin(safety: $1, level: [4, 2, 3, 1, 2, 3, 2, 3, 0, 2, 1][$0], open: false,
                                                                  selected: false, bags: [3, 1, 2, 0, 1, 2, 1, 2, 0, 1, 0][$0]) }
            let middle = (layout.cols - layout.crabCols) / 2
            let scene = StreetScene(layout: layout, t: t, frozen: false, hour: hour, almanac: almanac, life: false, bins: bins,
                                    crabX: middle, crabMood: open ? .happy : .idle, crabWalking: false,
                                    speech: open ? Voice.parcelOpened("0.19.0") : "", typed: open ? 999 : 0, lorryElapsed: nil,
                                    crate: crate, extras: extras, parcelElapsed: elapsed, parcelOpen: open)
            return VStack(alignment: .leading, spacing: 2) {
                Text("\(Int(width)) pt, \(caption)").font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                Canvas { ctx, _ in scene.draw(&ctx) }.frame(width: width, height: StreetView.sceneHeight)
            }
        }
        let drop940 = ParcelDrop(streetCols: StreetLayout(width: 940, binCount: 11).cols)
        let streets = VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                street(940, elapsed: drop940.driveIn * 0.55, caption: "the van on its way")
                street(940, elapsed: drop940.driveIn + ParcelDrop.toss * 0.5, caption: "the toss")
            }
            HStack(alignment: .top, spacing: 12) {
                street(940, elapsed: 1_000, t: 3.5, caption: "on the wall, glinting")
                street(940, elapsed: 1_000, open: true, caption: "opened")
            }
            HStack(alignment: .top, spacing: 12) {
                street(560, hour: 22, elapsed: 1_000, almanac: Almanac(season: .winter, occasion: nil, weather: .snow),
                       crate: 2, extras: 5, caption: "night, snow, crate and extras out")
                street(560, hour: 15, elapsed: drop940.driveIn + 0.1, crate: 2, caption: "narrow, parked")
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) { icons(dark: false); icons(dark: true) }
            streets
            HStack(alignment: .top, spacing: 16) { window(ReleaseNotes.parse(sample)); window(nil) }
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
        let base = url.deletingPathExtension().path
        Snapshot.write(sheet, to: URL(fileURLWithPath: base + ".png"), appearance: .aqua)
        Snapshot.write(sheet, to: URL(fileURLWithPath: base + "-dark.png"), appearance: .darkAqua)
    }
}
