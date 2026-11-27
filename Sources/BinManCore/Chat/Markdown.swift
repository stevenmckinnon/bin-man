import Foundation

/// The markdown head office writes, split into blocks. Deliberately small: the blocks a chat answer
/// uses (paragraphs, lists nested one level, fenced code, quotes, rules, modest headings, simple
/// tables), parsed line by line.
///
/// `streaming: true` is for text that is still arriving. It never shows a half-typed block marker
/// (a lone `-`, `1.`, `#`, `>` or the first backticks of a fence on the last line are held back
/// until the line says what it is), an unclosed code fence is a code block that is still filling,
/// and a table header with no separator yet is already a table. So a block never changes kind as
/// the rest of it arrives, which is what makes streaming text not flicker.
public enum MarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case list(MarkdownList)
    /// `closed` is false while the closing fence hasn't arrived.
    case code(language: String?, code: String, closed: Bool)
    case quote([MarkdownBlock])
    case rule
    case table(MarkdownTable)
}

public struct MarkdownList: Equatable, Sendable {
    public var ordered: Bool
    /// The first item's number, for ordered lists.
    public var start: Int
    public var items: [MarkdownListItem]

    public init(ordered: Bool, start: Int = 1, items: [MarkdownListItem]) {
        self.ordered = ordered
        self.start = start
        self.items = items
    }
}

public struct MarkdownListItem: Equatable, Sendable {
    /// Inline markdown.
    public var text: String
    /// One level of nesting; anything deeper is flattened into this level.
    public var children: MarkdownList?

    public init(text: String, children: MarkdownList? = nil) {
        self.text = text
        self.children = children
    }
}

public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable { case leading, center, trailing }
    public var header: [String]
    public var alignments: [Alignment]
    public var rows: [[String]]

    public init(header: [String], alignments: [Alignment], rows: [[String]]) {
        self.header = header
        self.alignments = alignments
        self.rows = rows
    }
}

public enum Markdown {
    public static func parse(_ text: String, streaming: Bool = false) -> [MarkdownBlock] {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if streaming, let last = lines.last, !isInsideOpenFence(lines.dropLast()), isPartialMarker(last) {
            lines.removeLast()
        }
        var parser = BlockParser(lines: lines, streaming: streaming)
        return parser.parse()
    }

    /// A last line that is only the start of a block marker: too early to say what it'll be.
    static func isPartialMarker(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return false }
        if t.count <= 2, t.allSatisfy({ "-*+_`~".contains($0) }) { return true }
        if t.allSatisfy({ $0 == "#" }) && t.count <= 6 { return true }
        if t == ">" || t == "|" { return true }
        // "1", "12", "3." or "3)": a numbered item whose text hasn't arrived.
        let digits = t.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let rest = t.dropFirst(digits.count)
            return rest.isEmpty || rest == "." || rest == ")"
        }
        return false
    }

    static func isInsideOpenFence<S: Sequence>(_ lines: S) -> Bool where S.Element == String {
        var open: (char: Character, count: Int)?
        for line in lines {
            guard let fence = BlockParser.fence(line) else { continue }
            if let o = open {
                if fence.char == o.char, fence.count >= o.count, fence.info.isEmpty { open = nil }
            } else {
                open = (fence.char, fence.count)
            }
        }
        return open != nil
    }
}

private struct BlockParser {
    let lines: [String]
    let streaming: Bool
    var i = 0

    init(lines: [String], streaming: Bool) {
        self.lines = lines
        self.streaming = streaming
    }

