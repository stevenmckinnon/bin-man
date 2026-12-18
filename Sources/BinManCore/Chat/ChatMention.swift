import Foundation

/// Something the user can point at in the chat with `@`: the kerb, or one of the bins from the
/// last scan. Typed as `@App caches`; the text is the source of truth, so a mention is just a
/// known name after an `@`, whether picked from the list or typed out.
///
/// What a mention sends to head office is what the chat already promises: names, sizes and dates.
public struct ChatMention: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case kerb
        case bin(id: String)
    }

    /// One of the biggest things in it, for the facts sent along.
    public struct Thing: Sendable, Hashable {
        public let path: String
        public let bytes: Int64
        public let modified: Date?

        public init(path: String, bytes: Int64, modified: Date?) {
            self.path = path
            self.bytes = bytes
            self.modified = modified
        }
    }

    public let kind: Kind
    /// As typed after the `@`, and as shown in the list.
    public let name: String
    public let bytes: Int64
    public let count: Int
    /// Biggest first; only the first few are sent.
    public let biggest: [Thing]

    public var id: String {
        switch kind {
        case .kerb: "kerb"
        case .bin(let id): "bin:\(id)"
        }
    }

    public init(kind: Kind, name: String, bytes: Int64, count: Int, biggest: [Thing] = []) {
        self.kind = kind
        self.name = name
        self.bytes = bytes
        self.count = count
        self.biggest = biggest
    }

    public static let kerbName = "Kerb"
}

public enum ChatMentions {
    /// The most rows the list shows.
    public static let limit = 8
    /// How many of a bin's biggest things go with a mention.
    public static let thingsSent = 3

    // MARK: The list

