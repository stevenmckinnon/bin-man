import BinManCore
import SwiftUI

/// The bottom bar: what's on the kerb, a way to review it, the history, and "Collect now".
struct KerbBar: View {
    @Environment(BinManModel.self) private var model
    @Environment(AppModel.self) private var app
    @Binding var confirm: Bool
    @State private var showReview = false
    @State private var showHauls = false
    @State private var showShelf = false
    /// Chosen once, so the line doesn't change every time the bar redraws.
    @State private var emptyLine = Voice.kerbEmpty()

    var body: some View {
        let kerb = model.kerb.kerb
        HStack(spacing: 12) {
            if kerb.isEmpty {
                Text(emptyLine)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(emptyLine)
            } else {
                Text("On the kerb: \(kerb.count) item\(kerb.count == 1 ? "" : "s") · \(kerb.totalBytes.bytesString)")
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                // Uninstalls are named on the bar: an app going out is worth knowing at a glance.
                let groups = kerb.uninstallGroups
                if !groups.isEmpty {
                    Label(groups.count == 1 ? groups[0].title : "\(groups.count) uninstalls", systemImage: "shippingbox")
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.secondary)
                        .help(groups.map(\.title).joined(separator: ", "))
                        .accessibilityLabel(groups.map(\.title).joined(separator: ", "))
                }
                Button("Review") { showReview.toggle() }
                    .popover(isPresented: $showReview, arrowEdge: .top) {
                        KerbReview().environment(model)
                    }
                    .help("See what's on the kerb and take things back in")
                    .fixedSize()
            }
            Spacer(minLength: 8)
            // The rest gives way as the window narrows (the chat pane takes room too): first the
            // collection day goes, then Hauls and Shelf lose their words. Collect now never does.
            ViewThatFits(in: .horizontal) {
                trailing(showsSchedule: true, compact: false)
                trailing(showsSchedule: false, compact: false)
                trailing(showsSchedule: false, compact: true)
            }
            .layoutPriority(1)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .onChange(of: kerb.isEmpty) { emptyLine = Voice.kerbEmpty(model.almanac.occasion) }
        // Its first line, and a fresh one when the decorations go up or come down.
        .onChange(of: model.almanac.occasion, initial: true) { emptyLine = Voice.kerbEmpty(model.almanac.occasion) }
        .onChange(of: model.route) {
            // A notification asked for this. The review only exists when something's out.
            switch model.route {
            case .kerb: if !kerb.isEmpty { showReview = true }
            case .hauls: showHauls = true
            case .shelf: showShelf = true
            case nil: return
            }
            model.route = nil
        }
    }

