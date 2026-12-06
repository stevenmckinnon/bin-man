import AppKit
import BinManCore
import SwiftUI

// The Bin Man's prose: our markdown parser's blocks drawn by TextKit in one selectable text view
// per stretch of text, so a whole answer can be selected and copied in one go. Code blocks, quote
// bars, rules and inline-code backgrounds are drawn by `ChatLayoutManager` behind the glyphs;
// tables are SwiftUI grids between text views.

/// A stretch of a message's markdown: everything but tables goes in one text view.
struct MarkdownView: View {
    let text: String
    var streaming = false

    var body: some View {
        let segments = Self.segments(Markdown.parse(text, streaming: streaming))
        VStack(alignment: .leading, spacing: ChatTheme.Space.m + 2) {
            ForEach(segments.indices, id: \.self) { i in
                switch segments[i] {
                case .text(let blocks):
                    MarkdownTextBlock(blocks: blocks, streaming: streaming && i == segments.count - 1)
                case .table(let table):
                    MarkdownTableView(table: table, streaming: streaming)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    enum Segment { case text([MarkdownBlock]), table(MarkdownTable) }

    static func segments(_ blocks: [MarkdownBlock]) -> [Segment] {
        var out: [Segment] = []
        var run: [MarkdownBlock] = []
        for block in blocks {
            if case .table(let t) = block {
                if !run.isEmpty { out.append(.text(run)); run = [] }
                out.append(.table(t))
            } else {
                run.append(block)
            }
        }
        if !run.isEmpty { out.append(.text(run)) }
        return out
    }
}

// MARK: - Inline markdown for SwiftUI text (tables, error rows, card summaries)

enum InlineMarkdown {
    static func attributed(_ text: String, size: CGFloat = ChatTheme.Size.prose, streaming: Bool = false) -> AttributedString {
        var out = AttributedString()
        for run in MarkdownInline.parse(text, streaming: streaming) {
            var piece = AttributedString(run.text)
            if run.code {
                piece.font = .system(size: size - 1, design: .monospaced)
                piece.backgroundColor = Color(nsColor: ChatTheme.NS.inlineCode)
            } else {
                var font = Font.system(size: size, weight: run.bold ? .semibold : .regular)
                if run.italic { font = font.italic() }
                piece.font = font
            }
            if run.strike { piece.strikethroughStyle = .single }
            if let url = run.openableURL {
                piece.link = url
                piece.foregroundColor = Color(nsColor: .linkColor)
            }
            out += piece
        }
        return out
    }
}

// MARK: - Tables

struct MarkdownTableView: View {
    let table: MarkdownTable
    var streaming = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: ChatTheme.Space.l, verticalSpacing: 0) {
                GridRow {
                    ForEach(table.header.indices, id: \.self) { c in
                        cell(table.header[c], column: c, header: true)
                    }
                }
                .padding(.vertical, ChatTheme.Space.s)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(table.rows.indices, id: \.self) { r in
                    GridRow {
                        ForEach(table.header.indices, id: \.self) { c in
                            cell(c < table.rows[r].count ? table.rows[r][c] : "", column: c, header: false)
                        }
                    }
                    .padding(.vertical, ChatTheme.Space.xs + 1)
                    if r < table.rows.count - 1 {
                        Divider().opacity(0.5).gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(.horizontal, ChatTheme.Space.l)
            .padding(.vertical, ChatTheme.Space.xxs)
        }
        .background(ChatTheme.sunken.opacity(0.5), in: RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous).strokeBorder(ChatTheme.hairline))
        .textSelection(.enabled)
    }

    func cell(_ text: String, column: Int, header: Bool) -> some View {
        let alignment = column < table.alignments.count ? table.alignments[column] : .leading
        return Text(InlineMarkdown.attributed(text, size: ChatTheme.Size.secondary, streaming: streaming))
            .font(header ? ChatTheme.Typo.secondaryStrong : ChatTheme.Typo.secondary)
            .foregroundStyle(header ? .primary : .primary)
            .monospacedDigit()
            .gridColumnAlignment(alignment == .trailing ? .trailing : alignment == .center ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 260, alignment: alignment == .trailing ? .trailing : .leading)
    }
}

// MARK: - The text view

struct MarkdownTextBlock: NSViewRepresentable {
    let blocks: [MarkdownBlock]
    var streaming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> MarkdownTextView {
        MarkdownTextView()
    }

    func updateNSView(_ view: MarkdownTextView, context: Context) {
        view.reduceMotion = reduceMotion
        view.show(blocks, streaming: streaming)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarkdownTextView, context: Context) -> CGSize? {
        var width = proposal.width ?? 360
        if !width.isFinite { width = 10_000 }
        width = max(40, width.rounded(.down))
        return CGSize(width: width, height: nsView.height(for: width))
    }
}

extension NSAttributedString.Key {
    /// On every character of a fenced code block: its index in the view's `codeBlocks`.
    static let chatCodeBlock = NSAttributedString.Key("binman.codeBlock")
    static let chatInlineCode = NSAttributedString.Key("binman.inlineCode")
    /// Quote depth (1 = one bar).
    static let chatQuote = NSAttributedString.Key("binman.quote")
    static let chatRule = NSAttributedString.Key("binman.rule")
    /// Inline code that is a path, for "Show in Finder".
    static let chatPath = NSAttributedString.Key("binman.path")
    static let chatCaret = NSAttributedString.Key("binman.caret")
}

/// Markdown blocks as one attributed string, with what the layout manager needs to draw.
enum MarkdownAttributed {
    struct CodeBlock: Equatable {
        var range: NSRange
        var language: String?
        var code: String
        /// Space above the block (between it and the previous one), inside its first line's rect.
        var topGap: CGFloat
    }

    static let codeHeader: CGFloat = 26
    static let codePad: CGFloat = 12
    static let blockGap: CGFloat = 10
    static let revealScheme = "binman-reveal"

    static var proseFont: NSFont { .systemFont(ofSize: ChatTheme.Size.prose) }
    static var codeFont: NSFont { .monospacedSystemFont(ofSize: ChatTheme.Size.code, weight: .regular) }
    static var inlineCodeFont: NSFont { .monospacedSystemFont(ofSize: ChatTheme.Size.prose - 1.5, weight: .regular) }

    struct Context {
        var indent: CGFloat = 0
        var quote = 0
        var color: NSColor = .labelColor
    }

    static func build(_ blocks: [MarkdownBlock], streaming: Bool) -> (NSAttributedString, [CodeBlock]) {
        var builder = Builder(streaming: streaming)
        builder.blocks(blocks, context: Context())
        return builder.finish()
    }

    private struct Builder {
        let streaming: Bool
        var paragraphs: [(NSMutableAttributedString, NSParagraphStyle)] = []
        var codeBlocks: [CodeBlock] = []
        /// Code block indexes by paragraph, so ranges can be worked out once joined.
        var codeParagraphs: [Int: Int] = [:]
        var previous: MarkdownBlock?

        init(streaming: Bool) { self.streaming = streaming }

        func style(before: CGFloat, indent: CGFloat = 0, head: CGFloat? = nil, tabs: [CGFloat] = [],
                   after: CGFloat = 0, lineSpacing: CGFloat = ChatTheme.proseLineSpacing, tail: CGFloat = 0,
                   wrap: NSLineBreakMode = .byWordWrapping) -> NSParagraphStyle {
            let s = NSMutableParagraphStyle()
            s.paragraphSpacingBefore = paragraphs.isEmpty ? 0 : before
            s.paragraphSpacing = after
            s.firstLineHeadIndent = indent
            s.headIndent = head ?? indent
            s.tailIndent = tail
            s.lineSpacing = lineSpacing
            s.lineBreakMode = wrap
            s.tabStops = tabs.map { NSTextTab(textAlignment: .left, location: $0) }
            s.defaultTabInterval = 24
            return s
        }

        func gap(before block: MarkdownBlock) -> CGFloat {
            if case .heading? = previous { return ChatTheme.Space.xs }
            if case .heading = block { return ChatTheme.Space.xl }
            return MarkdownAttributed.blockGap
        }

        mutating func add(_ text: NSMutableAttributedString, _ style: NSParagraphStyle, context: Context) {
            if context.quote > 0 { text.addAttribute(.chatQuote, value: context.quote, range: NSRange(location: 0, length: text.length)) }
            paragraphs.append((text, style))
        }

        mutating func blocks(_ blocks: [MarkdownBlock], context: Context) {
            for block in blocks {
                self.block(block, context: context)
                previous = block
            }
        }

        mutating func block(_ block: MarkdownBlock, context: Context) {
            let before = gap(before: block)
            switch block {
            case .paragraph(let text):
                add(inline(text, context: context), style(before: before, indent: context.indent), context: context)
            case .heading(let level, let text):
                let size: CGFloat = level == 1 ? 16 : level == 2 ? 14.5 : ChatTheme.Size.prose
                add(inline(text, context: context, font: .systemFont(ofSize: size, weight: .semibold)),
                    style(before: before, indent: context.indent), context: context)
            case .list(let list):
                self.list(list, level: 0, before: before, context: context)
            case .code(let language, let code, _):
                self.code(language: language, code: code, before: before, context: context)
            case .quote(let inner):
                var c = context
                c.indent += 14
                c.quote += 1
                c.color = .secondaryLabelColor
                let saved = previous
                previous = nil
                let first = paragraphs.count
                blocks(inner, context: c)
                previous = saved
                // The quote as a whole keeps the normal gap above it.
                if paragraphs.count > first, let s = paragraphs[first].1.mutableCopy() as? NSMutableParagraphStyle {
                    s.paragraphSpacingBefore = first == 0 ? 0 : before
                    paragraphs[first].1 = s
                }
            case .rule:
                let text = NSMutableAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 6), .chatRule: true])
                add(text, style(before: before + 2, indent: context.indent, after: 2, lineSpacing: 0), context: context)
            case .table(let table):
                // Tables are drawn as grids outside the text view; this is only a fallback.
                let rows = [table.header] + table.rows
                add(inline(rows.map { $0.joined(separator: "  ·  ") }.joined(separator: "\n"), context: context),
                    style(before: before, indent: context.indent), context: context)
            }
        }

        mutating func list(_ list: MarkdownList, level: Int, before: CGFloat, context: Context) {
            let base = context.indent + CGFloat(level) * 18
            let digits = String(list.start + list.items.count - 1).count
            let markerWidth: CGFloat = list.ordered ? CGFloat(10 + digits * 7) : 14
            for (n, item) in list.items.enumerated() {
                let marker = list.ordered ? "\(list.start + n)." : (level == 0 ? "•" : "◦")
                let text = NSMutableAttributedString(string: marker + "\t", attributes: [
                    .font: list.ordered ? NSFont.monospacedDigitSystemFont(ofSize: ChatTheme.Size.prose, weight: .regular) : NSFont.systemFont(ofSize: ChatTheme.Size.prose, weight: .bold),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ])
                text.append(inline(item.text, context: context))
                let gap = n == 0 ? (level == 0 ? before : 3) : 4
                add(text, style(before: gap, indent: base, head: base + markerWidth, tabs: [base + markerWidth]), context: context)
                if let children = item.children {
                    self.list(children, level: level + 1, before: 3, context: context)
                }
            }
        }

        mutating func code(language: String?, code: String, before: CGFloat, context: Context) {
            let index = codeBlocks.count
            let topGap = paragraphs.isEmpty ? 0 : before + 2
            codeBlocks.append(CodeBlock(range: NSRange(location: 0, length: 0), language: language, code: code, topGap: topGap))
            let lines = code.components(separatedBy: "\n")
            let pad = MarkdownAttributed.codePad
            for (i, line) in lines.enumerated() {
                // An empty line still needs a glyph, or the block's last line has nothing to draw behind.
                let shown = line.isEmpty ? "\u{200B}" : line
                let text = NSMutableAttributedString(string: shown, attributes: [
                    .font: MarkdownAttributed.codeFont, .foregroundColor: ChatTheme.NS.codeText, .chatCodeBlock: index,
                ])
                let s = NSMutableParagraphStyle()
                s.paragraphSpacingBefore = i == 0 ? topGap + MarkdownAttributed.codeHeader : 0
                s.paragraphSpacing = i == lines.count - 1 ? pad : 0
                s.firstLineHeadIndent = context.indent + pad
                s.headIndent = context.indent + pad
                s.tailIndent = -pad
                s.lineSpacing = 2
                s.lineBreakMode = .byCharWrapping
                codeParagraphs[paragraphs.count] = index
                paragraphs.append((text, s))
            }
        }

        func inline(_ text: String, context: Context, font: NSFont? = nil) -> NSMutableAttributedString {
            let base = font ?? MarkdownAttributed.proseFont
            let out = NSMutableAttributedString()
            for run in MarkdownInline.parse(text, streaming: streaming) {
                var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: context.color]
                var f = base
                if run.code {
                    f = MarkdownAttributed.inlineCodeFont
                    attrs[.chatInlineCode] = true
                    attrs[.foregroundColor] = ChatTheme.NS.codeText
                    if let path = run.path {
                        attrs[.chatPath] = path
                        attrs[.toolTip] = "Show in Finder"
                        var components = URLComponents()
                        components.scheme = MarkdownAttributed.revealScheme
                        components.path = "/" + path
                        if let url = components.url { attrs[.link] = url }
                    }
                } else {
                    if run.bold { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
                    if run.italic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
                }
                if run.strike { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let link = run.link, !run.code {
                    // Empty: still arriving, and looks like a link already.
                    if link.isEmpty || run.openableURL != nil { attrs[.foregroundColor] = NSColor.linkColor }
                    if let url = run.openableURL {
                        attrs[.link] = url
                        attrs[.toolTip] = link
                    }
                }
                attrs[.font] = f
                // Line breaks inside a paragraph stay in it (same indent, no paragraph gap).
                out.append(NSAttributedString(string: run.text.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: attrs))
            }
            return out
        }

        mutating func finish() -> (NSAttributedString, [CodeBlock]) {
            let out = NSMutableAttributedString()
            var codeStarts: [Int: Int] = [:]
            var codeEnds: [Int: Int] = [:]
            for (i, (text, style)) in paragraphs.enumerated() {
                let start = out.length
                out.append(text)
                if i < paragraphs.count - 1 {
                    // The newline belongs to the paragraph it ends (and to its code block, so the
                    // block's background is one piece).
                    var attrs: [NSAttributedString.Key: Any] = [.font: text.length > 0 ? (text.attribute(.font, at: text.length - 1, effectiveRange: nil) ?? MarkdownAttributed.proseFont) : MarkdownAttributed.proseFont]
                    if let index = codeParagraphs[i], codeParagraphs[i + 1] == index { attrs[.chatCodeBlock] = index }
                    if text.length > 0, let q = text.attribute(.chatQuote, at: 0, effectiveRange: nil) { attrs[.chatQuote] = q }
                    out.append(NSAttributedString(string: "\n", attributes: attrs))
                }
                out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: out.length - start))
                if let index = codeParagraphs[i] {
                    if codeStarts[index] == nil { codeStarts[index] = start }
                    codeEnds[index] = start + text.length
                }
            }
            if streaming, out.length > 0 {
                // The caret: a space the layout manager draws a soft dot over.
                var attrs = out.attributes(at: out.length - 1, effectiveRange: nil)
                attrs[.chatCaret] = true
                attrs[.link] = nil
                attrs[.toolTip] = nil
                attrs[.chatInlineCode] = nil
                out.append(NSAttributedString(string: "\u{00A0}\u{00A0}", attributes: attrs))
                if let last = paragraphs.indices.last, let index = codeParagraphs[last] { codeEnds[index] = out.length }
            }
            for index in codeBlocks.indices {
                if let s = codeStarts[index], let e = codeEnds[index] { codeBlocks[index].range = NSRange(location: s, length: e - s) }
            }
            return (out, codeBlocks)
        }
    }
}