    mutating func parse() -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { i += 1; continue }
            if let fence = Self.fence(line) {
                blocks.append(code(opening: fence))
            } else if Self.isRule(line) {
                blocks.append(.rule); i += 1
            } else if let heading = Self.heading(line) {
                blocks.append(.heading(level: heading.level, text: heading.text)); i += 1
            } else if Self.quoteContent(line) != nil {
                blocks.append(quote())
            } else if Self.listMarker(line) != nil {
                blocks.append(.list(list()))
            } else if let table = table() {
                blocks.append(.table(table))
            } else {
                blocks.append(.paragraph(paragraph()))
            }
        }
        return blocks
    }

    // MARK: Fences

    struct Fence { var char: Character; var count: Int; var indent: Int; var info: String }

    static func fence(_ line: String) -> Fence? {
        let indent = line.prefix { $0 == " " }.count
        guard indent <= 3 else { return nil }
        let rest = line.dropFirst(indent)
        guard let c = rest.first, c == "`" || c == "~" else { return nil }
        let count = rest.prefix { $0 == c }.count
        guard count >= 3 else { return nil }
        let info = rest.dropFirst(count).trimmingCharacters(in: .whitespaces)
        // A backtick fence's info string can't contain backticks (that's inline code instead).
        if c == "`", info.contains("`") { return nil }
        return Fence(char: c, count: count, indent: indent, info: info)
    }

    mutating func code(opening: Fence) -> MarkdownBlock {
        i += 1
        var body: [String] = []
        var closed = false
        while i < lines.count {
            let line = lines[i]
            if let f = Self.fence(line), f.char == opening.char, f.count >= opening.count, f.info.isEmpty {
                closed = true
                i += 1
                break
            }
            // Drop up to the fence's own indent, like CommonMark.
            var l = Substring(line)
            var dropped = 0
            while dropped < opening.indent, l.first == " " { l = l.dropFirst(); dropped += 1 }
            body.append(String(l))
            i += 1
        }
        let language = opening.info.split(separator: " ").first.map(String.init)
        return .code(language: language?.isEmpty == false ? language : nil, code: body.joined(separator: "\n"), closed: closed)
    }

    // MARK: Single-line blocks

    static func isRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard let c = t.first, c == "-" || c == "*" || c == "_" else { return false }
        let marks = t.filter { $0 != " " }
        return marks.count >= 3 && marks.allSatisfy { $0 == c } && line.prefix(while: { $0 == " " }).count <= 3
    }

    static func heading(_ line: String) -> (level: Int, text: String)? {
        let t = line.drop { $0 == " " }
        guard line.count - t.count <= 3 else { return nil }
        let hashes = t.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = t.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // Closing hashes ("## Title ##") are decoration.
        if let r = text.range(of: #"\s+#+$"#, options: .regularExpression) { text.removeSubrange(r) }
        else if text.allSatisfy({ $0 == "#" }) { text = "" }
        return (hashes, text)
    }

    static func quoteContent(_ line: String) -> String? {
        let t = line.drop { $0 == " " }
        guard line.count - t.count <= 3, t.first == ">" else { return nil }
        var rest = t.dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        return String(rest)
    }

    mutating func quote() -> MarkdownBlock {
        var inner: [String] = []
        while i < lines.count, let content = Self.quoteContent(lines[i]) {
            inner.append(content)
            i += 1
        }
        // Only the quote at the very end of the text is still arriving.
        let streamingHere = streaming && i == lines.count
        var parser = BlockParser(lines: inner, streaming: streamingHere)
        return .quote(parser.parse())
    }

    // MARK: Lists

    struct Marker { var indent: Int; var ordered: Bool; var number: Int; var content: String; var bullet: Character }

    static func listMarker(_ line: String) -> Marker? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        guard let first = rest.first else { return nil }
        if "-*+".contains(first) {
            let after = rest.dropFirst()
            guard after.isEmpty || after.first == " " || after.first == "\t" else { return nil }
            return Marker(indent: indent, ordered: false, number: 1,
                          content: after.trimmingCharacters(in: .whitespaces), bullet: first)
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let after = rest.dropFirst(digits.count)
        guard let delim = after.first, delim == "." || delim == ")" else { return nil }
        let tail = after.dropFirst()
        guard tail.isEmpty || tail.first == " " || tail.first == "\t" else { return nil }
        return Marker(indent: indent, ordered: true, number: Int(digits) ?? 1,
                      content: tail.trimmingCharacters(in: .whitespaces), bullet: delim)
    }

    func startsOtherBlock(_ line: String) -> Bool {
        Self.fence(line) != nil || Self.isRule(line) || Self.heading(line) != nil || Self.quoteContent(line) != nil
    }

    mutating func list() -> MarkdownList {
        guard let first = Self.listMarker(lines[i]) else { return MarkdownList(ordered: false, items: []) }
        var list = MarkdownList(ordered: first.ordered, start: first.number, items: [])
        let base = first.indent
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                // A blank line ends the list unless the list carries on after it.
                var j = i + 1
                while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
                guard j < lines.count else { i = j; break }
                if let m = Self.listMarker(lines[j]), m.indent > base + 1 || (m.ordered == first.ordered) {
                    i = j; continue
                }
                let indent = lines[j].prefix { $0 == " " }.count
                if indent >= base + 2, !list.items.isEmpty { i = j; continue }
                break
            }
            if Self.isRule(line) { break }
            if let m = Self.listMarker(line) {
                if m.indent >= base + 2, !list.items.isEmpty {
                    // A nested item (anything deeper than one level joins that level).
                    var children = list.items[list.items.count - 1].children
                        ?? MarkdownList(ordered: m.ordered, start: m.number, items: [])
                    children.items.append(MarkdownListItem(text: m.content))
                    list.items[list.items.count - 1].children = children
                } else if m.ordered == first.ordered {
                    list.items.append(MarkdownListItem(text: m.content))
                } else {
                    break // A different kind of list starts.
                }
                i += 1
                continue
            }
            if startsOtherBlock(line) { break }
            // A continuation line belongs to the last item (or its last child).
            guard !list.items.isEmpty else { break }
            let text = line.trimmingCharacters(in: .whitespaces)
            let last = list.items.count - 1
            if var children = list.items[last].children, !children.items.isEmpty,
               line.prefix(while: { $0 == " " }).count >= base + 4 {
                children.items[children.items.count - 1].text += "\n" + text
                list.items[last].children = children
            } else {
                list.items[last].text += (list.items[last].text.isEmpty ? "" : "\n") + text
            }
            i += 1
        }
        return list
    }

    // MARK: Tables

    static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|"), !t.hasSuffix("\\|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func separator(_ line: String) -> [MarkdownTable.Alignment]? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.allSatisfy({ "|:- ".contains($0) }) else { return nil }
        let parts = cells(t)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.contains("-") }) else { return nil }
        return parts.map { p in
            switch (p.hasPrefix(":"), p.hasSuffix(":")) {
            case (true, true): .center
            case (false, true): .trailing
            default: .leading
            }
        }
    }

    mutating func table() -> MarkdownTable? {
        let line = lines[i]
        guard line.contains("|") else { return nil }
        let header = Self.cells(line)
        guard header.count >= 2 || line.trimmingCharacters(in: .whitespaces).hasPrefix("|") else { return nil }
        var alignments: [MarkdownTable.Alignment]
        if i + 1 < lines.count, let a = Self.separator(lines[i + 1]) {
            alignments = a
            i += 2
        } else if streaming, line.trimmingCharacters(in: .whitespaces).hasPrefix("|"),
                  lines[(i + 1)...].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            // The header row is in and the separator isn't yet: it's a table already.
            i = lines.count
            return MarkdownTable(header: header, alignments: header.map { _ in .leading }, rows: [])
        } else {
            return nil
        }
        var rows: [[String]] = []
        while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
            var row = Self.cells(lines[i])
            if row.count < header.count { row += Array(repeating: "", count: header.count - row.count) }
            rows.append(Array(row.prefix(max(header.count, 1))))
            i += 1
        }
        if alignments.count < header.count { alignments += Array(repeating: .leading, count: header.count - alignments.count) }
        return MarkdownTable(header: header, alignments: Array(alignments.prefix(header.count)), rows: rows)
    }

    // MARK: Paragraphs

    mutating func paragraph() -> String {
        var parts: [String] = []
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { break }
            if !parts.isEmpty {
                if startsOtherBlock(line) { break }
                // Bullets and numbered items interrupt a paragraph: models often skip the blank line.
                if Self.listMarker(line).map({ !$0.content.isEmpty }) == true { break }
                if line.contains("|"), i + 1 < lines.count, Self.separator(lines[i + 1]) != nil { break }
            }
            parts.append(line.trimmingCharacters(in: .whitespaces))
            i += 1
        }
        return parts.joined(separator: "\n")
    }
}
