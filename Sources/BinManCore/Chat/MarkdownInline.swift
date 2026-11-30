import Foundation

/// A stretch of text with one set of styles, from `MarkdownInline.parse`.
public struct InlineRun: Equatable, Sendable {
    public var text: String
    public var bold = false
    public var italic = false
    public var strike = false
    public var code = false
    /// A link's destination. Empty while the URL of a streaming link hasn't arrived.
    public var link: String?

    public init(_ text: String, bold: Bool = false, italic: Bool = false, strike: Bool = false,
                code: Bool = false, link: String? = nil) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.strike = strike
        self.code = code
        self.link = link
    }

    var sameStyle: (Bool, Bool, Bool, Bool, String?) { (bold, italic, strike, code, link) }

    /// Where a link may lead when it's clicked: the web, or a new email. Anything else (`file:`,
    /// `smb:`, an app's own scheme) is only ever text: what Claude writes can be steered by file names.
    public var openableURL: URL? { link.flatMap(Self.openable) }

    public static func openable(_ link: String) -> URL? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https": return url.host?.isEmpty == false ? url : nil
        case "mailto": return url
        default: return nil
        }
    }

    /// Inline code that names a place on disk (`~/Library/Caches`, `/Users/…`), for "Show in Finder".
    public var path: String? {
        guard code else { return nil }
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("~/") || t == "~" || t.hasPrefix("/Users/") || t.hasPrefix("/Applications/") || t.hasPrefix("/Library/") else { return nil }
        guard !t.contains("\n"), !t.contains("*") else { return nil }
        return t
    }
}

/// Bold, italic, strikethrough, inline code, links and bare URLs, our own way so that half-finished
/// markup can be handled while text streams in.
///
/// With `streaming: true`, an opening marker with no closer yet styles everything after it
/// (`**Bold so far` is bold), so nothing re-styles when the closer arrives, and a link whose URL is
/// still coming shows as a link already. Finished text that never closes a marker shows it literally.
public enum MarkdownInline {
    public static func parse(_ text: String, streaming: Bool = false) -> [InlineRun] {
        let p = InlineParser(chars: Array(text), streaming: streaming)
        var out: [InlineRun] = []
        p.parse(0, p.chars.count, style: InlineRun(""), into: &out)
        return merge(out)
    }

    /// Plain text with the markup taken out (for accessibility and copy).
    public static func plain(_ text: String) -> String {
        parse(text).map(\.text).joined()
    }

    static func merge(_ runs: [InlineRun]) -> [InlineRun] {
        var out: [InlineRun] = []
        for run in runs where !run.text.isEmpty {
            if let last = out.last, last.sameStyle == run.sameStyle {
                out[out.count - 1].text += run.text
            } else {
                out.append(run)
            }
        }
        return out
    }
}

private struct InlineParser {
    let chars: [Character]
    let streaming: Bool

    func at(_ i: Int) -> Character? { i >= 0 && i < chars.count ? chars[i] : nil }

    func runLength(_ i: Int, _ c: Character, limit: Int) -> Int {
        var n = 0
        while i + n < limit, chars[i + n] == c { n += 1 }
        return n
    }

    static let punctuation = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")

    func parse(_ start: Int, _ end: Int, style: InlineRun, into out: inout [InlineRun]) {
        var buffer = ""
        func flush() {
            if !buffer.isEmpty { var r = style; r.text = buffer; out.append(r); buffer = "" }
        }
        var i = start
        while i < end {
            let c = chars[i]
            // Backslash escapes.
            if c == "\\", let next = at(i + 1), i + 1 < end, Self.punctuation.contains(next) {
                buffer.append(next); i += 2; continue
            }
            // Code spans: everything inside is literal.
            if c == "`" {
                let n = runLength(i, "`", limit: end)
                if let close = findBackticks(n, from: i + n, end: end) {
                    flush()
                    var content = String(chars[(i + n)..<close])
                    if content.count >= 2, content.first == " ", content.last == " ", content.contains(where: { $0 != " " }) {
                        content = String(content.dropFirst().dropLast())
                    }
                    var r = style; r.code = true; r.text = content.replacingOccurrences(of: "\n", with: " ")
                    out.append(r)
                    i = close + n
                    continue
                } else if streaming, end == chars.count {
                    flush()
                    var r = style; r.code = true; r.text = String(chars[(i + n)..<end])
                    out.append(r)
                    return
                }
                buffer += String(repeating: "`", count: n); i += n; continue
            }
            // Links: [text](url)
            if c == "[", let link = findLink(i, end: end) {
                flush()
                var inner = style
                inner.link = link.url
                parse(i + 1, link.textEnd, style: inner, into: &out)
                i = link.next
                continue
            }
            // Bare URLs.
            if c == "h", style.link == nil, !style.code, isWordStart(i), let urlEnd = bareURL(i, end: end) {
                flush()
                var r = style; r.link = String(chars[i..<urlEnd]); r.text = String(chars[i..<urlEnd])
                out.append(r)
                i = urlEnd
                continue
            }
            // Emphasis.
            if c == "*" || c == "_" || c == "~" {
                let n = runLength(i, c, limit: end)
                if let span = emphasis(at: i, char: c, run: n, end: end, style: style) {
                    flush()
                    parse(span.start, span.end, style: span.style, into: &out)
                    i = span.next
                    continue
                }
                buffer += String(repeating: c, count: n); i += n; continue
            }
            buffer.append(c)
            i += 1
        }
        flush()
    }