/// Keeps a short inline-code chip on one line: "253 MB" or `jellyfin-test` split across two
/// lines reads as two chips. Longer ones (full paths) still wrap, or they'd run off the pane.
final class InlineCodeBreaks: NSObject, NSLayoutManagerDelegate {
    static let longestKeptWhole = 24

    func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        guard let storage = layoutManager.textStorage, charIndex > 0, charIndex < storage.length else { return true }
        var run = NSRange()
        let whole = NSRange(location: 0, length: storage.length)
        guard storage.attribute(.chatInlineCode, at: charIndex, longestEffectiveRange: &run, in: whole) != nil else { return true }
        return run.location == charIndex || run.length > Self.longestKeptWhole
    }
}

/// Draws what TextKit doesn't: code-block grounds with their language label, inline-code
/// backgrounds, quote bars, rules and the streaming caret.
final class ChatLayoutManager: NSLayoutManager {
    var codeBlocks: [MarkdownAttributed.CodeBlock] = []
    var hoveredPath: NSRange?
    var caretAlpha: CGFloat = 1

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        for block in codeBlocks where block.range.length > 0 && NSIntersectionRange(block.range, chars).length > 0 {
            guard var rect = blockRect(block.range, in: container) else { continue }
            rect.origin.y += block.topGap
            rect.size.height -= block.topGap
            rect = rect.offsetBy(dx: origin.x, dy: origin.y)
            ChatTheme.NS.sunken.setFill()
            NSBezierPath(roundedRect: rect, xRadius: ChatTheme.Radius.m, yRadius: ChatTheme.Radius.m).fill()
            if let language = block.language {
                let label = NSAttributedString(string: language, attributes: [
                    .font: NSFont.systemFont(ofSize: ChatTheme.Size.meta, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ])
                label.draw(at: NSPoint(x: rect.minX + MarkdownAttributed.codePad, y: rect.minY + 6))
            }
        }

        storage.enumerateAttribute(.chatInlineCode, in: chars) { value, range, _ in
            guard value != nil, let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            let hovered = hoveredPath.map { NSIntersectionRange($0, range).length > 0 } ?? false
            (hovered ? NSColor.controlAccentColor.withAlphaComponent(0.18) : ChatTheme.NS.inlineCode).setFill()
            for r in textBoxes(range, font: font, in: container) {
                NSBezierPath(roundedRect: r.offsetBy(dx: origin.x, dy: origin.y), xRadius: 3.5, yRadius: 3.5).fill()
            }
        }

        storage.enumerateAttribute(.chatQuote, in: chars) { value, range, _ in
            guard let depth = value as? Int else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            ChatTheme.NS.quoteBar.setFill()
            enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
                for d in 0..<depth {
                    let bar = NSRect(x: origin.x + CGFloat(d) * 14 + 1, y: origin.y + used.minY, width: 2.5, height: used.height)
                    NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
                }
            }
        }

