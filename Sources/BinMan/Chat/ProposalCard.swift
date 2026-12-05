import AppKit
import BinManCore
import SwiftUI

/// Where chat turns into action: head office's proposal as a checklist the user ticks through
/// and puts on the kerb. Three states: proposed, settled (a compact line saying where things stand
/// now: out on the kerb, collected, or off it again), and set aside (folded away, can be brought back).
struct ProposalCard: View, Equatable {
    let block: ChatStore.ProposalBlock
    @Environment(ChatStore.self) private var chat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (a: Self, b: Self) -> Bool { a.block == b.block }

    private var phase: Int {
        switch block.status {
        case .proposed: 0
        case .onTheKerb: 1
        case .dismissed: 2
        }
    }

    var body: some View {
        Group {
            switch block.status {
            case .proposed:
                proposed.transition(.opacity)
            case .onTheKerb:
                settled.transition(.opacity)
            case .dismissed:
                setAside.transition(.opacity)
            }
        }
        .animation(ChatTheme.motion(reduceMotion, duration: 0.25), value: phase)
    }

    // MARK: Proposed

    private var proposed: some View {
        let proposal = block.proposal
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: ChatTheme.Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: ChatTheme.Space.m) {
                    Text(proposal.title)
                        .font(ChatTheme.Typo.proseStrong)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: ChatTheme.Space.s)
                    ConfidenceChip(confidence: proposal.confidence)
                }
                if !proposal.summary.isEmpty {
                    Text(InlineMarkdown.attributed(proposal.summary, size: ChatTheme.Size.secondary))
                        .font(ChatTheme.Typo.secondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(1.5)
                }
            }
            .padding(.horizontal, ChatTheme.Space.l)
            .padding(.top, ChatTheme.Space.l)
            .padding(.bottom, ChatTheme.Space.m)

            if !proposal.accepted.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    if proposal.accepted.count > Self.selectAllOver { selectAll }
                    ForEach(proposal.accepted) { item in
                        ProposalItemRow(item: item, block: block)
                    }
                }
                .padding(.horizontal, ChatTheme.Space.xs)
                .padding(.bottom, ChatTheme.Space.xs)
            }

            if !proposal.rejected.isEmpty {
                VStack(alignment: .leading, spacing: ChatTheme.Space.xs) {
                    Text("Turned down · \(proposal.rejected.count)")
                        .font(ChatTheme.Typo.metaStrong)
                        .foregroundStyle(.tertiary)
                    ForEach(proposal.rejected) { item in
                        RejectedRow(item: item)
                    }
                }
                .padding(.horizontal, ChatTheme.Space.l)
                .padding(.vertical, ChatTheme.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(ChatTheme.hairline).frame(height: 1) }
            }

            footer
                .overlay(alignment: .top) { Rectangle().fill(ChatTheme.hairline).frame(height: 1) }
        }
        .modifier(CardShell())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Proposal: \(proposal.title)")
    }

    /// A card with more rows than this has a "Select all".
    static let selectAllOver = 3

    /// The footer says how much, so this is only the words.
    @ViewBuilder private var selectAll: some View {
        let tally = chat.selectable(block).reduce(into: TickTally()) { $0.add($1.bytes ?? 0, ticked: block.ticked.contains($1.path)) }
        if !tally.isEmpty {
            let go = { chat.setAll(tally.clickSelects, in: block.id) }
            HStack(spacing: ChatTheme.Space.s) {
                TriStateBox(state: tally.state, label: tally.spoken(of: block.proposal.title),
                            help: tally.clickSelects ? "Tick everything on this card" : "Untick everything on this card", action: go)
                    .controlSize(.small)
                Text(tally.shortTitle)
                    .font(ChatTheme.Typo.secondaryStrong)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ChatTheme.Space.m)
            .padding(.vertical, ChatTheme.Space.s)
            .contentShape(Rectangle())
            .onTapGesture(perform: go)
        }
    }

    private var footer: some View {
        let count = block.tickedCount
        let total = Text(count == 0 ? "Nothing selected" : "\(count) selected · \(block.tickedBytes.sizeLabel)")
            .font(ChatTheme.Typo.digits)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        let buttons = HStack(spacing: ChatTheme.Space.s) {
            Button("Not now") { chat.dismiss(block.id) }
                .buttonStyle(.borderless)
                .controlSize(.regular)
                .help("Set this aside. You can bring it back.")
            Button("Put on the kerb") { chat.putOnKerb(block.id) }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(count == 0)
                .help("Put the ticked items on the kerb. Nothing moves until collection.")
        }
        .fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: ChatTheme.Space.m) {
                total
                Spacer(minLength: ChatTheme.Space.s)
                buttons
            }
            VStack(alignment: .leading, spacing: ChatTheme.Space.s) {
                total
                HStack { Spacer(minLength: 0); buttons }
            }
        }
        .padding(.horizontal, ChatTheme.Space.l)
        .padding(.vertical, ChatTheme.Space.m + 2)
    }

    // MARK: On the kerb

    private var settled: some View {
        let standing = chat.standing(block)
        let onKerb = standing.onKerb, collected = standing.collected
        let wentOut = !block.wentOut.isEmpty
        let headline = if !onKerb.isEmpty {
            Voice.proposalSettled(count: onKerb.count, bytes: bytes(of: onKerb))
        } else if !collected.isEmpty {
            Voice.proposalCollected(count: collected.count, bytes: bytes(of: collected))
        } else if wentOut {
            Voice.proposalOffKerb
        } else {
            Voice.proposalSettled(count: 0, bytes: 0)
        }
        let live = !onKerb.isEmpty || !collected.isEmpty
        let line = HStack(spacing: ChatTheme.Space.s) {
            Image(systemName: live ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(live ? ChatTheme.ok : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(ChatTheme.Typo.secondaryStrong)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(block.proposal.title)
                    .font(ChatTheme.Typo.meta)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        let actions = HStack(spacing: ChatTheme.Space.xxs) {
            if !onKerb.isEmpty {
                ChatLinkButton(title: "Review") { chat.reviewKerb() }
                    .help("See what's on the kerb")
                // Not while the lorry's loading: the kerb can't change then.
                if !standing.out.isEmpty, !chat.isCollecting {
                    ChatLinkButton(title: "Take them back in") { chat.takeBackIn(block.id) }
                        .help("Take these off the kerb again")
                }
            } else if !collected.isEmpty {
                ChatLinkButton(title: "Hauls") { chat.showHauls() }
                    .help("They're in the Trash. Put them back from Hauls.")
            } else if wentOut {
                ChatLinkButton(title: "Show again") { chat.takeBackIn(block.id) }
                    .help("Bring the card back, to put them out again")
            }
        }
        .fixedSize()
        var notes = block.proposal.accepted.compactMap { item in block.notes[item.path].map { "\(item.name): \($0)" } }
        if !onKerb.isEmpty, !collected.isEmpty { notes.append(Voice.proposalPartCollected(collected.count)) }
        return VStack(alignment: .leading, spacing: ChatTheme.Space.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: ChatTheme.Space.s) { line; Spacer(minLength: ChatTheme.Space.s); actions }
                VStack(alignment: .leading, spacing: ChatTheme.Space.xs) { line; actions.padding(.leading, 13) }
            }
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(notes.indices, id: \.self) { i in
                        Text(notes[i])
                            .font(ChatTheme.Typo.meta)
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                    }
                }
                .padding(.leading, 19)
            }
        }
        .padding(.horizontal, ChatTheme.Space.l)
        .padding(.vertical, ChatTheme.Space.m + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardShell())
        // Contain, not combine: combining swallows the buttons, and VoiceOver users couldn't
        // take the things back in.
        .accessibilityElement(children: .contain)
    }

    private func bytes(of paths: [String]) -> Int64 {
        let wanted = Set(paths)
        return block.proposal.accepted.filter { wanted.contains($0.path) }.reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    // MARK: Set aside

    private var setAside: some View {
        HStack(spacing: ChatTheme.Space.s) {
            Image(systemName: "tray")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Text("Set aside: \(block.proposal.title)")
                .font(ChatTheme.Typo.secondary)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: ChatTheme.Space.s)
            ChatLinkButton(title: "Show again") { chat.restore(block.id) }
                .fixedSize()
        }
        .padding(.horizontal, ChatTheme.Space.l)
        .padding(.vertical, ChatTheme.Space.s)
        .background(ChatTheme.sunken.opacity(0.6), in: RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// The card's ground: raised surface, hairline edge, the faintest shadow in light mode.
struct CardShell: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(ChatTheme.surface, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous).strokeBorder(ChatTheme.hairline))
            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.04), radius: 2, y: 1)
    }
}