    // MARK: Emphasis

    func isWordStart(_ i: Int) -> Bool {
        guard let prev = at(i - 1) else { return true }
        return prev.isWhitespace || "([<\"'".contains(prev)
    }

    /// Opens bold/italic/strike at `i` if it can: the styled content's range and where parsing carries on.
    func emphasis(at i: Int, char c: Character, run n: Int, end: Int,
                  style: InlineRun) -> (start: Int, end: Int, next: Int, style: InlineRun)? {
        guard let next = at(i + n), i + n < end, !next.isWhitespace else { return nil }
        // Underscores inside words (snake_case) are just underscores.
        if c == "_", let prev = at(i - 1), prev.isLetter || prev.isNumber { return nil }
        let want: Int
        switch c {
        case "~": guard n == 2 else { return nil }; want = 2
        default: want = min(n, 3)
        }
        var inner = style
        if c == "~" { inner.strike = true } else {
            if want >= 2 { inner.bold = true }
            if want == 1 || want == 3 { inner.italic = true }
        }
        let contentStart = i + want
        if let close = findCloser(c, want: want, from: contentStart, end: end) {
            return (contentStart, close.start, close.next, inner)
        }
        if streaming, end == chars.count {
            // Still arriving: style the rest optimistically.
            return (contentStart, end, end, inner)
        }
        return nil
    }

    /// The closing run for an emphasis opened with `want` markers. A longer run closes with its
    /// last markers (`**bold *and italic***`).
    func findCloser(_ c: Character, want: Int, from: Int, end: Int) -> (start: Int, next: Int)? {
        var j = from
        while j < end {
            let ch = chars[j]
            if ch == "\\" { j += 2; continue }
            if ch == "`" {
                let n = runLength(j, "`", limit: end)
                if let close = findBackticks(n, from: j + n, end: end) { j = close + n; continue }
                j += n; continue
            }
            if ch == c {
                let n = runLength(j, c, limit: end)
                let prev = at(j - 1)
                let leftOK = prev.map { !$0.isWhitespace } ?? false
                let after = at(j + n)
                let underscoreOK = c != "_" || after.map { !($0.isLetter || $0.isNumber) } ?? true
                if leftOK, underscoreOK, j > from {
                    switch want {
                    case 1 where n % 2 == 1: return (j + n - 1, j + n)
                    case 2 where n >= 2 && n != 3: return (j + n - 2, j + n)
                    case 2 where n == 3: return (j + 1, j + 3)
                    case 3 where n >= 3: return (j + n - 3, j + n)
                    default: break
                    }
                }
                j += n
                continue
            }
            j += 1
        }
        return nil
    }

    func findBackticks(_ n: Int, from: Int, end: Int) -> Int? {
        var j = from
        while j < end {
            if chars[j] == "`" {
                let m = runLength(j, "`", limit: end)
                if m == n { return j }
                j += m
            } else {
                j += 1
            }
        }
        return nil
    }

    // MARK: Links

    func findLink(_ i: Int, end: Int) -> (textEnd: Int, url: String, next: Int)? {
        var depth = 0
        var j = i + 1
        while j < end {
            let ch = chars[j]
            if ch == "\\" { j += 2; continue }
            if ch == "`" {
                let n = runLength(j, "`", limit: end)
                if let close = findBackticks(n, from: j + n, end: end) { j = close + n; continue }
            }
            if ch == "[" { depth += 1 }
            if ch == "]" {
                if depth == 0 { break }
                depth -= 1
            }
            if ch == "\n", at(j + 1) == "\n" { return nil }
            j += 1
        }
        guard j < end, chars[j] == "]", j > i + 1 else { return nil }
        guard at(j + 1) == "(" else { return nil }
        var k = j + 2
        var url = ""
        while k < end, chars[k] != ")" {
            if chars[k].isWhitespace { break }
            url.append(chars[k]); k += 1
        }
        if k < end, chars[k] == ")" { return (j, url, k + 1) }
        // A title ("url "title"") is skipped up to the closing paren.
        if k < end, chars[k].isWhitespace, let close = chars[k..<end].firstIndex(of: ")") { return (j, url, close + 1) }
        if streaming, end == chars.count { return (j, "", end) }
        return nil
    }

    func bareURL(_ i: Int, end: Int) -> Int? {
        let s = String(chars[i..<min(end, i + 8)])
        guard s.hasPrefix("https://") || s.hasPrefix("http://") else { return nil }
        var j = i
        while j < end, !chars[j].isWhitespace, chars[j] != "<", chars[j] != ">" { j += 1 }
        // Trailing punctuation belongs to the sentence, not the URL.
        while j > i, ".,;:!?'\")*_".contains(chars[j - 1]) {
            if chars[j - 1] == ")", chars[i..<j].contains("(") { break }
            j -= 1
        }
        let host = String(chars[i..<j]).replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        return host.isEmpty ? nil : j
    }
}
