import AppKit
import BinManCore
import SwiftUI

extension MemoryPressureLevel {
    /// The colour the system's own pressure graph uses for each level.
    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }
}

/// The pressure as a coloured dot and a word: never a percentage.
struct PressureTag: View {
    let level: MemoryPressureLevel

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(level.color).frame(width: 7, height: 7)
            Text(level.word)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Memory pressure \(level.word)")
    }
}

/// The toolbar's second gauge, beside free space: memory pressure as a word and a colour. A click
/// opens the Memory panel (and another goes back to the bins).
struct MemoryGauge: View {
    @Environment(MemoryStore.self) private var memory

    var body: some View {
        Button {
            memory.panelOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "memorychip")
                    .foregroundStyle(.secondary)
                Circle().fill(memory.level.color).frame(width: 7, height: 7)
                Text(memory.level == .normal ? "Memory" : "Memory \(memory.level.word.lowercased())")
                    .foregroundStyle(memory.level == .normal ? .secondary : .primary)
            }
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                if memory.panelOpen { RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Memory pressure: \(memory.level.word). \(memory.panelOpen ? "Click to go back to the bins." : "Click to see what's using memory.")")
        .accessibilityLabel("Memory pressure, \(memory.level.word)")
        .accessibilityHint(memory.panelOpen ? "Goes back to the bins" : "Shows what's using memory")
        .accessibilityIdentifier("memory-gauge")
    }
}

// MARK: - The panel

/// The Memory panel, in place of a bin's list below the street. Not a bin: memory isn't rubbish
/// and nothing here goes near the kerb.
struct MemoryPanel: View {
    @Environment(MemoryStore.self) private var memory
    @State private var headline = ""
    @State private var headlineLevel: MemoryPressureLevel?
    @State private var forceTarget: AppMemory?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(16)
            Divider()
            list
        }
        .onAppear { pickHeadline() }
        .onChange(of: memory.level) { pickHeadline() }
        .confirmationDialog(forceTarget.map { "Force quit \($0.name)?" } ?? "", isPresented: Binding(
            get: { forceTarget != nil }, set: { if !$0 { forceTarget = nil } }), presenting: forceTarget) { app in
            Button("Force Quit", role: .destructive) {
                Task { await memory.forceQuit(app) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { app in
            Text("\(app.name) didn't quit when asked. Force quitting stops it straight away, and anything you haven't saved in it will be lost.")
        }
    }

    /// His line for the level, picked once per level so it doesn't change on every refresh.
    private func pickHeadline() {
        guard headlineLevel != memory.level else { return }
        headlineLevel = memory.level
        headline = Voice.Memory.headline(memory.level)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Memory").font(.title2.weight(.semibold))
                PressureTag(level: memory.level)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Back to the bins") { memory.panelOpen = false }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                    .help("Close the Memory panel (Esc)")
            }
            Label {
                Text("“\(memory.line ?? headline)”").italic()
            } icon: {
                CrabView(mood: .idle, still: true, roomForProps: false).frame(width: 24, height: 16)
            }
            .font(.callout)
            .accessibilityIdentifier("memory-line")
            Text(Voice.Memory.explanation(memory.level))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let breakdown = memory.reading?.breakdown {
                BreakdownBar(breakdown: breakdown)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder private var list: some View {
        let rows = memory.rows
        if rows.isEmpty && memory.census.takenAt == .distantPast {
            ContentUnavailableView {
                Label("Having a look", systemImage: "memorychip")
            } actions: {
                ProgressView().controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                Section {
                    ForEach(rows) { app in
                        MemoryRow(app: app, forceTarget: $forceTarget)
                    }
                    BackgroundRow(bytes: memory.census.background, processes: memory.census.backgroundProcesses)
                } header: {
                    HStack {
                        Text("Open apps")
                        Spacer()
                        Text("Biggest first. Quit asks the app to close normally, so it can ask about saving.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .accessibilityIdentifier("memory-list")
        }
    }
}

/// One app: icon, name, helpers, how long it's been open, his reason if he has one, its total,
/// and Quit. Force Quit lives in the context menu (and the row, once a polite quit was ignored).
private struct MemoryRow: View {
    @Environment(MemoryStore.self) private var memory
    let app: AppMemory
    @Binding var forceTarget: AppMemory?

    var body: some View {
        let state = memory.quits[app.id]
        let reason = memory.advice.reason(for: app.id)
        HStack(spacing: 10) {
            Image(nsImage: memory.icon(for: app))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(app.name).lineLimit(1).truncationMode(.middle)
                    if app.isActive {
                        Text("In use").font(.caption2).foregroundStyle(.secondary)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().strokeBorder(.tertiary))
                    }
                }
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let note = note(state: state, reason: reason) {
                    Label {
                        Text(note.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: note.warn ? "exclamationmark.circle" : "eye")
                    }
                    .labelStyle(.titleAndIcon)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(note.text)
                    .font(.caption)
                    .foregroundStyle(note.warn ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.primary.opacity(0.75)))
                    .accessibilityIdentifier(note.warn ? "memory-quit-note" : "memory-reason")
                }
            }
            Spacer(minLength: 8)
            Text(app.footprint.memoryString)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            trailing(state)
                .frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Quit \(app.name)") { Task { await memory.quit(app) } }
                .disabled(state == .asking || state == .forcing)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.bundlePath)])
            }
            Divider()
            Button("Force Quit…") { forceTarget = app }
                .disabled(!memory.mayForceQuit(app))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(app.name), \(app.footprint.memoryString)")
    }

    private var details: String {
        var parts: [String] = []
        if let helpers = MemoryFormat.helpers(app.helpers) { parts.append(helpers) }
        if let open = MemoryFormat.openFor(app.launched, now: memory.census.takenAt) { parts.append(open) }
        if app.kind == .menuBar { parts.append("Menu bar app") }
        if app.isHidden { parts.append("Hidden") }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }

    private func note(state: MemoryStore.QuitState?, reason: MemoryAdvice.Reason?) -> (text: String, warn: Bool)? {
        switch state {
        case .stillRunning: return ("Still open. It may be asking you to save something: have a look at its window.", true)
        case .refused: return ("Wouldn't take the message. Try its own Quit menu.", true)
        default: break
        }
        guard let reason else { return nil }
        return (Voice.Memory.reason(reason, seed: app.id.hashValue), false)
    }

    @ViewBuilder private func trailing(_ state: MemoryStore.QuitState?) -> some View {
        switch state {
        case .asking, .forcing:
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text(state == .forcing ? "Stopping…" : "Asking…").font(.caption).foregroundStyle(.secondary)
            }
        case .stillRunning:
            Button("Force Quit…") { forceTarget = app }
                .controlSize(.small)
                .help("It didn't quit when asked. Force quitting loses anything unsaved in it.")
                .accessibilityLabel("Force quit \(app.name)")
        default:
            Button("Quit") { Task { await memory.quit(app) } }
                .controlSize(.small)
                .help("Ask \(app.name) to quit, as its own Quit menu would. It can ask about saving first.")
                .accessibilityLabel("Quit \(app.name)")
        }
    }
}