        storage.enumerateAttribute(.chatRule, in: chars) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let used = lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            ChatTheme.NS.strongHairline.setFill()
            NSRect(x: origin.x, y: origin.y + used.midY.rounded(.down), width: container.size.width, height: 1).fill()
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first, storage.length > 0 else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.chatCaret, in: chars) { value, range, stop in
            guard value != nil, let rect = caretRect(at: range.location, in: container) else { return }
            NSColor.controlAccentColor.withAlphaComponent(caretAlpha).setFill()
            NSBezierPath(ovalIn: rect.offsetBy(dx: origin.x, dy: origin.y)).fill()
            stop.pointee = true
        }
    }

    /// Where the caret dot sits: just after the text, centred on the x-height.
    func caretRect(at charIndex: Int, in container: NSTextContainer) -> NSRect? {
        guard let storage = textStorage, charIndex < storage.length else { return nil }
        let glyph = glyphIndexForCharacter(at: charIndex)
        guard glyph < numberOfGlyphs else { return nil }
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let loc = location(forGlyphAt: glyph)
        let font = (storage.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont) ?? MarkdownAttributed.proseFont
        let size: CGFloat = 7
        let y = line.minY + loc.y - font.xHeight / 2 - size / 2
        return NSRect(x: line.minX + loc.x + 2, y: y, width: size, height: size)
    }

    /// The union of the line fragments of a character range, full container width.
    func blockRect(_ range: NSRange, in container: NSTextContainer) -> NSRect? {
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        var union: NSRect?
        enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in
            union = union.map { $0.union(rect) } ?? rect
        }
        guard var r = union else { return nil }
        r.origin.x = 0
        r.size.width = container.size.width
        return r
    }

    /// Tight boxes around a run of text on each line it spans, from the font's own metrics.
    func textBoxes(_ range: NSRange, font: NSFont, in container: NSTextContainer) -> [NSRect] {
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return [] }
        var boxes: [NSRect] = []
        enumerateLineFragments(forGlyphRange: glyphs) { lineRect, _, _, lineGlyphs, _ in
            let piece = NSIntersectionRange(lineGlyphs, glyphs)
            guard piece.length > 0 else { return }
            let bounds = self.boundingRect(forGlyphRange: piece, in: container)
            let baseline = lineRect.minY + self.location(forGlyphAt: piece.location).y
            let top = baseline - font.ascender - 1.5
            let height = font.ascender - font.descender + 3
            boxes.append(NSRect(x: bounds.minX - 2, y: top, width: bounds.width + 4, height: height))
        }
        return boxes
    }
}

