import AppKit
import BinManCore
import SwiftUI

/// The things you can say back, as a column of pixel buttons beside his speech bubble. Real
/// SwiftUI buttons (so VoiceOver, hover and keyboard focus work as they should), dressed like the
/// bubble they belong to: cream paper, a dark pixel outline with nipped corners, monospaced, with
/// the number to press in a little ink badge. Placed by `SpeechLayout`, the same maths that places
/// the bubble, so they line up exactly and never reach the bins or him.
struct ReplyColumn: View {
    let replies: [Reply]
    let frames: [CGRect]
    let cell: Double
    let pick: (Reply) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(zip(replies, frames).enumerated()), id: \.element.0.id) { index, pair in
                let (reply, frame) = pair
                Button { pick(reply) } label: {
                    ReplyLabel(number: index + 1, text: reply.label)
                }
                .buttonStyle(PixelReplyStyle(border: max(1.5, cell / 2)))
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .help("Press \(index + 1)")
                .accessibilityLabel(reply.label)
                .accessibilityHint("Reply \(index + 1) of \(replies.count). Press \(index + 1).")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Replies to the Bin Man")
    }
}

private struct ReplyLabel: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(spacing: SpeechLayout.badgeGap) {
            Text("\(number)")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(hex: 0xFFF8E7))
                .frame(width: SpeechLayout.badge, height: SpeechLayout.badge)
                .background(Color(hex: 0x24252B))
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: SpeechLayout.replyTextSize, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(hex: 0x24252B))
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SpeechLayout.replyPadding)
    }
}

/// Paper, ink and pixels. Hover warms the paper, a press darkens it and drops the label a pixel,
/// keyboard focus adds a hi-vis ring.
struct PixelReplyStyle: ButtonStyle {
    let border: Double

    func makeBody(configuration: Configuration) -> some View {
        PixelReplyBody(configuration: configuration, border: border)
    }

    fileprivate struct PixelReplyBody: View {
        let configuration: Configuration
        let border: Double
        @State private var hovering = false
        @Environment(\.isFocused) private var focused

        var body: some View {
            let paper: UInt32 = configuration.isPressed ? 0xF2C14E : hovering ? 0xFFE7A3 : 0xFFF8E7
            configuration.label
                .offset(y: configuration.isPressed ? 1 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PixelPanel(border: border, paper: Color(hex: paper), ink: Color(hex: 0x24252B)))
                .background {
                    if focused {
                        PixelPanel(border: border, paper: .clear, ink: Color(hex: 0x2F6FB0))
                            .padding(-border * 2)
                    }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A box with a pixel outline and nipped corners: the same cross of two rectangles as the bubble.
struct PixelPanel: View {
    let border: Double
    let paper: Color
    let ink: Color

    var body: some View {
        ZStack {
            ink.padding(.horizontal, border)
            ink.padding(.vertical, border)
            paper.padding(.horizontal, border * 2).padding(.vertical, border)
            paper.padding(.horizontal, border).padding(.vertical, border * 2)
        }
    }
}

// MARK: - Keys

/// Somewhere on the street for the keyboard to land: 1, 2 and 3 pick a reply, Esc puts them away.
/// It takes focus when you click the street, and when replies appear if nobody's typing. Clicks go
/// straight through it.
struct StreetKeys: NSViewRepresentable {
    let target: StreetKeyTarget
    let handle: (StreetKeyView.Key) -> Bool

    func makeNSView(context: Context) -> StreetKeyView {
        let view = StreetKeyView()
        view.handle = handle
        target.view = view
        return view
    }

    func updateNSView(_ view: StreetKeyView, context: Context) {
        view.handle = handle
        target.view = view
    }
}

/// Holds the key view so the street can give it focus.
final class StreetKeyTarget {
    weak var view: StreetKeyView?

    /// Focus the street, unless someone's typing somewhere (the chat's composer): the street
    /// never takes the keyboard from a text field.
    func focus() {
        guard let view, let window = view.window, window.firstResponder !== view else { return }
        if window.firstResponder is NSTextView { return }
        window.makeFirstResponder(view)
    }
}

final class StreetKeyView: NSView {
    enum Key {
        case reply(Int), escape
        /// Space: starts Bin Run while he's dropping his hint.
        case space
        /// "run", typed on the street.
        case secret
    }
    var handle: ((Key) -> Bool)?
    /// The last few letters typed on the street, for the secret word.
    private var typed = ""
    private var lastTyped = 0.0
    static let secret = "run"

    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if plain, event.keyCode == 53, handle?(.escape) == true { return }
        if plain, let c = event.charactersIgnoringModifiers, let n = Int(c), (1...Dialogue.maxReplies).contains(n),
           handle?(.reply(n - 1)) == true { return }
        if plain, event.keyCode == 49, !event.isARepeat, handle?(.space) == true { return }
        if plain, let c = event.charactersIgnoringModifiers?.lowercased(), c.count == 1, let ch = c.first, ch.isLetter {
            // Letters on the street do nothing (no beep), except spell the secret.
            let now = event.timestamp
            if now - lastTyped > 1.5 { typed = "" }
            lastTyped = now
            typed = String((typed + c).suffix(Self.secret.count))
            if typed == Self.secret {
                typed = ""
                _ = handle?(.secret)
            }
            return
        }
        super.keyDown(with: event)
    }
}