/// The quiet last line: everything that isn't a listed app, with no button.
private struct BackgroundRow: View {
    let bytes: Int64
    let processes: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "gearshape.2")
                .font(.system(size: 15))
                .foregroundStyle(.tertiary)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("macOS and background items").foregroundStyle(.secondary)
                Text("\(processes) process\(processes == 1 ? "" : "es") · \(Voice.Memory.backgroundExplained)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(Voice.Memory.backgroundExplained)
            }
            Spacer(minLength: 8)
            Text(bytes.memoryString)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            Color.clear.frame(width: 64, height: 1)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("memory-background")
    }
}

/// Where the memory is: one bar, parts that add up to the whole, and a legend in plain words.
struct BreakdownBar: View {
    let breakdown: MemoryBreakdown

    private struct Part: Identifiable {
        let id: String
        let bytes: Int64
        let color: Color
        let note: String?
    }

    private var parts: [Part] {
        [Part(id: "App memory", bytes: breakdown.app, color: .blue, note: nil),
         Part(id: "Wired", bytes: breakdown.wired, color: .purple, note: nil),
         Part(id: "Compressed", bytes: breakdown.compressed, color: .orange, note: nil),
         Part(id: "Cached files", bytes: breakdown.cachedFiles, color: .teal.opacity(0.55),
              note: "macOS hands this back the moment it's needed"),
         Part(id: "Free", bytes: breakdown.free, color: Color.primary.opacity(0.1), note: nil)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let total = Double(max(1, parts.reduce(Int64(0)) { $0 + $1.bytes }))
                let width = Double(geo.size.width)
                HStack(spacing: 1) {
                    ForEach(parts) { part in
                        let share: Double = width * Double(part.bytes) / total - 1
                        Rectangle()
                            .fill(part.color)
                            .frame(width: CGFloat(max(0, share)))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 12)
            .accessibilityHidden(true)
            FlowLegend(items: parts.map { ($0.id, $0.bytes, $0.color, $0.note) }, swap: breakdown.swapUsed)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("memory-breakdown")
    }
}

/// The legend: swatch, name and size, wrapping at narrow widths.
private struct FlowLegend: View {
    let items: [(String, Int64, Color, String?)]
    let swap: Int64

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { entries }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 14) { ForEach(0..<3, id: \.self) { entry(items[$0]) } }
                HStack(spacing: 14) {
                    ForEach(3..<items.count, id: \.self) { entry(items[$0]) }
                    swapEntry
                }
            }
        }
        .font(.caption)
    }

    @ViewBuilder private var entries: some View {
        ForEach(items.indices, id: \.self) { entry(items[$0]) }
        swapEntry
    }

    private func entry(_ item: (String, Int64, Color, String?)) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(item.2).frame(width: 9, height: 9)
            Text(item.0).foregroundStyle(.secondary)
            Text(item.1.memoryString).monospacedDigit()
            if let note = item.3 {
                Text("(\(note))").foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .fixedSize()
    }

    private var swapEntry: some View {
        HStack(spacing: 4) {
            Text("Swap used").foregroundStyle(.secondary)
            Text(swap == 0 ? "None" : swap.memoryString).monospacedDigit()
        }
        .fixedSize()
    }
}

// MARK: - The menu bar glance

/// The glance's memory line: pressure as a word, and when it's tight, the one app most worth a
/// look with a Quit button.
struct MemoryGlanceRows: View {
    @Environment(MemoryStore.self) private var memory
    @Environment(AppModel.self) private var app

    var body: some View {
        GridRow {
            Text("Memory").foregroundStyle(.secondary)
            HStack(spacing: 6) {
                PressureTag(level: memory.level)
                Spacer(minLength: 4)
                Button("Details…") { app.showMemory() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityLabel("Show what's using memory")
            }
        }
        if let pick = memory.topPick {
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                HStack(spacing: 6) {
                    Image(nsImage: memory.icon(for: pick)).resizable().frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                    Text("\(pick.name) · \(pick.footprint.memoryString)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    switch memory.quits[pick.id] {
                    case .asking?:
                        ProgressView().controlSize(.mini)
                    case .stillRunning?:
                        Text("Still open").font(.caption).foregroundStyle(.orange)
                    default:
                        Button("Quit") { Task { await memory.quit(pick) } }
                            .controlSize(.small)
                            .accessibilityLabel("Quit \(pick.name)")
                    }
                }
            }
        }
    }
}
