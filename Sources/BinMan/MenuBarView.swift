import AppKit
import BinManCore
import SwiftUI

/// The menu bar glance: the crab, free space, the kerb, bin day and the last haul, with the main
/// actions. Files dropped on it go on the kerb.
struct MenuBarView: View {
    @Environment(AppModel.self) private var app
    @Environment(BinManModel.self) private var model
    @Environment(MemoryStore.self) private var memory
    @State private var confirming = false
    @State private var dropTargeted = false

    var body: some View {
        let kerb = model.kerb.kerb
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                CrabView(mood: model.mood)
                    .frame(width: 66, height: 44)
                    .contentShape(Rectangle())
                    .onTapGesture { model.poke() }
                    .accessibilityLabel("The Bin Man")
                    .accessibilityAddTraits(.isButton)
                Text(model.speech)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                if let disk = model.disk {
                    row("Free space", "\(disk.available.bytesString) of \(disk.total.bytesString)")
                }
                row("On the kerb", kerb.isEmpty ? "Nothing" : "\(kerb.count) item\(kerb.count == 1 ? "" : "s") · \(kerb.totalBytes.bytesString)")
                GridRow {
                    Text("Bin day").foregroundStyle(.secondary)
                    TimelineView(.everyMinute) { _ in
                        if let words = app.settings.nextCollectionWords() {
                            Text(words.capitalizedFirstLetter)
                        } else {
                            Button("Set one…") { app.showSettings(.binDay) }
                                .buttonStyle(.link)
                        }
                    }
                }
                row("Last haul", lastHaul)
                MemoryGlanceRows()
            }
            .font(.callout)
            .monospacedDigit()

            Divider()

            if confirming {
                VStack(alignment: .leading, spacing: 8) {
                    Text(CollectConfirmation.title(kerb)).font(.headline)
                    Text(CollectConfirmation.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Cancel", role: .cancel) { confirming = false }
                            .keyboardShortcut(.cancelAction)
                        Button(CollectConfirmation.confirm) {
                            confirming = false
                            Task { await model.collect() }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(kerb.isEmpty || model.isBinning)
                    }
                }
            } else {
                HStack {
                    Button("Scan") {
                        Task { await model.scan() }
                    }
                    .disabled(model.isScanning || model.isBinning)
                    Button("Collect now") {
                        confirming = true
                    }
                    .disabled(kerb.isEmpty || model.isBinning)
                    .help("Take everything on the kerb to the Trash")
                    Spacer()
                    Button("Open Bin Man") { app.showMainWindow() }
                        .buttonStyle(.borderedProminent)
                }
            }

            HStack {
                Button("Settings…") { app.showSettings() }
                Button("Shelf") { app.showMainWindow(route: .shelf) }
                if Updater.shared.isAvailable {
                    Button("Updates…") { Updater.shared.checkNow() }
                        .disabled(!Updater.shared.canCheck)
                        .help("Check for Updates…")
                        .accessibilityLabel("Check for Updates")
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.link)
            .font(.caption)
            Text("Drop files here to put them out")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(14)
        .frame(width: 320)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            FileDrop.load(providers) { urls in Task { await model.drop(urls) } }
            return true
        }
        .background(ActionBridge())
        .onChange(of: model.kerb.kerb.isEmpty) { if model.kerb.kerb.isEmpty { confirming = false } }
        // Counted only while it's showing: the glance is the other place memory is looked at.
        .onAppear { memory.glanceOpen = true }
        .onDisappear { memory.glanceOpen = false }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(1)
        }
    }

    private var lastHaul: String {
        guard let haul = model.kerb.latestHaul else { return "None yet" }
        let when = RelativeDateTimeFormatter().localizedString(for: haul.date, relativeTo: .now)
        return "\(haul.totalBytes.bytesString), \(when)"
    }
}

/// The status item: the crab, which also lends `openWindow`/`openSettings` to the app so
/// notifications can open the window even when it's never been shown this session.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Image(nsImage: app.model.wearsHat ? CrabIcon.menuBarHat : CrabIcon.menuBar)
            .background(ActionBridge())
    }
}