    /// What the list shows for `query` (the text typed after `@`): with nothing typed, the kerb and
    /// then bins biggest first; otherwise names that start with it, then names with a word that
    /// starts with it, then names that merely contain it. Bins with nothing in them aren't offered.
    public static func matches(_ query: String, in candidates: [ChatMention]) -> [ChatMention] {
        let offered = candidates.filter { $0.count > 0 }
        let ordered = offered.sorted { a, b in
            if (a.kind == .kerb) != (b.kind == .kerb) { return a.kind == .kerb }
            if a.bytes != b.bytes { return a.bytes > b.bytes }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(ordered.prefix(limit)) }
        func rank(_ m: ChatMention) -> Int? {
            let name = m.name
            if name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil { return 0 }
            let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            if words.contains(where: { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }) {
                return 1
            }
            if name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return 2 }
            return nil
        }
        let ranked = ordered.compactMap { m in rank(m).map { (m, $0) } }
        // A stable sort on rank keeps the kerb-then-biggest order within each rank.
        return Array(ranked.enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 < $1.element.1 : $0.offset < $1.offset }
            .map(\.element.0)
            .prefix(limit))
    }

    /// The `@…` being typed just before the caret, if any: the `@` must start the text or follow
    /// whitespace or an opening bracket, and nothing between it and the caret may break a line.
    /// Spaces are allowed (bin names have them), but once the query has a space and nothing
    /// matches any more, it's just a sentence with an `@` in it.
    public static func activeQuery(in text: String, caret: Int, candidates: [ChatMention]) -> (at: Int, query: String)? {
        let ns = text as NSString
        guard caret >= 0, caret <= ns.length else { return nil }
        let at = ns.range(of: "@", options: .backwards, range: NSRange(location: 0, length: caret))
        guard at.location != NSNotFound else { return nil }
        let atOffset = at.location
        let query = ns.substring(with: NSRange(location: atOffset + 1, length: caret - atOffset - 1))
        if query.contains(where: \.isNewline) { return nil }
        if atOffset > 0 {
            let prior = ns.substring(with: NSRange(location: atOffset - 1, length: 1))
            guard prior.allSatisfy(\.isWhitespace) || "([{\"'“‘".contains(prior) else { return nil }
        }
        // Inside a mention that's already whole: nothing to complete.
        if find(in: text, candidates: candidates).contains(where: { $0.range.location == atOffset && $0.range.location + $0.range.length <= caret }) {
            return nil
        }
        if query.contains(" "), matches(query, in: candidates).isEmpty { return nil }
        if query.count > 40 { return nil }
        return (atOffset, query)
    }

    // MARK: Finding them in text

    public struct Found: Sendable, Hashable {
        /// UTF-16 range of `@Name`, for the text view.
        public let range: NSRange
        public let mention: ChatMention
    }

    /// Every `@Name` in `text` that names a candidate, longest name first where two could match
    /// ("@App caches" over a bin called "App"). The name must end the text or be followed by
    /// something that isn't a letter or digit, so "@Logsy" isn't the Logs bin.
    public static func find(in text: String, candidates: [ChatMention]) -> [Found] {
        guard !candidates.isEmpty, text.contains("@") else { return [] }
        let ns = text as NSString
        let byLength = candidates.sorted { $0.name.count > $1.name.count }
        var found: [Found] = []
        var search = NSRange(location: 0, length: ns.length)
        while true {
            let at = ns.range(of: "@", options: [], range: search)
            guard at.location != NSNotFound else { break }
            var next = at.location + 1
            if at.location == 0 || isBoundary(ns.character(at: at.location - 1), before: true) {
                for candidate in byLength {
                    let nameLength = (candidate.name as NSString).length
                    let nameRange = NSRange(location: at.location + 1, length: nameLength)
                    guard nameRange.location + nameRange.length <= ns.length,
                          ns.compare(candidate.name, options: [.caseInsensitive, .diacriticInsensitive], range: nameRange) == .orderedSame
                    else { continue }
                    let end = nameRange.location + nameRange.length
                    guard end == ns.length || isBoundary(ns.character(at: end), before: false) else { continue }
                    found.append(Found(range: NSRange(location: at.location, length: nameLength + 1), mention: candidate))
                    next = end
                    break
                }
            }
            guard next < ns.length else { break }
            search = NSRange(location: next, length: ns.length - next)
        }
        return found
    }

    private static func isBoundary(_ unit: unichar, before: Bool) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return true }
        if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) { return false }
        // "me@Logs" is an address, not a mention; after the name, an underscore runs it on.
        return before ? scalar != "@" && scalar != "." : scalar != "_"
    }

    // MARK: What goes to head office

    /// The prompt for `text`: each `@Name` becomes the plain name in quotes, and the facts about
    /// what was mentioned follow in a `[Mentioned]` block, each mention once. Text without
    /// mentions comes back as it was.
    public static func expand(_ text: String, candidates: [ChatMention], now: Date = Date()) -> String {
        let found = find(in: text, candidates: candidates)
        guard !found.isEmpty else { return text }
        let ns = NSMutableString(string: text)
        for f in found.reversed() {
            ns.replaceCharacters(in: f.range, with: "\"\(f.mention.name)\"")
        }
        var seen = Set<String>()
        let lines = found.map(\.mention).filter { seen.insert($0.id).inserted }.map { describe($0, now: now) }
        return (ns as String) + "\n\n[Mentioned]\n" + lines.joined(separator: "\n")
    }

    static func describe(_ m: ChatMention, now: Date) -> String {
        let things = m.count == 1 ? "1 thing" : "\(m.count) things"
        var line: String
        switch m.kind {
        case .kerb: line = "- The kerb (put out, waiting for collection): \(m.bytes.bytesString), \(things)."
        case .bin(let id): line = "- Bin \"\(m.name)\" (\(id)): \(m.bytes.bytesString), \(things)."
        }
        let shown = m.biggest.prefix(thingsSent)
        if !shown.isEmpty {
            line += " Biggest:"
            let ages = RelativeDateTimeFormatter()
            for t in shown {
                let path = (t.path as NSString).abbreviatingWithTildeInPath
                let age = t.modified.map { ", modified " + ages.localizedString(for: $0, relativeTo: now) } ?? ""
                line += "\n  \(path) (\(t.bytes.bytesString)\(age))"
            }
        }
        return line
    }
}
