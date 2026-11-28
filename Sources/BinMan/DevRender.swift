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
        let home = FileManager.default.homeDirectoryForCurrentUser
        // In-memory keep list (the model isn't persisted), so nothing real changes.
        app.model.kerb.keep(home.appendingPathComponent("Downloads/Taxes 2019"))
        app.model.kerb.keep(home.appendingPathComponent("Movies/Wedding raw footage"))
        app.model.kerb.forgetUndo()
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
            }
            VStack(alignment: .leading, spacing: 16) {
                tab("Keep list", KeepListSettings())
                tab("General", GeneralSettingsView().frame(height: 640))
                tab("Memory", MemorySettingsView().frame(height: 380))
            }
            tab("Scanning", ScanningSettings().frame(height: 1180))
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
        Snapshot.write(sheet, to: url)
    }

    static func menuBar(to url: URL) {
        let full = AppModel(persist: false)
        full.settings.binDay.enabled = true
        let (kerb, hauls) = KerbRender.sampleKerb()
        full.model.kerb.loadSample(kerb: kerb, hauls: hauls, restorable: [])
        full.model.speech = Voice.binDayWaiting(count: kerb.count, bytes: kerb.totalBytes)

        let empty = AppModel(persist: false)
        empty.model.speech = "Kerb's empty. Tick something and I'll carry it out."

        func panel(_ app: AppModel) -> some View {
            MenuBarView()
                .environment(app)
                .environment(app.model)
                .environment(app.memory)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        let sheet = HStack(alignment: .top, spacing: 16) {
            panel(full)
            panel(empty)
        }
        .padding(16)
        .background(Color(nsColor: .underPageBackgroundColor))
        Snapshot.write(sheet, to: url)
    }
}
