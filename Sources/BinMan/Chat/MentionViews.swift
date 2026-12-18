import AppKit
import BinManCore
import SwiftUI

/// The composer's `@` list: what's being typed after an `@`, what it matches, which row is
/// chosen, and the text view to put a pick into. The text stays the source of truth: a mention
/// is just `@Name` in it, styled as a token wherever the name is one we know.
@MainActor @Observable
final class MentionController {
    /// The `@…` before the caret, while there is one (and it hasn't been waved away with Esc).
    private(set) var query: (at: Int, text: String)?
    private(set) var rows: [ChatMention] = []
    var selected = 0
    /// Whether there's anything at all to point at (no scan yet and nothing on the kerb: no).
    private(set) var hasCandidates = false

    @ObservationIgnored weak var view: NSTextView?
    @ObservationIgnored var candidates: () -> [ChatMention] = { [] }
    /// Esc closes the list for the `@` at this offset, until the caret leaves it.
    @ObservationIgnored private var dismissedAt: Int?

    var isOpen: Bool { query != nil }

    /// After every edit or caret move: what's being typed, and the tokens restyled.
    func refresh() {
        guard let view else { return }
        let all = candidates()
        let text = view.string
        style(view, found: ChatMentions.find(in: text, candidates: all))
        let caret = view.selectedRange()
        hasCandidates = all.contains { $0.count > 0 }
        guard caret.length == 0, let active = ChatMentions.activeQuery(in: text, caret: caret.location, candidates: all) else {
            dismissedAt = nil
            close()
            return
        }
        if dismissedAt == active.at {
            close()
            return
        }
        dismissedAt = nil
        let matches = ChatMentions.matches(active.query, in: all)
        if query?.at != active.at || query?.text != active.query { selected = 0 }
        query = (active.at, active.query)
        rows = matches
        selected = min(selected, max(0, rows.count - 1))
    }

    func move(_ by: Int) {
        guard !rows.isEmpty else { return }
        selected = (selected + by + rows.count) % rows.count
    }

    /// Puts the chosen bin in place of the `@…` being typed, with a space after it.
    func accept(_ index: Int? = nil) {
        guard let view, let query, rows.indices.contains(index ?? selected) else { return }
        let mention = rows[index ?? selected]
        let caret = view.selectedRange().location
        let range = NSRange(location: query.at, length: max(0, caret - query.at))
        view.insertText("@\(mention.name) ", replacementRange: range)
        close()
        view.window?.makeFirstResponder(view)
    }

    func dismiss() {
        dismissedAt = query?.at
        close()
    }

    private func close() {
        if query != nil { query = nil }
        if !rows.isEmpty { rows = [] }
    }

    /// A deletion of one character that touches a token takes the whole token.
    func wholeToken(around range: NSRange) -> NSRange? {
        guard let view, range.length <= 1 else { return nil }
        let probe = range.length == 0 ? NSRange(location: max(0, range.location - 1), length: 1) : range
        return ChatMentions.find(in: view.string, candidates: candidates())
            .first { NSIntersectionRange($0.range, probe).length > 0 }?.range
    }

    private func style(_ view: NSTextView, found: [ChatMentions.Found]) {
        guard let storage = view.textStorage else { return }
        let whole = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: whole)
        storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: whole)
        for f in found where f.range.location + f.range.length <= storage.length {
            storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: f.range)
            storage.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.12), range: f.range)
        }
        storage.endEditing()
        // What's typed next is ordinary text, even straight after a token.
        var typing = view.typingAttributes
        typing[.foregroundColor] = NSColor.labelColor
        typing[.backgroundColor] = nil
        view.typingAttributes = typing
    }
}

/// The list itself, floating above the composer.
struct MentionList: View {
    @Bindable var controller: MentionController

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if !controller.hasCandidates {
                note("Scan first and I can point at your bins.")
            } else if controller.rows.isEmpty {
                note("No bin by that name.")
            } else {
                let kerb = controller.rows.filter { $0.kind == .kerb }
                let bins = controller.rows.filter { $0.kind != .kerb }
                if !kerb.isEmpty { section("On the kerb", kerb) }
                if !bins.isEmpty { section("Bins", bins) }
                HStack(spacing: ChatTheme.Space.m) {
                    Text("↑↓ choose")
                    Text("↩ add")
                    Text("esc never mind")
                }
                .font(ChatTheme.Typo.micro)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, ChatTheme.Space.m)
                .padding(.top, ChatTheme.Space.xs)
                .padding(.bottom, ChatTheme.Space.xxs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(ChatTheme.hairline).frame(height: 1) }
                .padding(.top, ChatTheme.Space.xxs)
            }
        }
        .padding(ChatTheme.Space.xs)
        .background(ChatTheme.surface, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous).strokeBorder(ChatTheme.strongHairline, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bins you can mention")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(ChatTheme.Typo.secondary)
            .foregroundStyle(.secondary)
            .padding(.horizontal, ChatTheme.Space.m)
            .padding(.vertical, ChatTheme.Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, _ items: [ChatMention]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.uppercased())
                .font(.system(size: ChatTheme.Size.micro, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, ChatTheme.Space.m)
                .padding(.top, ChatTheme.Space.s)
                .padding(.bottom, ChatTheme.Space.xxs)
            ForEach(items) { mention in
                let index = controller.rows.firstIndex(of: mention) ?? 0
                MentionRow(mention: mention, selected: index == controller.selected) { controller.accept(index) }
                    .onHover { if $0 { controller.selected = index } }
            }
        }
    }
}

private struct MentionRow: View {
    let mention: ChatMention
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: ChatTheme.Space.m) {
                Image(systemName: mention.kind == .kerb ? "trash" : "shippingbox")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(ChatTheme.sunken, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text(mention.name)
                    .font(ChatTheme.Typo.secondary)
                    .lineLimit(1)
                Spacer(minLength: ChatTheme.Space.m)
                Text(detail)
                    .font(ChatTheme.Typo.digits)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, ChatTheme.Space.m)
            .padding(.vertical, ChatTheme.Space.xs + 1)
            .background(selected ? Color.accentColor.opacity(0.16) : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mention.name), \(detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var detail: String {
        let things = mention.count == 1 ? "1 thing" : "\(mention.count) things"
        return "\(things) · \(mention.bytes.bytesString)"
    }
}

/// A sent message's text with its mentions drawn as tokens, matching the composer.
func mentionStyled(_ text: String, candidates: [ChatMention]) -> AttributedString {
    var out = AttributedString(text)
    for found in ChatMentions.find(in: text, candidates: candidates) {
        guard let r = Range(found.range, in: text),
              let lower = AttributedString.Index(r.lowerBound, within: out),
              let upper = AttributedString.Index(r.upperBound, within: out) else { continue }
        out[lower..<upper].foregroundColor = .accentColor
        out[lower..<upper].backgroundColor = Color.accentColor.opacity(0.12)
    }
    return out
}
