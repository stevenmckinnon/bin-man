import BinManCore
import SwiftUI

/// A run's tool calls as one cluster: live rows while they run, then one quiet line
/// ("Looked in 4 places") that opens to the rows, and each row to what came back.
struct ActivityCluster: View, Equatable {
    let tools: [ChatStore.ToolBlock]
    /// Still the newest thing in a streaming answer: stays open so the rows can be watched.
    let live: Bool

    @State private var expanded: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chatExpandActivity) private var expandForRender

    static func == (a: Self, b: Self) -> Bool { a.tools == b.tools && a.live == b.live }

    private var isOpen: Bool { expanded ?? (live || expandForRender) }
    /// Live rows with no header: nothing to fold yet.
    private var bare: Bool { live && expanded == nil && !expandForRender }
    private var failed: Int { tools.filter { $0.state == .failed }.count }
    private var running: Bool { tools.contains { $0.state == .running } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !live || expanded != nil || expandForRender {
                header
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(tools, id: \.id) { tool in
                        ToolRow(tool: tool, startOpen: expandForRender && tool.result != nil && tool.id == tools.first(where: { $0.result != nil })?.id)
                    }
                }
                .padding(.leading, bare ? 0 : ChatTheme.Space.m)
                .overlay(alignment: .leading) {
                    if !bare {
                        Rectangle().fill(ChatTheme.hairline).frame(width: 1).padding(.vertical, ChatTheme.Space.xs).offset(x: 6)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(ChatTheme.motion(reduceMotion), value: isOpen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tool activity")
    }

    private var header: some View {
        Button {
            expanded = !isOpen
        } label: {
            HStack(spacing: ChatTheme.Space.s) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 10)
                StatusGlyph(state: running ? .running : failed > 0 ? .failed : .done, quiet: true)
                Text(summary)
                    .font(ChatTheme.Typo.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, ChatTheme.Space.xs)
            .padding(.trailing, ChatTheme.Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle())
        .accessibilityLabel(summary)
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        .accessibilityHint("Shows each thing he looked at")
    }

    private var summary: String {
        // A question on its own isn't "a look round": its row is the record of what he asked.
        if tools.count == 1, let only = tools.first, only.name == "offer_choices", only.state == .done { return only.summary }
        let places: Set<String> = ["list_folder", "measure", "largest_items", "find_dev_leftovers"]
        return Voice.activitySummary(count: tools.count, failed: failed, allPlaces: tools.allSatisfy { places.contains($0.name) })
    }
}

/// Spinner, tick or warning, all the same size so rows line up.
struct StatusGlyph: View {
    let state: ChatStore.ToolBlock.State
    var quiet = false

    var body: some View {
        Group {
            switch state {
            case .running:
                ProgressView().controlSize(.mini).scaleEffect(0.8)
            case .done:
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(quiet ? AnyShapeStyle(.tertiary) : AnyShapeStyle(ChatTheme.ok))
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ChatTheme.warn)
            }
        }
        .frame(width: 14, height: 14)
        .accessibilityLabel(state == .running ? "Running" : state == .done ? "Done" : "Didn't work")
    }
}

struct ToolRow: View {
    let tool: ChatStore.ToolBlock
    @State private var open: Bool

    init(tool: ChatStore.ToolBlock, startOpen: Bool = false) {
        self.tool = tool
        _open = State(initialValue: startOpen)
    }
    @State private var raw = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if tool.state != .running { open.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: ChatTheme.Space.s) {
                    StatusGlyph(state: tool.state)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    Self.headline(tool.summary)
                        .lineLimit(open ? 3 : 1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
                .padding(.trailing, ChatTheme.Space.s)
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverRowStyle())
            .disabled(tool.state == .running)
            .help(tool.detail)
            .accessibilityLabel(tool.summary)
            .accessibilityHint(tool.state == .running ? "" : "Shows what came back")

            if open {
                ToolDetail(tool: tool, raw: $raw)
                    .padding(.leading, 20)
                    .padding(.bottom, ChatTheme.Space.s)
                    .transition(.opacity)
            }
        }
        .animation(ChatTheme.motion(reduceMotion, duration: 0.18), value: open)
    }

    /// The headline in his voice with any path in it set in monospace.
    static func headline(_ text: String) -> Text {
        var out = Text("")
        var rest = Substring(text)
        while let r = rest.range(of: #"~?/[^\s·,…]*[^\s·,….]"#, options: .regularExpression) ?? rest.range(of: #"(?<=\s)~(?=\s|$)"#, options: .regularExpression) {
            out = out + Text(rest[rest.startIndex..<r.lowerBound]).font(ChatTheme.Typo.secondary)
            out = out + Text(rest[r]).font(ChatTheme.Typo.monoMeta)
            rest = rest[r.upperBound...]
        }
        out = out + Text(rest).font(ChatTheme.Typo.secondary)
        return out.foregroundColor(.secondary)
    }
}

