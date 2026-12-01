import Foundation

/// Taking paths apart by what separates them, the byte `/`, and never by Swift's characters: a name
/// that starts with a combining mark or a joiner makes one character with the slash before it, so
/// `lastIndex(of: "/")`, `split` and `hasPrefix("…/")` don't see that slash.
enum PathText {
    private static let slash = UInt8(ascii: "/")

    /// "/a/b/c" → ["/a/b", "/a"].
    static func ancestors(of path: String) -> [String] {
        var out: [String] = []
        var current = Substring(path)
        while let i = current.utf8.lastIndex(of: slash), i != current.startIndex {
            current = current[..<i]
            out.append(String(current))
        }
        return out
    }

    static func parts(_ path: String) -> [String] {
        path.utf8.split(separator: slash).map { String(Substring($0)) }
    }

    /// Whether `path` is somewhere inside `folder`. Compares as given: both resolved, both lowercased or neither.
    static func isInside(_ path: String, _ folder: String) -> Bool {
        var parent = Substring(folder)
        while parent.utf8.last == slash { parent = Substring(parent.utf8.dropLast()) }
        let ours = path.utf8, theirs = parent.utf8
        if ours.count > theirs.count, ours.starts(with: theirs), ours[ours.index(ours.startIndex, offsetBy: theirs.count)] == slash { return true }
        // The same name can be spelled with different bytes (é as one or two).
        guard !theirs.allSatisfy({ $0 < 0x80 }) else { return false }
        return ancestors(of: path).contains { $0 == parent }
    }
}
