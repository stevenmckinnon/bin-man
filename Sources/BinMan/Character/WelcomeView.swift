import AppKit
import BinManCore
import SwiftUI

/// The first-run welcome, on the street itself: he introduces himself, explains the deal, walks
/// through the permissions honestly, checks for head office and offers a bin day. Skippable at
/// every step; remembered when done; replayable from Settings.
struct WelcomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @Environment(Notifier.self) private var notifier

    enum Step: Int, CaseIterable {
        case hello, deal, folders, fullDisk, headOffice, binDay, done
    }

    let step: Step
    /// Renders pin the live checks.
    var fullDiskOverride: Bool?
    var claudeOverride: Bool?

    @State private var fullDisk = FullDiskAccess.granted()
    @State private var claudeFound: Bool?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CrabView(mood: mood)
                .frame(width: 120, height: 100)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text(line)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                details
                Spacer(minLength: 0)
                footer
            }
        }
        .padding(16)
        .frame(width: 640, height: 236, alignment: .topLeading)
        .background(Color(hex: 0xFFF8E7), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(hex: 0x24252B), lineWidth: 3))
        .foregroundStyle(Color(hex: 0x24252B))
        .environment(\.colorScheme, .light)
        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
        .task(id: step) { await watch() }
        .accessibilityElement(children: .contain)
    }

    private var mood: CrabMood {
        switch step {
        case .hello: .waving
        case .deal: .clipboard
        case .folders: .glancing
        case .fullDisk: (fullDiskOverride ?? fullDisk) ? .happy : .idle
        case .headOffice: .onRadio
        case .binDay: .whistling
        case .done: .happy
        }
    }

    private var line: String {
        typealias W = Voice.Welcome
        switch step {
        case .hello: return W.hello()
        case .deal: return W.deal
        case .folders: return W.folders
        case .fullDisk: return W.fullDiskAccess
        case .headOffice:
            switch claudeOverride ?? claudeFound {
            case true?: return W.headOfficeFound
            case false?: return W.headOfficeMissing
            case nil: return "Checking for head office…"
            }
        case .binDay: return W.binDay
        case .done: return W.done
        }
    }

    @ViewBuilder private var details: some View {
        switch step {
        case .hello:
            Text("A minute of your time, then we'll have a look round. You can skip this whenever you like.")
                .font(.callout).foregroundStyle(.secondary)
        case .deal:
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(Voice.Welcome.dealBeats.enumerated()), id: \.offset) { i, beat in
                    VStack(alignment: .leading, spacing: 3) {
                        Label(beat.0, systemImage: ["eye", "checkmark.square", "trash"][i]).font(.callout.weight(.semibold))
                        Text(beat.1).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .folders:
            Label("He only reads names, sizes and dates. Never what's inside a file.", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        case .fullDisk:
            let on = fullDiskOverride ?? fullDisk
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(on ? Color.green : Color.secondary)
                Text(on ? Voice.Welcome.fullDiskOn : Voice.Welcome.fullDiskOff)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !on {
                    Button("Open System Settings") { FullDiskAccess.openSettings() }
                }
            }
        case .headOffice:
            if (claudeOverride ?? claudeFound) == false {
                VStack(alignment: .leading, spacing: 3) {
                    Text("To add it later: install Claude Code from claude.com/claude-code, run `claude` once in Terminal to sign in, then come back.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Link("How to install Claude Code", destination: URL(string: "https://claude.com/claude-code")!)
                        .font(.caption)
                }
            } else {
                Text("Ask me anything with ⌘/. Head office sees names, sizes and dates only, and can't move a thing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .binDay:
            VStack(alignment: .leading, spacing: 6) {
                if settings.binDay.enabled {
                    Label("Bin day: \(settings.nextCollectionWords() ?? "set"). Change it any time in Settings.", systemImage: "calendar")
                        .font(.callout)
                } else {
                    Text("It asks before it collects, unless you tell it otherwise. macOS will ask about notifications so I can knock.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .done:
            Text("I'll start with a look round. macOS may ask about your folders now.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack {
            HStack(spacing: 5) {
                ForEach(Step.allCases, id: \.self) { s in
                    Rectangle()
                        .fill(s == step ? Color(hex: 0x24252B) : Color(hex: 0x24252B).opacity(0.2))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Spacer()
            if step != .done {
                Button("Skip") { app.finishWelcome() }
                    .buttonStyle(.link)
                    .keyboardShortcut(.cancelAction)
            }
            if step.rawValue > 0, step != .done {
                Button("Back") { app.welcomeStep = Step(rawValue: step.rawValue - 1) }
            }
            primary
        }
        .controlSize(.regular)
    }

    @ViewBuilder private var primary: some View {
        switch step {
        case .binDay where !settings.binDay.enabled:
            Button("Not now") { next() }
            Button("Thursdays at 9:00") {
                settings.binDay.enabled = true
                if notifier.status == .notDetermined { Task { await notifier.requestAuthorization() } }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        case .done:
            Button("Let's go") { app.finishWelcome() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        default:
            Button(step == .hello ? "Go on then" : "Next") { next() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func next() {
        app.welcomeStep = Step(rawValue: step.rawValue + 1)
    }

    /// Live checks while a step is showing: Full Disk Access (it changes in System Settings while
    /// we wait) and whether `claude` is installed.
    private func watch() async {
        switch step {
        case .fullDisk:
            while !Task.isCancelled {
                fullDisk = FullDiskAccess.granted()
                try? await Task.sleep(for: .seconds(1.5))
            }
        case .headOffice:
            claudeFound = await Task.detached(priority: .userInitiated) { ClaudeCLI.locate() != nil }.value
        default:
            break
        }
    }
}

/// Whether Bin Man has Full Disk Access, checked the usual way: macOS only lets an app open its
/// privacy database with that permission. Opened for reading and closed at once; nothing is read.
enum FullDiskAccess {
    static func granted() -> Bool {
        let home = AppPaths.home
        let db = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path
        guard let handle = FileHandle(forReadingAtPath: db) else { return false }
        try? handle.close()
        return true
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