/// What a tool returned, as label/value pairs and small tables. Raw text behind "Show raw".
struct ToolDetail: View {
    let tool: ChatStore.ToolBlock
    @Binding var raw: Bool

    var body: some View {
        let summary = ToolResultSummary(tool.result)
        VStack(alignment: .leading, spacing: ChatTheme.Space.s) {
            Text(tool.detail)
                .font(ChatTheme.Typo.monoMeta)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .truncationMode(.tail)
                .textSelection(.enabled)
            if raw {
                ScrollView {
                    Text(rawText)
                        .font(ChatTheme.Typo.monoMeta)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ChatTheme.Space.m)
                }
                .frame(maxHeight: 220)
                .background(ChatTheme.sunken, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous))
            } else if summary.isEmpty {
                Text("Nothing came back.").font(ChatTheme.Typo.meta).foregroundStyle(.tertiary)
            } else {
                VStack(alignment: .leading, spacing: ChatTheme.Space.m) {
                    if !summary.facts.isEmpty {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: ChatTheme.Space.l, verticalSpacing: 3) {
                            ForEach(summary.facts.indices, id: \.self) { i in
                                GridRow {
                                    Text(summary.facts[i].label)
                                        .font(ChatTheme.Typo.meta)
                                        .foregroundStyle(.tertiary)
                                        .gridColumnAlignment(.trailing)
                                    Text(summary.facts[i].value)
                                        .font(ChatTheme.Typo.monoMeta)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    ForEach(summary.tables.indices, id: \.self) { i in
                        ResultTable(table: summary.tables[i])
                    }
                }
                .padding(ChatTheme.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ChatTheme.sunken, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous))
            }
            if tool.result != nil {
                ChatLinkButton(title: raw ? "Hide raw" : "Show raw", systemImage: "curlybraces") { raw.toggle() }
                    .padding(.leading, -ChatTheme.Space.s)
            }
        }
    }

    private var rawText: String {
        guard let result = tool.result else { return "" }
        if case .string(let s) = result { return s }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(result)).map { String(decoding: $0, as: UTF8.self) } ?? result.compactString
    }
}

private struct ResultTable: View {
    let table: ToolResultSummary.Table

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(table.title).font(ChatTheme.Typo.metaStrong).foregroundStyle(.tertiary)
            Grid(alignment: .leading, horizontalSpacing: ChatTheme.Space.m, verticalSpacing: 2) {
                ForEach(table.rows.indices, id: \.self) { r in
                    GridRow {
                        ForEach(table.rows[r].indices, id: \.self) { c in
                            Text(table.rows[r][c])
                                .font(c == 0 ? ChatTheme.Typo.monoMeta : ChatTheme.Typo.meta.monospacedDigit())
                                .foregroundStyle(c == 0 ? .secondary : .tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .gridColumnAlignment(c == 0 ? .leading : .trailing)
                        }
                    }
                }
            }
            if table.more > 0 {
                Text("and \(table.more) more").font(ChatTheme.Typo.meta).foregroundStyle(.tertiary)
            }
        }
        .textSelection(.enabled)
    }
}

/// A row that tints softly under the pointer.
struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(configuration: configuration)
    }

    private struct HoverRow: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .padding(.leading, ChatTheme.Space.xs)
                .background(
                    RoundedRectangle(cornerRadius: ChatTheme.Radius.s + 1, style: .continuous)
                        .fill(configuration.isPressed ? ChatTheme.hover.opacity(1.6) : hovering && enabled ? ChatTheme.hover : .clear)
                )
                .padding(.leading, -ChatTheme.Space.xs)
                .onHover { hovering = $0 }
        }
    }
}