struct ConfidenceChip: View {
    let confidence: Proposal.Confidence

    var color: Color {
        switch confidence {
        case .high: ChatTheme.ok
        case .medium: Color.accentColor
        case .low: ChatTheme.warn
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(confidence.label)
        }
        .font(ChatTheme.Typo.metaStrong)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
        .fixedSize()
        .accessibilityLabel("Confidence: \(confidence.label)")
    }
}

private struct ProposalItemRow: View {
    let item: Proposal.Item
    let block: ChatStore.ProposalBlock
    @Environment(ChatStore.self) private var chat
    @State private var hovering = false

    var body: some View {
        let kept = block.kept.contains(item.path)
        let later = block.later.contains(item.path)
        let ticked = block.ticked.contains(item.path)
        let note = block.notes[item.path]
        let app = chat.appName(ofPath: item.path)
        // The card's row has the folder's own name beside its path, so both are read.
        let spoken = app.map { "\($0.title), \(item.name)" } ?? item.name
        HStack(alignment: .top, spacing: ChatTheme.Space.s) {
            Toggle(isOn: Binding(get: { ticked }, set: { _ in chat.toggle(item, in: block.id) })) { EmptyView() }
                .labelsHidden()
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(kept)
                .padding(.top, 1)
                .accessibilityLabel(ticked ? "Selected: \(spoken)" : "Select \(spoken)")
            FileIcon(path: item.path, app: app)
                .padding(.top, 0.5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: ChatTheme.Space.s) {
                    Text(app?.title ?? item.name)
                        .font(ChatTheme.Typo.secondaryStrong)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    Text(app == nil ? Self.parent(item.path) : (item.path as NSString).abbreviatingWithTildeInPath)
                        .font(ChatTheme.Typo.monoMeta)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: ChatTheme.Space.s)
                    Text(item.bytes?.sizeLabel ?? "—")
                        .font(ChatTheme.Typo.digits)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Text(note.map { AttributedString($0) } ?? InlineMarkdown.attributed(item.reason, size: ChatTheme.Size.meta))
                    .font(ChatTheme.Typo.meta)
                    .foregroundStyle(note != nil ? AnyShapeStyle(ChatTheme.warn) : AnyShapeStyle(.secondary))
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(kept ? 0.5 : 1)
        .padding(.horizontal, ChatTheme.Space.m)
        .padding(.vertical, ChatTheme.Space.s)
        .background(hovering ? ChatTheme.hover : .clear, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if !kept { chat.toggle(item, in: block.id) } }
        .contextMenu {
            Button("Show in Finder") { MarkdownTextView.reveal(item.path) }
            if !kept {
                Button("Keep this, stop suggesting it") { chat.keep(item, in: block.id) }
                if !later {
                    Button("Not now, ask me again later") { chat.askLater(item, in: block.id) }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(spoken), \(item.bytes?.sizeLabel ?? "size unknown"). \(note ?? item.reason)")
        .accessibilityAddTraits(ticked ? .isSelected : [])
        .accessibilityAction(named: ticked ? "Untick" : "Tick") { chat.toggle(item, in: block.id) }
        .accessibilityAction(named: "Show in Finder") { MarkdownTextView.reveal(item.path) }
        .accessibilityAction(named: "Keep this, stop suggesting it") { chat.keep(item, in: block.id) }
        .accessibilityAction(named: "Not now, ask me again later") { chat.askLater(item, in: block.id) }
    }

    /// "~/Projects/old-app" for "/Users/me/Projects/old-app/node_modules".
    static func parent(_ path: String) -> String {
        ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    }
}

private struct RejectedRow: View {
    let item: Proposal.Item

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: ChatTheme.Space.s) {
            Image(systemName: "nosign")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text((item.path as NSString).abbreviatingWithTildeInPath)
                    .font(ChatTheme.Typo.monoMeta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.rejection ?? "Turned down.")
                    .font(ChatTheme.Typo.meta)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Turned down: \(item.name). \(item.rejection ?? "")")
    }
}

/// The Finder's own icon when the thing exists; a plain glyph otherwise.
struct FileIcon: View {
    let path: String
    /// The app it belongs to, whose icon it wears.
    var app: AppName?

    var body: some View {
        Group {
            if let app {
                Image(nsImage: AppIcons.icon(app.appPath, folder: path)).resizable()
            } else if FileManager.default.fileExists(atPath: path) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
            } else {
                Image(systemName: (path as NSString).pathExtension.isEmpty ? "folder.fill" : "doc.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .systemBlue).opacity(0.75))
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}
