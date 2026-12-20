import Foundation

/// Release versions ("0.19.0"), compared part by part as numbers, so 0.10.0 comes after 0.9.0.
/// Anything after a "-" or "+" is ignored, and a missing part counts as 0 ("1.0" == "1.0.0").
public enum ReleaseVersion {
    /// The numeric parts, or nil when it doesn't start with one ("Development build").
    public static func parts(_ version: String) -> [Int]? {
        let core = version.split(whereSeparator: { $0 == "-" || $0 == "+" || $0 == " " }).first.map(String.init) ?? ""
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }
    }

    /// True when `a` is a later release than `b`. False whenever either isn't a version.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// "What's new" after an update: he mentions it once, the first time a newer version runs.
public enum WhatsNew {
    public struct Step: Equatable, Sendable {
        /// Say what's new this launch.
        public let show: Bool
        /// What to remember as the last version seen (unchanged when nil).
        public let remember: String?
    }

    /// `lastSeen` is the newest version that has run before; `running` is this one.
    ///
    /// The first run ever remembers the version and says nothing (the welcome does the talking).
    /// The development build shares the installed app's records, so an older version running
    /// never lowers what's remembered: going back to the installed copy doesn't announce it again.
    public static func step(lastSeen: String?, running: String?) -> Step {
        guard let running, ReleaseVersion.parts(running) != nil else { return Step(show: false, remember: nil) }
        guard let lastSeen, ReleaseVersion.parts(lastSeen) != nil else { return Step(show: false, remember: running) }
        guard ReleaseVersion.isNewer(running, than: lastSeen) else { return Step(show: false, remember: nil) }
        return Step(show: true, remember: running)
    }
}

/// A version Sparkle has offered and the person hasn't dealt with yet: the menu bar dot and the
/// glance's pill stay until it's installed or seen to.
public enum UpdateNotice {
    /// The waiting version, or nil once the running copy has caught up with it.
    public static func stillWaiting(_ waiting: String?, running: String?) -> String? {
        guard let waiting, !waiting.isEmpty else { return nil }
        guard let running else { return waiting }
        return ReleaseVersion.isNewer(waiting, than: running) ? waiting : nil
    }
}

/// One release's notes (`release-notes/X.Y.Z.md`, copied into the app as WhatsNew.md): a headline
/// paragraph, a list of changes, and sometimes a closing line.
public struct ReleaseNotes: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// The bold lead-in ("AI tools, a new green bin."), without its asterisks. May be empty.
        public let title: String
        /// The rest of the line, still with any inline Markdown.
        public let body: String
    }

    public let headline: String
    public let items: [Item]
    public let closing: String?

    /// Nil when there's nothing to show.
    public static func parse(_ markdown: String) -> ReleaseNotes? {
        var headline: [String] = [], items: [Item] = [], closing: [String] = []
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                items.append(item(String(line.dropFirst(2))))
            } else if items.isEmpty {
                headline.append(line)
            } else {
                closing.append(line)
            }
        }
        let head = headline.joined(separator: " ")
        guard !head.isEmpty || !items.isEmpty else { return nil }
        return ReleaseNotes(headline: head, items: items, closing: closing.isEmpty ? nil : closing.joined(separator: " "))
    }

    private static func item(_ text: String) -> Item {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("**"), let end = t.range(of: "**", range: t.index(t.startIndex, offsetBy: 2)..<t.endIndex) else {
            return Item(title: "", body: t)
        }
        let title = String(t[t.index(t.startIndex, offsetBy: 2)..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
        let body = String(t[end.upperBound...]).trimmingCharacters(in: .whitespaces)
        return Item(title: title, body: body)
    }
}
