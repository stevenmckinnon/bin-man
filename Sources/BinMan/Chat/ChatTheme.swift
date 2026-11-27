import AppKit
import SwiftUI

/// The chat's design tokens. Every size, gap, radius and colour in the chat comes from here.
///
/// The scale is deliberately small: three text sizes do almost all the work (13 prose, 12
/// secondary, 11 meta), one 4-point spacing grid, three radii. Colours are the system's semantic
/// ones where they exist, so both appearances (and Increase Contrast) come for free, plus a few
/// surfaces tuned by hand for light and dark.
enum ChatTheme {
    // MARK: Spacing (4-point grid, with 2 and 6 for optical fixes)

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let m: CGFloat = 8
        static let l: CGFloat = 12
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 20
        static let xxxl: CGFloat = 28
    }

    /// The transcript's side gutter, and the gap between turns.
    static let gutter: CGFloat = Space.xl
    static let turnGap: CGFloat = 26
    /// Pane sizes: default, the narrowest it may be, the widest, and what the window keeps for the rest.
    static let paneDefault: CGFloat = 400
    static let paneMin: CGFloat = 320
    static let paneMax: CGFloat = 600
    static let mainMin: CGFloat = 560

    // MARK: Radii

    enum Radius {
        /// Inline code, chips' inner bits, checkboxes.
        static let s: CGFloat = 4
        /// Code blocks, tool rows, user messages.
        static let m: CGFloat = 8
        /// Cards and the composer.
        static let l: CGFloat = 10
    }

    // MARK: Type

    enum Size {
        static let prose: CGFloat = 13
        static let secondary: CGFloat = 12
        static let meta: CGFloat = 11
        static let micro: CGFloat = 10
        static let code: CGFloat = 12
    }

    enum Typo {
        static let prose = Font.system(size: Size.prose)
        static let proseStrong = Font.system(size: Size.prose, weight: .semibold)
        static let secondary = Font.system(size: Size.secondary)
        static let secondaryStrong = Font.system(size: Size.secondary, weight: .medium)
        static let meta = Font.system(size: Size.meta)
        static let metaStrong = Font.system(size: Size.meta, weight: .semibold)
        static let micro = Font.system(size: Size.micro)
        static let mono = Font.system(size: Size.code, design: .monospaced)
        static let monoMeta = Font.system(size: Size.meta, design: .monospaced)
        static let digits = Font.system(size: Size.secondary).monospacedDigit()
    }

    /// Extra space between prose lines, for an easy read at 13 pt in a narrow column.
    static let proseLineSpacing: CGFloat = 3

    // MARK: Colour

    /// A colour with a light and a dark value, resolved by AppKit at draw time.
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    enum NS {
        /// The pane's ground: a hair off white (or off black), so it reads as its own place beside the list.
        static let pane = dynamic(light: NSColor(srgbRed: 0.982, green: 0.980, blue: 0.976, alpha: 1),
                                  dark: NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 1))
        /// Raised things: cards, the composer.
        static let surface = dynamic(light: .white, dark: NSColor(srgbRed: 0.165, green: 0.165, blue: 0.176, alpha: 1))
        /// Sunken things: code, the user's messages, tool details.
        static let sunken = dynamic(light: NSColor(white: 0, alpha: 0.045), dark: NSColor(white: 1, alpha: 0.065))
        /// Inline code: a touch lighter than code blocks so it doesn't shout inside prose.
        static let inlineCode = dynamic(light: NSColor(white: 0, alpha: 0.055), dark: NSColor(white: 1, alpha: 0.085))
        static let hover = dynamic(light: NSColor(white: 0, alpha: 0.05), dark: NSColor(white: 1, alpha: 0.07))
        static let hairline = dynamic(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.10))
        static let strongHairline = dynamic(light: NSColor(white: 0, alpha: 0.16), dark: NSColor(white: 1, alpha: 0.18))
        static let quoteBar = dynamic(light: NSColor(white: 0, alpha: 0.18), dark: NSColor(white: 1, alpha: 0.22))
        static let codeText = dynamic(light: NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: 1),
                                      dark: NSColor(srgbRed: 0.88, green: 0.88, blue: 0.90, alpha: 1))
    }

    static let pane = Color(nsColor: NS.pane)
    static let surface = Color(nsColor: NS.surface)
    static let sunken = Color(nsColor: NS.sunken)
    static let hover = Color(nsColor: NS.hover)
    static let hairline = Color(nsColor: NS.hairline)
    static let strongHairline = Color(nsColor: NS.strongHairline)
    static let ok = Color(nsColor: .systemGreen)
    static let warn = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)

    // MARK: Motion

    /// Short and physical, never bouncy. Nil under Reduce Motion.
    static func motion(_ reduce: Bool, duration: Double = 0.22) -> Animation? {
        reduce ? nil : .smooth(duration: duration)
    }
}

/// The small hover-revealed icon buttons used across the chat (copy, retry, more).
struct ChatIconButton: View {
    let systemImage: String
    let label: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovering ? .primary : .secondary)
        .background(hovering ? ChatTheme.hover : .clear, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.s, style: .continuous))
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A quiet text button (Details, Show raw, Review…).
struct ChatLinkButton: View {
    let title: String
    var systemImage: String?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 9, weight: .semibold)) }
                Text(title)
            }
            .font(ChatTheme.Typo.meta.weight(.medium))
            .padding(.horizontal, ChatTheme.Space.s)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovering ? .primary : .secondary)
        .background(hovering ? ChatTheme.hover : .clear, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.s, style: .continuous))
        .onHover { hovering = $0 }
    }
}