    private func trailing(showsSchedule: Bool, compact: Bool) -> some View {
        let kerb = model.kerb.kerb
        return HStack(spacing: 12) {
            if showsSchedule { NextCollection() }

            if let kept = model.kerb.lastKept {
                HStack(spacing: 4) {
                    Text(compact ? "Kept" : "Keeping “\(kept.name)”")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Button("Undo") { model.undoKeep() }
                        .buttonStyle(.link)
                }
                .font(.caption)
                .frame(maxWidth: compact ? 90 : 260)
            }

            Color.clear.frame(width: 4, height: 1)

            if model.kerb.canPutBackLatest, let haul = model.kerb.latestHaul, !model.isBinning {
                Button {
                    Task { await model.putBack(haul.id) }
                } label: {
                    Label("Put it back", systemImage: "arrow.uturn.backward")
                        .labelStyle(compact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
                }
                .disabled(model.kerb.isPuttingBack)
                .help("Move the last haul (\(haul.totalBytes.bytesString)) out of the Trash, back where it was")
            }

            Button {
                showHauls.toggle()
            } label: {
                Label("Hauls", systemImage: "clock.arrow.circlepath")
                    .labelStyle(compact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            }
            .popover(isPresented: $showHauls, arrowEdge: .top) {
                HaulsList().environment(model)
            }
            .help(model.lifetimeBinned > 0 ? "Hauls. Lifetime: \(model.lifetimeBinned.bytesString)" : "Hauls: what's been collected")

            Button {
                showShelf.toggle()
            } label: {
                Label("Shelf", systemImage: "trophy")
                    .labelStyle(compact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            }
            .popover(isPresented: $showShelf, arrowEdge: .top) {
                ShelfView().environment(model)
            }
            .help("The trophy shelf")

            Button {
                confirm = true
            } label: {
                Label("Collect now", systemImage: "truck.box")
                    .padding(.horizontal, compact ? 0 : 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(kerb.isEmpty || model.isBinning)
            .help("Take everything on the kerb to the Trash")
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Lets a label switch between styles without changing the view's type.
private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(Label($0).labelStyle(style)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

/// "Collection: Thursday 9:00", or a quiet way to set one. Both open the Bin day settings.
private struct NextCollection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        // Redrawn each minute so "today" becomes "tomorrow" without anyone touching anything.
        TimelineView(.everyMinute) { _ in
            if let words = app.settings.nextCollectionWords(.short) {
                Button {
                    app.showSettings(.binDay)
                } label: {
                    Label("Collection: \(words)", systemImage: "calendar")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.link)
                .foregroundStyle(.secondary)
                .help("Bin day settings")
            } else {
                Button("Set a bin day") { app.showSettings(.binDay) }
                    .buttonStyle(.link)
                    .foregroundStyle(.secondary)
                    .help("Pick a day for the lorry to come each week")
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// Everything on the kerb, grouped by bin, each removable.
struct KerbReview: View {
    @Environment(BinManModel.self) private var model
    @State private var emptyLine = Voice.kerbEmpty()

    var body: some View {
        let kerb = model.kerb.kerb
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("On the kerb").font(.headline)
                Spacer()
                Text("\(kerb.count) · \(kerb.totalBytes.bytesString)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            Divider()
            if kerb.isEmpty {
                Text(emptyLine)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else {
                List {
                    // Each uninstall as one group: the app first, then what goes with it.
                    ForEach(kerb.uninstallGroups) { group in
                        Section {
                            ForEach(group.items) { item in
                                KerbReviewRow(item: item)
                            }
                        } header: {
                            HStack {
                                Text(group.title)
                                Spacer()
                                Text(group.totalBytes.sizeLabel).monospacedDigit()
                                Button("Take back in") { model.kerb.takeInGroup(group.groupID); model.speech = Voice.takenBackIn }
                                    .buttonStyle(.link)
                                    .disabled(model.isBinning)
                                    .help("Take the app and everything with it back in")
                                    .accessibilityLabel("Take \(group.title) back in")
                            }
                            .accessibilityElement(children: .contain)
                        }
                    }
                    ForEach(model.kerb.bins.filter { $0.id != KerbStore.uninstallBinID && !kerb.items(inBin: $0.id).isEmpty }) { bin in
                        Section {
                            ForEach(kerb.items(inBin: bin.id)) { item in
                                KerbReviewRow(item: item)
                            }
                        } header: {
                            HStack {
                                Text(bin.name)
                                Spacer()
                                Text((kerb.bytesByBin[bin.id] ?? 0).sizeLabel).monospacedDigit()
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 160, maxHeight: 380)
                Divider()
                HStack {
                    Button("Take everything back in") {
                        model.kerb.clear()
                        model.speech = Voice.takenBackIn
                    }
                    .disabled(model.isBinning)
                    Spacer()
                    if !kerb.stuck.isEmpty {
                        Button("Copy details") { StuckDetails.copy(kerb.stuck) }
                            .help("Copy what went wrong, to paste into a bug report")
                    } else {
                        Text("Nothing has moved yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 420)
    }
}

private struct KerbReviewRow: View {
    @Environment(BinManModel.self) private var model
    let item: KerbItem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            mainRow
            if let problem = item.lastProblem { StuckReason(item: item, problem: problem) }
        }
    }

    private var mainRow: some View {
        let app = item.uninstall == nil ? model.names.name(ofPath: item.path) : nil
        return HStack(spacing: 8) {
            Image(nsImage: app.map { AppIcons.icon($0.appPath, folder: item.path) } ?? NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(app?.title ?? item.name).lineLimit(1).truncationMode(.middle)
                if app != nil {
                    Text(item.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                switch item.origin {
                case .proposal(let title):
                    Text("From head office: \(title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .dropped:
                    Text("You dropped this on Bin Man")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .uninstall(let tag):
                    Text(tag.role == .app ? "The app itself" : tag.kind?.title ?? "Goes with it")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .scan:
                    EmptyView()
                }
            }
            .help(item.path)
            Spacer()
            Text(item.bytes.sizeLabel)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button {
                model.kerb.takeIn([item.path])
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(model.isBinning)
            .help("Take back in")
            .accessibilityLabel("Take \(app == nil ? item.name : model.names.spoken(item.name, path: item.path)) back in")
        }
    }
}

/// Why the last collection left it here, plainly, with what would help and the raw error behind
/// a disclosure.
private struct StuckReason: View {
    let item: KerbItem
    let problem: CollectProblem
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(problem.message).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                switch problem.code {
                case .needsFullDiskAccess:
                    Button("Open System Settings") { FullDiskAccess.openSettings() }
                case .running:
                    Text("Quit it, then collect again.").font(.caption).foregroundStyle(.secondary)
                default:
                    EmptyView()
                }
                if FileManager.default.fileExists(atPath: item.path) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                }
                DisclosureGroup("Details", isExpanded: $open) {
                    Text(problem.technical)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(.leading, 24)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Didn't go: \(problem.message)")
    }
}

/// "Copy details": what went wrong, for a bug report. Paths are included (it's the user's own
/// pasteboard and their choice to share); nothing is sent anywhere.
enum StuckDetails {
    static func text(_ items: [KerbItem]) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        var lines = ["Bin Man \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                     "Full Disk Access: \(FullDiskAccess.granted() ? "on" : "off")", ""]
        for item in items {
            guard let p = item.lastProblem else { continue }
            lines.append("\(item.path)")
            lines.append("  \(p.message)")
            lines.append("  \(p.technical) · \(ISO8601DateFormatter().string(from: p.date))")
        }
        return lines.joined(separator: "\n")
    }

    static func copy(_ items: [KerbItem]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text(items), forType: .string)
    }
}

/// What's been collected: newest first, with put-back where the Trash still has it.
struct HaulsList: View {
    @Environment(BinManModel.self) private var model
    @State private var emptyLine = Voice.haulsEmpty

    var body: some View {
        let history = model.kerb.history
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Hauls").font(.headline)
                Spacer()
                if history.lifetime.bytes > 0 {
                    Text("Lifetime: \(history.lifetime.bytes.bytesString) in \(history.lifetime.hauls) haul\(history.lifetime.hauls == 1 ? "" : "s")")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            Divider()
            if history.hauls.isEmpty {
                Text(emptyLine)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else {
                List(history.hauls.reversed()) { haul in
                    HaulRow(haul: haul, restorable: model.kerb.restorable.contains(haul.id))
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(minHeight: 120, maxHeight: 360)
            }
        }
        .frame(width: 440)
        .task { await model.kerb.refreshRestorable() }
    }
}

private struct HaulRow: View {
    @Environment(BinManModel.self) private var model
    let haul: Haul
    let restorable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(haul.date, format: .dateTime.day().month().hour().minute())
                    if haul.trigger == .binDay {
                        Text("Bin day")
                            .font(.caption2)
                            .padding(.horizontal, 4)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text("\(haul.itemCount) item\(haul.itemCount == 1 ? "" : "s") · \(haul.totalBytes.bytesString)\(status)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if restorable {
                Button("Put back") {
                    Task { await model.putBack(haul.id) }
                }
                .disabled(model.kerb.isPuttingBack || model.isBinning)
                .help("Move these out of the Trash, back where they were. Anything with something new in its place is left alone.")
            }
            if restorable {
                Button("Show in Trash") {
                    let inTrash = haul.items.filter { !$0.restored }.compactMap(\.trashPath)
                        .map { URL(fileURLWithPath: $0) }
                        .filter { FileManager.default.fileExists(atPath: $0.path) }
                    if !inTrash.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(inTrash) }
                }
                .buttonStyle(.link)
            }
        }
        if let failures = haul.failures, !failures.isEmpty {
            Text("\(failures.count) stayed on the kerb: \(Voice.stuckReasons(failures.map(\.problem.code)))")
                .font(.caption).foregroundStyle(.secondary)
        }
        // Uninstalls and leftovers in this haul, full width under it.
        VStack(alignment: .leading, spacing: 2) {
                ForEach(haul.uninstalls, id: \.group) { group in
                    HStack(spacing: 6) {
                        Image(systemName: "shippingbox").foregroundStyle(.secondary)
                        let bytes = group.items.reduce(Int64(0)) { $0 + $1.bytes }
                        let back = group.items.allSatisfy(\.restored)
                        let title = UninstallTag.title(app: group.app, leftoversOnly: group.items.first?.uninstall?.isLeftoversOnly == true)
                        Text("\(title) · \(group.items.count) item\(group.items.count == 1 ? "" : "s") · \(bytes.bytesString)\(back ? " · put back" : "")")
                            .font(.caption)
                            .monospacedDigit()
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if restorable, !back {
                            Button("Put back") { Task { await model.putBack(haul.id, group: group.group) } }
                                .buttonStyle(.link)
                                .font(.caption)
                                .disabled(model.kerb.isPuttingBack || model.isBinning)
                                .help("Put it back: the app (if it went) in its Applications folder, and its files where they were")
                                .accessibilityLabel("Put \(group.app) back")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    // What the user kept: still in their Library, one click from Finder.
                    let left = haul.leftBehind(group: group.group)
                    if !left.paths.isEmpty {
                        HStack(spacing: 6) {
                            Text("Left behind: its data, \(left.bytes.bytesString), in your Library")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Button("Show in Finder") {
                                let urls = left.paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
                                if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                            .help(left.paths.joined(separator: "\n"))
                            .accessibilityLabel("Show what \(group.app) left behind in Finder")
                        }
                        .padding(.leading, 22)
                    }
                }
        }
        }
        .padding(.vertical, 2)
    }

    private var status: String {
        switch haul.restoration {
        case .none: ""
        case .partly: " · partly put back"
        case .fully: " · put back"
        }
    }
}
