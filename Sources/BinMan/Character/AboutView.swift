import AppKit
import BinManCore
import SwiftUI

/// Bin Man ▸ About Bin Man: him, the version, and what you've hauled together.
struct AboutView: View {
    @Environment(BinManModel.self) private var model

    var body: some View {
        let lifetime = model.kerb.history.lifetime
        VStack(spacing: 10) {
            CrabView(mood: .waving)
                .frame(width: 168, height: 140)
                .accessibilityHidden(true)
            Text("Bin Man").font(.title.weight(.semibold))
            Text(Self.version)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Divider().frame(width: 220)
            VStack(spacing: 3) {
                Text(lifetime.bytes > 0 ? lifetime.bytes.bytesString : "Nothing yet")
                    .font(.title2.monospacedDigit().weight(.medium))
                Text(lifetime.hauls > 0 ? "hauled in \(lifetime.hauls) collection\(lifetime.hauls == 1 ? "" : "s"), \(lifetime.items.formatted()) thing\(lifetime.items == 1 ? "" : "s")" : "hauled so far")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("“\(Voice.aboutLine(lifetime: lifetime.bytes))”")
                .font(.callout)
                .italic()
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
            Text("Everything goes to the Trash first, and can be put back.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            UpdateLine()
        }
        .padding(24)
        .frame(width: 340)
    }

    static var version: String { Updater.versionText }
}

/// About's last line: where updates stand, and a way to check. Nothing in a development build
/// beyond saying updates are off.
private struct UpdateLine: View {
    private let updater = Updater.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 6) {
            Divider().frame(width: 220)
            Text(updater.statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if WhatsNewNotes.current != nil {
                    Button("What's New") {
                        openWindow(id: "whatsNew")
                        NSApp.activate()
                    }
                }
                if updater.isAvailable {
                    Button(updater.waitingVersion == nil ? "Check for Updates…" : "Show Update…") { updater.checkNow() }
                        .disabled(!updater.canCheck)
                }
            }
            .controlSize(.small)
        }
    }
}

/// Bin Man ▸ Check for Updates… (only in the released app). Its own view, so watching whether a
/// check is possible updates this one item and never makes SwiftUI rebuild the whole menu.
struct CheckForUpdatesMenuItem: View {
    private let updater = Updater.shared

    var body: some View {
        if updater.isAvailable {
            Button("Check for Updates…") { updater.checkNow() }
                .disabled(!updater.canCheck)
        }
    }
}

/// Replaces the standard About item so it opens ours.
struct AboutMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Bin Man") {
            openWindow(id: "about")
            NSApp.activate()
        }
    }
}

/// The app's menus: our About in place of the standard one, and Help opening the guide.
/// Deliberately reads no observable state, so nothing it shows can make SwiftUI rebuild the
/// main menu over and over.
struct BinManCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            AboutMenuItem()
            WhatsNewMenuItem()
            CheckForUpdatesMenuItem()
        }
        // The main actions, with their shortcuts, where people look for them.
        CommandGroup(after: .newItem) {
            Button("Scan Again") { AppModel.shared?.scanFromMenu() }
                .keyboardShortcut("r")
            Button("Put Out Everything Safe") { AppModel.shared?.model.putOutEverythingSafe() }
            Divider()
            Button("Uninstall an App…") { AppModel.shared?.chooseAppToUninstall() }
        }
        CommandGroup(after: .pasteboard) {
            DeselectAllMenuItem()
        }
        CommandGroup(before: .sidebar) {
            Button("Show or Hide the Bin Man Chat") { AppModel.shared?.toggleChatFromMenu() }
                .keyboardShortcut("/", modifiers: .command)
            Button("Weigh-In: What’s Eating My Disk?") { AppModel.shared?.toggleWeighIn() }
                .keyboardShortcut("d", modifiers: .command)
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Bin Man Help") { HelpBook.open() }
        }
    }
}

/// The README, shipped inside the app, opened in TextEdit (a plain reader everyone has).
enum HelpBook {
    static var url: URL? {
        if let bundled = Bundle.main.url(forResource: "README", withExtension: "md") { return bundled }
        #if DEBUG
        // Development builds: the repository's copy. (Debug only, so a release binary doesn't
        // carry the path of the folder it was built in.)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../README.md").standardizedFileURL
        return FileManager.default.fileExists(atPath: repo.path) ? repo : nil
        #else
        return nil
        #endif
    }

    static func open() {
        guard let url else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        if let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: configuration)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
