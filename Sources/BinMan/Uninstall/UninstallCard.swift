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
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Uninstall \(session.appName)")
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

    private var runningBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            Text(session.quitting == .asking ? "Asked \(session.appName) to quit…"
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
        let leftAlone = session.plan?.leftAlone ?? []
        if groups.isEmpty && leftAlone.isEmpty {
            Text("Nothing of it anywhere else in your Library. Just the app.")
                .foregroundStyle(.secondary)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groups, id: \.kind) { group in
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
                    if !leftAlone.isEmpty { leftAloneSection(leftAlone) }
                }
                .padding(.trailing, 6)
            }
            // A sheet sizes itself to its content, and a scroll view has no height of its own:
            // ask for what the rows need, up to a limit, then scroll.
            .frame(height: min(330, estimatedHeight(groups: groups, leftAlone: leftAlone)))
        }
    }

    private func estimatedHeight(groups: [(kind: LeftoverKind, items: [Leftover])], leftAlone: [LeftAlone]) -> Double {
        let rows = groups.reduce(0.0) { $0 + 24 + Double($1.items.count) * 38 } + Double(max(0, groups.count - 1)) * 10
        let left = leftAlone.isEmpty ? 0 : 30 + Double(leftAlone.count) * 40 + (leftAlone.contains { !$0.shared } ? 18 : 0)
        return rows + left + 8
    }

    private func row(_ item: Leftover) -> some View {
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
            if session.phase == .ready, session.plan?.items.contains(where: \.kind.isSettings) == true {
                Toggle("Keep its settings", isOn: Binding(get: { session.keptSettings }, set: { _ in session.toggleKeepSettings() }))
                    .toggleStyle(.checkbox)
                    .help("Leave its preferences, Application Support and containers, for if you put it back on later")
            }
            Spacer()
            if session.phase == .ready {
                Text("Total \(session.total.sizeLabel)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Total: \(session.total.sizeLabel)")
            }
            if case .ready = session.phase {
                Button("Not now") { model.dismissUninstall() }
                    .keyboardShortcut(.cancelAction)
                Button("Put it all on the kerb") { model.putOutUninstall() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(session.isRunning || model.isBinning)
                    .help("The app and what's ticked go on the kerb as one group. Nothing moves until collection, and it can all be put back.")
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
