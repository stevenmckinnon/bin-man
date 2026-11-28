import AppKit
import BinManCore
import SwiftUI

/// The uninstall card: the app, what he found that belongs to it, and one plain choice. Native
/// controls under a strip in the street's paper-and-ink style, so it reads as his and stays clear.
/// Everything is reachable from the keyboard: Tab through the ticks, Space toggles, Return puts it
/// out, Esc says not now.
struct UninstallCard: View {
    @Environment(BinManModel.self) private var model
    let session: UninstallSession

    static let width: Double = 600

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                appRow
                switch session.phase {
                case .looking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Having a look round the house…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 80)
                case .refused(let refusal):
                    refusedBox(refusal)
                case .ready:
                    if session.appStays { appStaysBox }
                    if session.isRunning { runningBanner }
                    contents
                }
            }
            .padding(16)
            Divider()
            footer
        }
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand { model.dismissUninstall() }
        // Back from System Settings: look again, so a newly granted Full Disk Access shows at once.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if session.plan?.items.contains(where: { $0.hold == .needsFullDiskAccess }) == true { model.recheckUninstall() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(session.appStays ? "Leftovers of \(session.appName)" : "Uninstall \(session.appName)")
    }

    // MARK: Header: him and his line

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            CrabView(mood: session.isRunning || isRefused ? .worried : .idle, still: true, roomForProps: false)
                .frame(width: 66, height: 44)
                .accessibilityHidden(true)
            Text(session.line.isEmpty ? " " : session.line)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(hex: 0x1C171A))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PixelPanel(border: 2, paper: Color(hex: 0xFFF6E0), ink: Color(hex: 0x1C171A)))
                .accessibilityLabel("The Bin Man says: \(session.line)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(hex: 0x86D0F3).opacity(0.35))
    }

    private var isRefused: Bool { if case .refused = session.phase { true } else { false } }

    // MARK: The app

    private var appRow: some View {
        let path = session.plan?.app.path ?? session.url.path
        return HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(session.appName).font(.title3.weight(.semibold))
                    if let version = session.plan?.app.version {
                        Text(version).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Text(Self.display(path))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
                HStack(spacing: 6) {
                    if let plan = session.plan {
                        Text(plan.appBytes.sizeLabel).monospacedDigit()
                        Text("·")
                        if let opened = plan.lastOpened {
                            Text("last opened \(opened, format: .relative(presentation: .named))")
                        } else {
                            Text("last opened: not known")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show \(session.appName) in Finder")
        }
    }

    private func refusedBox(_ refusal: UninstallRefusal) -> some View {
        Label {
            Text(refusal.reason)
        } icon: {
            Image(systemName: "hand.raised")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Not uninstalled: \(refusal.reason)")
    }

    /// The leftovers-only tidy: why the app stays, what clearing does, and Finder for the app.
    private var appStaysBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text("I can't move this one myself: macOS wants an administrator for that. I can clear what it's left in your Library, and you can drag the app to the Trash in Finder.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lock.shield")
            }
            HStack {
                Text("The app stays installed. Clearing these resets it to fresh.")
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Show in Finder") {
                    if let path = session.plan?.app.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                }
                .help("Show the app in Finder, to drag it to the Trash yourself")
                .accessibilityLabel("Show \(session.appName) in Finder")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    private var runningBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            Text(session.quitting == .asking ? "Asked \(session.appName) to quit…"
                 : session.appStays ? "\(session.appName) is open. It has to quit before its files can go."
                 : "\(session.appName) is open. It has to quit before it can go on the kerb.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Ask it to quit") { model.askUninstallAppToQuit() }
                .disabled(session.quitting == .asking)
                .help("Asks it to quit the normal way, so it can offer to save first. Never forced.")
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: What goes with it

    @ViewBuilder
    private var contents: some View {
        let groups = session.groups
        let data = session.dataGroups
        let leftAlone = session.plan?.leftAlone ?? []
        if groups.isEmpty && data.isEmpty && leftAlone.isEmpty {
            Text(session.appStays ? "It's left nothing in your Library. Just the app, which Finder can bin."
                 : "Nothing of it anywhere else in your Library. Just the app.")
                .foregroundStyle(.secondary)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groups, id: \.kind) { group in kindSection(group) }
                    if !data.isEmpty { dataSection(data) }
                    if !leftAlone.isEmpty { leftAloneSection(leftAlone) }
                }
                .padding(.trailing, 6)
            }
            // A sheet sizes itself to its content, and a scroll view has no height of its own:
            // ask for what the rows need, up to a limit, then scroll.
            .frame(height: min(300, estimatedHeight(groups: groups, data: data, leftAlone: leftAlone)))
            // The data switch never scrolls out of sight: whether the data goes is the big decision.
            if !data.isEmpty { dataControl }
        }
    }

    private var dataControl: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Its data: \(session.dataBytes.sizeLabel)").font(.callout.weight(.semibold))
                Text(session.removesData ? "Going too. It can still be put back from the Trash."
                     : "Stays where it is unless you say: what you made or set up in it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if session.dataItems.contains(where: { $0.confidence == .confident && $0.hold == nil }) {
                Toggle("Also remove its data", isOn: Binding(get: { session.removesData }, set: { session.setRemovesData($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Tick the data that's clearly this app's. Name-only matches stay as they are.")
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func kindSection(_ group: (kind: LeftoverKind, items: [Leftover])) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(group.kind.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(group.items.reduce(Int64(0)) { $0 + $1.bytes }.sizeLabel)
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(group.items) { item in row(item) }
        }
    }

    /// What the user made or set up in the app: its own heading, its total, and the one switch.
    private func dataSection(_ data: [(kind: LeftoverKind, items: [Leftover])]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Its data: what you made or set up in it").font(.subheadline.weight(.semibold))
                Spacer()
                Text(session.dataBytes.sizeLabel).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(data, id: \.kind) { group in
                Text(group.kind.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 2)
                ForEach(group.items) { item in row(item) }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func estimatedHeight(groups: [(kind: LeftoverKind, items: [Leftover])], data: [(kind: LeftoverKind, items: [Leftover])],
                                 leftAlone: [LeftAlone]) -> Double {
        let rows = groups.reduce(0.0) { $0 + 24 + $1.items.reduce(0.0) { $0 + ($1.hold == nil ? 38 : 74) } } + Double(max(0, groups.count - 1)) * 10
        let dataHeight = data.isEmpty ? 0 : 44 + data.reduce(0.0) { $0 + 20 + $1.items.reduce(0.0) { $0 + ($1.hold == nil ? 38 : 74) } }
        let left = leftAlone.isEmpty ? 0 : 30 + Double(leftAlone.count) * 40 + (leftAlone.contains { !$0.shared } ? 18 : 0)
        return rows + dataHeight + left + 8
    }

    @ViewBuilder
    private func row(_ item: Leftover) -> some View {
        if let hold = item.hold { heldRow(item, hold) } else { tickRow(item) }
    }

    /// Found, but he can't move it: why, and what would help. Never ticked.
    private func heldRow(_ item: Leftover, _ hold: HoldReason) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: hold == .needsFullDiskAccess ? "lock.shield" : "lock").foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Text(hold.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if hold == .needsFullDiskAccess {
                        Button("Open System Settings") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                            .help("Privacy & Security › Full Disk Access: switch Bin Man on, then come back")
                        Button("Check again") { model.recheckUninstall() }
                            .help("Look again, now that you've changed the setting")
                    }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                        .buttonStyle(.link)
                }
                .controlSize(.small)
            }
            Spacer(minLength: 4)
            Text(item.bytes.sizeLabel).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.leading, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.name), \(item.kind.title): \(hold.explanation)")
    }

    private func tickRow(_ item: Leftover) -> some View {
        let on = Binding(get: { session.ticked.contains(item.path) }, set: { _ in session.toggle(item.path) })
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Toggle(isOn: on) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(.callout, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if item.confidence == .possible {
                            Text("might be this app's")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.yellow.opacity(0.25), in: Capsule())
                        }
                    }
                    Text(item.evidence)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .toggleStyle(.checkbox)
            .help(item.path)
            .accessibilityLabel("\(item.name), \(item.kind.title), \(item.bytes.sizeLabel)\(item.confidence == .possible ? ", might be this app's" : "")")
            Spacer(minLength: 4)
            Text(item.bytes.sizeLabel).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show \(item.name) in Finder")
        }
        .padding(.leading, 4)
    }

    private func leftAloneSection(_ left: [LeftAlone]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Left alone").font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if left.contains(where: { !$0.shared }) {
                Text("Passwords, profiles and anything private stay put, whatever app they came with.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(left) { item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: item.shared ? "person.2" : "lock").foregroundStyle(.secondary).frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text((item.path as NSString).lastPathComponent)
                            .font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Text(item.why).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .help(item.path)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 4)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if session.phase == .ready, !session.dataLeftBehind.isEmpty, !session.dataItems.isEmpty {
                Text("Its data stays: \(session.dataLeftBehind.reduce(Int64(0)) { $0 + $1.bytes }.sizeLabel)")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Its data stays: \(session.dataLeftBehind.reduce(Int64(0)) { $0 + $1.bytes }.sizeLabel)")
            }
            Spacer()
            if session.phase == .ready {
                Text("\(session.appStays ? "Clearing" : "Total") \(session.total.sizeLabel)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(session.appStays ? "Clearing" : "Total"): \(session.total.sizeLabel)")
            }
            if case .ready = session.phase {
                Button("Not now") { model.dismissUninstall() }
                    .keyboardShortcut(.cancelAction)
                Button(session.appStays ? "Put its leftovers on the kerb" : "Put it on the kerb") { model.putOutUninstall() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(session.isRunning || model.isBinning || (session.appStays && session.ticked.isEmpty))
                    .help(session.appStays ? "What's ticked goes on the kerb as one group. The app stays installed."
                          : "The app and what's ticked go on the kerb as one group. Nothing moves until collection, and it can all be put back.")
            } else {
                Button(isRefused ? "OK" : "Cancel") { model.dismissUninstall() }
                    .keyboardShortcut(isRefused ? .defaultAction : .cancelAction)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    static func display(_ path: String) -> String {
        let home = AppPaths.home.path
        return path.hasPrefix(home + "/") ? "~/" + path.dropFirst(home.count + 1) : path
    }
}
