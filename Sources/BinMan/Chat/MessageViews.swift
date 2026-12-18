import AppKit
import BinManCore
import SwiftUI

/// One message in the transcript. The user's are compact tinted blocks on the right; the Bin
/// Man's are full-width prose under a small header, with tool activity, cards and errors inline.
struct MessageRow: View {
    let message: ChatStore.Message
    /// The newest of his messages: its actions stay visible and it can be retried.
    let isLatestAnswer: Bool

    var body: some View {
        switch message.role {
        case .user: UserMessageView(message: message)
        case .binMan: BinManMessageView(message: message, isLatestAnswer: isLatestAnswer)
        }
    }
}

private let timeFormat: Date.FormatStyle = .dateTime.hour().minute()

struct UserMessageView: View {
    @Environment(ChatStore.self) private var chat
    let message: ChatStore.Message
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 40)
            Text(mentionStyled(message.plainText, candidates: chat.mentionCandidates))
                .font(ChatTheme.Typo.prose)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, ChatTheme.Space.l - 1)
                .padding(.vertical, ChatTheme.Space.s + 1)
                .background(ChatTheme.sunken, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous))
                // Time and copy float beside the message on hover, taking no room from it.
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 0) {
                        Text(message.date, format: timeFormat)
                            .font(ChatTheme.Typo.micro)
                            .foregroundStyle(.tertiary)
                            .padding(.trailing, ChatTheme.Space.xxs)
                        ChatIconButton(systemImage: "doc.on.doc", label: "Copy") { copy(message.plainText) }
                    }
                    .fixedSize()
                    .alignmentGuide(.leading) { $0[.trailing] + ChatTheme.Space.xs }
                    .opacity(hovering ? 1 : 0)
                    .accessibilityHidden(!hovering)
                }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("You said: \(message.plainText)")
    }
}

struct BinManMessageView: View {
    let message: ChatStore.Message
    let isLatestAnswer: Bool
    @Environment(ChatStore.self) private var chat
    @Environment(AppSettings.self) private var settings
    @State private var hovering = false

    enum Segment: Identifiable {
        case text(ChatStore.TextBlock)
        case activity([ChatStore.ToolBlock])
        case proposal(ChatStore.ProposalBlock)
        case error(ChatStore.ErrorBlock)

        var id: String {
            switch self {
            case .text(let t): t.id.uuidString
            case .activity(let tools): "activity-" + (tools.first?.id ?? "")
            case .proposal(let p): "proposal-" + p.id
            case .error(let e): e.id.uuidString
            }
        }
    }

    /// Consecutive tool calls become one cluster. A proposal's own tool row is left out once its
    /// card is showing, and a question's while its buttons are: they say it better. Once the buttons
    /// go, the question's row comes back as the record of what was asked.
    static func segments(_ blocks: [ChatStore.Block], showingChoices: String? = nil) -> [Segment] {
        var shownElsewhere = Set(blocks.compactMap { if case .proposal(let p) = $0 { p.id } else { nil } })
        if let showingChoices { shownElsewhere.insert(showingChoices) }
        var out: [Segment] = []
        for block in blocks {
            switch block {
            case .text(let t): out.append(.text(t))
            case .proposal(let p): out.append(.proposal(p))
            case .error(let e): out.append(.error(e))
            case .tool(let tool):
                if tool.name == "propose_cleanup" || tool.name == "offer_choices", tool.state == .done, shownElsewhere.contains(tool.id) { continue }
                if case .activity(var tools)? = out.last {
                    tools.append(tool)
                    out[out.count - 1] = .activity(tools)
                } else {
                    out.append(.activity([tool]))
                }
            }
        }
        return out
    }