/// One stretch of the Bin Man's prose: selectable, links open in the browser, paths in inline
/// code reveal in Finder, code blocks get a copy button on hover.
final class MarkdownTextView: NSTextView {
    private(set) var blocks: [MarkdownBlock] = []
    private(set) var streaming = false
    private var codeBlocks: [MarkdownAttributed.CodeBlock] = []
    private var cachedHeight: (width: CGFloat, height: CGFloat)?
    private var hoveredCode: Int?
    private let copyButton = NSButton()
    private var caretTimer: Timer?
    var reduceMotion = false

    /// Shared with the measurer, so both wrap at the same places.
    private let codeBreaks = InlineCodeBreaks()

    private var chatLayout: ChatLayoutManager? { layoutManager as? ChatLayoutManager }

    init() {
        let storage = NSTextStorage()
        let layout = ChatLayoutManager()
        layout.delegate = codeBreaks
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 360, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 20), textContainer: container)
        isEditable = false
        isSelectable = true
        isRichText = true
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        linkTextAttributes = [.cursor: NSCursor.pointingHand]
        selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        setAccessibilityRole(.staticText)

        copyButton.bezelStyle = .inline
        copyButton.isBordered = false
        copyButton.imagePosition = .imageLeading
        copyButton.font = .systemFont(ofSize: ChatTheme.Size.meta, weight: .medium)
        copyButton.contentTintColor = .secondaryLabelColor
        copyButton.target = self
        copyButton.action = #selector(copyHoveredCode)
        copyButton.isHidden = true
        copyButton.setAccessibilityLabel("Copy code")
        setCopyTitle(copied: false)
        addSubview(copyButton)
    }

    required init?(coder: NSCoder) { nil }
    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
    }

    deinit { caretTimer?.invalidate() }

    override var isFlipped: Bool { true }

    func show(_ blocks: [MarkdownBlock], streaming: Bool) {
        guard blocks != self.blocks || streaming != self.streaming else { return }
        self.blocks = blocks
        self.streaming = streaming
        let (string, codeBlocks) = MarkdownAttributed.build(blocks, streaming: streaming)
        self.codeBlocks = codeBlocks
        chatLayout?.codeBlocks = codeBlocks
        textStorage?.setAttributedString(string)
        cachedHeight = nil
        setAccessibilityValue(string.string)
        updateCaretTimer()
        layoutCopyButton()
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    /// Measures with a layout manager of its own: the text view keeps its container as wide as
    /// its frame, so asking it about another width would give the old answer.
    private lazy var measurer: (NSLayoutManager, NSTextContainer) = {
        let layout = NSLayoutManager()
        layout.delegate = codeBreaks
        let container = NSTextContainer(size: NSSize(width: 360, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        textStorage?.addLayoutManager(layout)
        return (layout, container)
    }()

    func height(for width: CGFloat) -> CGFloat {
        let width = width.isFinite ? width : 10_000
        if let c = cachedHeight, c.width == width { return c.height }
        let (layout, container) = measurer
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        var h = layout.usedRect(for: container).height
        // TextKit leaves the last paragraph's own spacing off; a code block at the end needs its padding.
        if let last = codeBlocks.last, NSMaxRange(last.range) >= (textStorage?.length ?? 0) { h += MarkdownAttributed.codePad }
        h = ceil(h)
        cachedHeight = (width, h)
        return h
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let container = textContainer, container.size.width != newSize.width {
            container.size = NSSize(width: newSize.width, height: .greatestFiniteMagnitude)
        }
        layoutCopyButton()
    }

    // MARK: Caret

    private func updateCaretTimer() {
        let wantsPulse = streaming && !reduceMotion
        if wantsPulse, caretTimer == nil {
            let start = Date()
            caretTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let layout = self.chatLayout else { return }
                    let t = Date().timeIntervalSince(start)
                    layout.caretAlpha = 0.45 + 0.55 * (0.5 + 0.5 * cos(t * .pi * 1.6))
                    self.setNeedsDisplayForCaret()
                }
            }
        } else if !wantsPulse {
            caretTimer?.invalidate()
            caretTimer = nil
            chatLayout?.caretAlpha = 1
        }
    }

    private func setNeedsDisplayForCaret() {
        guard let storage = textStorage, storage.length > 0, let container = textContainer, let layout = chatLayout else { return }
        if let rect = layout.caretRect(at: storage.length - 2 >= 0 ? storage.length - 2 : 0, in: container) {
            setNeedsDisplay(rect.insetBy(dx: -4, dy: -4))
        }
    }

    // MARK: Hover: code copy buttons and paths

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        updateHover(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHover(at: nil)
    }

    private func updateHover(at point: NSPoint?) {
        var code: Int?
        var path: NSRange?
        if let point, let container = textContainer, let layout = chatLayout {
            for (i, block) in codeBlocks.enumerated() {
                if var r = layout.blockRect(block.range, in: container) {
                    r.origin.y += block.topGap
                    r.size.height -= block.topGap
                    if r.contains(point) { code = i; break }
                }
            }
            let index = characterIndexForInsertion(at: point)
            if let storage = textStorage, index < storage.length {
                var range = NSRange()
                if storage.attribute(.chatPath, at: index, effectiveRange: &range) != nil {
                    // Only when the pointer is really over the text, not past the end of the line.
                    let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                    if layout.boundingRect(forGlyphRange: glyphs, in: container).insetBy(dx: -3, dy: -2).contains(point) { path = range }
                }
            }
        }
        if code != hoveredCode {
            hoveredCode = code
            if code == nil { setCopyTitle(copied: false) }
            layoutCopyButton()
        }
        if path != chatLayout?.hoveredPath {
            chatLayout?.hoveredPath = path
            needsDisplay = true
        }
    }

    private func layoutCopyButton() {
        let index = hoveredCode ?? (NSWorkspace.shared.isVoiceOverEnabled ? codeBlocks.indices.first : nil)
        guard let index, index < codeBlocks.count, let container = textContainer, let layout = chatLayout,
              var rect = layout.blockRect(codeBlocks[index].range, in: container) else {
            copyButton.isHidden = true
            return
        }
        rect.origin.y += codeBlocks[index].topGap
        copyButton.sizeToFit()
        let size = copyButton.fittingSize
        copyButton.frame = NSRect(x: rect.maxX - size.width - 8, y: rect.minY + 4, width: size.width, height: 18)
        copyButton.isHidden = false
    }

    private func setCopyTitle(copied: Bool) {
        copyButton.title = copied ? "Copied" : "Copy"
        copyButton.image = NSImage(systemSymbolName: copied ? "checkmark" : "doc.on.doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        copyButton.sizeToFit()
    }

    @objc private func copyHoveredCode() {
        let index = hoveredCode ?? codeBlocks.indices.first
        guard let index, index < codeBlocks.count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(codeBlocks[index].code, forType: .string)
        setCopyTitle(copied: true)
        layoutCopyButton()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.setCopyTitle(copied: false)
            self?.layoutCopyButton()
        }
    }

    // MARK: Links and paths

    override func clicked(onLink link: Any, at charIndex: Int) {
        guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)) else { return }
        if url.scheme == MarkdownAttributed.revealScheme {
            Self.reveal(String(url.path.dropFirst()))
        } else if let url = InlineRun.openable(url.absoluteString) {
            NSWorkspace.shared.open(url)
        }
    }

    static func reveal(_ path: String) {
        // `~` as head office's tools mean it: Bin Man's home, not the environment's.
        let home = AppPaths.home
        let full = path == "~" ? home
            : path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2))) : URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: full.path) {
            NSWorkspace.shared.activateFileViewerSelecting([full])
        } else {
            NSSound.beep()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        if let storage = textStorage, index < storage.length, let path = storage.attribute(.chatPath, at: index, effectiveRange: nil) as? String {
            let item = NSMenuItem(title: "Show in Finder", action: #selector(revealFromMenu(_:)), keyEquivalent: "")
            item.representedObject = path
            item.target = self
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        return menu
    }

    @objc private func revealFromMenu(_ item: NSMenuItem) {
        if let path = item.representedObject as? String { Self.reveal(path) }
    }

    // Scrolling belongs to the transcript, not to this view.
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: cachedHeight?.height ?? NSView.noIntrinsicMetric)
    }
}
