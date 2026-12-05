import BinManCore
import SwiftUI

/// Head office's question (`offer_choices`) as a row of buttons under his message, in the chat's own
/// plain chrome (not the street's pixel buttons). A click sends the label as the user's next message,
/// exactly as if typed (`ChatStore.choose`). The question and labels are the model's words, so they're
/// drawn verbatim: never markdown, never links. Laid out in a line when they fit, else stacked.
struct ChoiceRow: View {
    let offer: ChoiceOffer
    /// False while a turn runs: the buttons show but can't be pressed until he's finished.
    let enabled: Bool
    let pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ChatTheme.Space.s + 1) {
            HStack(alignment: .firstTextBaseline, spacing: ChatTheme.Space.s) {
                Image(systemName: "questionmark.bubble")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: offer.question)
                    .font(ChatTheme.Typo.secondaryStrong)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: ChatTheme.Space.s) { buttons }
                VStack(alignment: .leading, spacing: ChatTheme.Space.s) { buttons }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(offer.question)
    }

    @ViewBuilder private var buttons: some View {
        ForEach(offer.choices, id: \.self) { label in
            Button { pick(label) } label: {
                Text(verbatim: label)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(ChoiceButtonStyle())
            .disabled(!enabled)
            // Space presses a focused button already; Return should too, as it does in the composer.
            .onKeyPress(.return) {
                guard enabled else { return .ignored }
                pick(label)
                return .handled
            }
            .accessibilityLabel(label)
            .accessibilityHint(enabled ? "Sends this as your answer" : "Available when the Bin Man has finished")
        }
    }
}

/// A quiet bordered button on the card surface: hover warms it, a press darkens it, keyboard focus
/// adds the accent ring, and disabled fades it.
struct ChoiceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChoiceButtonBody(configuration: configuration)
    }

    fileprivate struct ChoiceButtonBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous)
            let live = enabled && hovering
            configuration.label
                .font(ChatTheme.Typo.secondary)
                .foregroundStyle(.primary)
                .padding(.horizontal, ChatTheme.Space.l - 1)
                .padding(.vertical, ChatTheme.Space.s)
                .background(configuration.isPressed ? ChatTheme.hover.opacity(1.8) : live ? ChatTheme.hover : ChatTheme.surface, in: shape)
                .overlay(shape.strokeBorder(live ? ChatTheme.strongHairline : ChatTheme.hairline))
                .overlay {
                    if focused { shape.strokeBorder(Color.accentColor, lineWidth: 2).padding(-2) }
                }
                .opacity(enabled ? 1 : 0.5)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}