    var body: some View {
        let offer = chat.choices.showing(under: message.id.uuidString)
        let segments = Self.segments(message.blocks, showingChoices: offer?.id)
        VStack(alignment: .leading, spacing: ChatTheme.Space.m + 2) {
            header
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                let isLast = index == segments.count - 1
                switch segment {
                case .text(let t):
                    MarkdownView(text: t.text, streaming: message.isStreaming && isLast)
                case .activity(let tools):
                    ActivityCluster(tools: tools, live: message.isStreaming && isLast).equatable()
                case .proposal(let p):
                    ProposalCard(block: p).equatable()
                case .error(let e):
                    ErrorRow(error: e, canRetry: isLatestAnswer && chat.canRetry)
                }
            }
            if let offer {
                ChoiceRow(offer: offer, enabled: chat.choices.isEnabled(running: chat.isRunning)) { chat.choose($0) }
            }
            if message.isStreaming, showsWorking(segments) {
                WorkingRow(line: Voice.chatWorking[Int(message.id.uuid.0) % Voice.chatWorking.count])
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The actions sit in the gap below the message, so showing them on hover moves nothing.
        .overlay(alignment: .bottomLeading) {
            if !message.isStreaming, !message.blocks.isEmpty, !message.hasError || !message.plainText.isEmpty {
                footer.offset(y: 22)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message.isStreaming ? "Bin Man is answering" : "Bin Man said")
    }

    /// Something's going on that nothing on screen shows: before the first event, and between a
    /// finished tool and whatever comes next.
    private func showsWorking(_ segments: [Segment]) -> Bool {
        switch segments.last {
        case nil: return true
        case .activity(let tools)?: return !tools.contains { $0.state == .running }
        case .proposal?: return true
        default: return false
        }
    }

    private var header: some View {
        HStack(spacing: ChatTheme.Space.s) {
            CrabView(mood: message.isStreaming ? .thinking : .idle, still: !message.isStreaming, roomForProps: false)
                .frame(width: 21, height: 14)
                .accessibilityHidden(true)
            Text("Bin Man")
                .font(ChatTheme.Typo.metaStrong)
                .foregroundStyle(.secondary)
            Text(message.date, format: timeFormat)
                .font(ChatTheme.Typo.micro)
                .foregroundStyle(.tertiary)
                .opacity(hovering ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.bottom, -2)
    }

    private var footer: some View {
        HStack(spacing: ChatTheme.Space.xxs) {
            if !message.plainText.isEmpty {
                ChatIconButton(systemImage: "doc.on.doc", label: "Copy answer") { copy(message.plainText) }
            }
            if isLatestAnswer, chat.canRetry {
                ChatIconButton(systemImage: "arrow.clockwise", label: "Ask again") { chat.retry() }
            }
            if let meta {
                Text(meta)
                    .font(ChatTheme.Typo.micro)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .padding(.leading, ChatTheme.Space.xs)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 20)
        .padding(.leading, -ChatTheme.Space.xs)
        .opacity(hovering || isLatestAnswer ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    /// "Took 14s · $0.03": time always, cost when Settings asks for it.
    private var meta: String? {
        guard let duration = message.duration, duration >= 0.5 else { return nil }
        var parts = ["Took " + Self.duration(duration)]
        if settings.chat.showCost, let cost = message.usage?.costUSD, cost > 0 {
            parts.append(cost < 0.01 ? "<$0.01" : String(format: "$%.2f", cost))
        }
        return parts.joined(separator: " · ")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "\(Int(seconds.rounded()))s" : "\(Int(seconds) / 60)m \(Int(seconds) % 60)s"
    }
}

/// The live state before anything else shows: a line in his voice with a soft shimmer.
struct WorkingRow: View {
    let line: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: ChatTheme.Space.s) {
            ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 14, height: 14)
            if reduceMotion {
                Text(line).font(ChatTheme.Typo.secondary).foregroundStyle(.secondary)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let phase = CGFloat((t.truncatingRemainder(dividingBy: 1.8)) / 1.8)
                    Text(line)
                        .font(ChatTheme.Typo.secondary)
                        .foregroundStyle(.secondary)
                        .overlay {
                            LinearGradient(stops: [
                                .init(color: .clear, location: phase - 0.25),
                                .init(color: .primary.opacity(0.55), location: phase),
                                .init(color: .clear, location: phase + 0.25),
                            ], startPoint: .leading, endPoint: .trailing)
                            .mask(Text(line).font(ChatTheme.Typo.secondary))
                        }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line)
    }
}

/// A run that went wrong, or was stopped: his line, "Try again", and the real reason on request.
struct ErrorRow: View {
    let error: ChatStore.ErrorBlock
    let canRetry: Bool
    @Environment(ChatStore.self) private var chat
    @State private var details = false

    var body: some View {
        VStack(alignment: .leading, spacing: ChatTheme.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: ChatTheme.Space.s) {
                Image(systemName: error.isCancellation ? "stop.circle" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(error.isCancellation ? AnyShapeStyle(.tertiary) : AnyShapeStyle(ChatTheme.warn))
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Text(InlineMarkdown.attributed(error.friendly, size: error.isCancellation ? ChatTheme.Size.secondary : ChatTheme.Size.prose))
                    .foregroundStyle(error.isCancellation ? .secondary : .primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if error.isCancellation {
                // Stopped before anything useful arrived: the footer has nothing to hang on, so
                // the way to ask again lives here.
                if canRetry {
                    ChatLinkButton(title: "Ask again", systemImage: "arrow.clockwise") { chat.retry() }
                        .padding(.leading, 20)
                }
            } else {
                HStack(spacing: ChatTheme.Space.s) {
                    if canRetry {
                        Button("Try again") { chat.retry() }
                            .controlSize(.small)
                    }
                    ChatLinkButton(title: details ? "Hide details" : "Details", systemImage: details ? "chevron.down" : "chevron.right") {
                        details.toggle()
                    }
                }
                .padding(.leading, 20)
                if details {
                    Text(error.raw)
                        .font(ChatTheme.Typo.monoMeta)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ChatTheme.Space.m)
                        .background(ChatTheme.sunken, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous))
                        .padding(.leading, 20)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

@MainActor
func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
