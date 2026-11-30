import Foundation

/// How much of a list is ticked: what a "Select all" checkbox shows. Pure.
///
/// For a bin or a section it counts what its checkbox can put out or take in, and nothing else. A
/// thing that's out for another reason (another bin's, or part of an uninstall), or that's covered by
/// its own folder being out, isn't this bin's to tick or untick, so it isn't counted: the checkbox
/// can always get to "all" and back to "none".
public struct TickTally: Sendable, Equatable {
    public enum State: Sendable, Equatable { case none, some, all }

    public private(set) var count = 0
    public private(set) var bytes: Int64 = 0
    public private(set) var ticked = 0
    public private(set) var tickedBytes: Int64 = 0

    public init() {}

    public init(_ items: some Sequence<ScanItem>, binID: String, kerb: KerbStore) {
        // Most of a bin is in a handful of folders, so "is its folder out?" is asked once for each.
        var covered: [Substring: Bool] = [:]
        for item in items {
            let path = item.path
            if let owner = kerb.binID(ofPath: path) {
                if owner == binID { add(item.bytes, ticked: true) }
            } else {
                let folder = path[..<(path.lastIndex(of: "/") ?? path.startIndex)]
                let isCovered: Bool
                if let known = covered[folder] {
                    isCovered = known
                } else {
                    isCovered = kerb.covers(path: path)
                    covered[folder] = isCovered
                }
                if !isCovered { add(item.bytes, ticked: false) }
            }
        }
    }

    public mutating func add(_ itemBytes: Int64, ticked isTicked: Bool) {
        count += 1
        bytes += itemBytes
        if isTicked {
            ticked += 1
            tickedBytes += itemBytes
        }
    }

    public var isEmpty: Bool { count == 0 }
    public var state: State { ticked == 0 ? .none : ticked == count ? .all : .some }
    /// What a click does: from "some" it selects the rest, from "all" it deselects.
    public var clickSelects: Bool { state != .all }

    // MARK: Words

    /// Beside the checkbox: "Select all · 22 items · 1.81 GB", "Select all · 5 of 22 selected · 900 MB".
    /// What it does comes first, so a narrow window cuts off the rest.
    public func title(crumbs: Bool = false) -> String {
        let what = crumbs ? "all crumbs" : "all"
        switch state {
        case .none: return "Select \(what) · \(items) · \(bytes.sizeLabel)"
        case .some: return "Select \(what) · \(part) · \(tickedBytes.sizeLabel)"
        case .all: return "Deselect \(what) · \(items) · \(bytes.sizeLabel)"
        }
    }

    /// Where the total is said elsewhere (head office's card).
    public var shortTitle: String {
        switch state {
        case .none: "Select all"
        case .some: "Select all · \(part)"
        case .all: "Deselect all"
        }
    }

    /// For VoiceOver, which has no heading to go by: what it selects and how much.
    /// `of`: the section, project or app, when it isn't the whole bin.
    public func spoken(of name: String? = nil, crumbs: Bool = false) -> String {
        let verb = state == .all ? "Deselect" : "Select"
        let what = (crumbs ? "all crumbs" : "all") + (name.map { " in \($0)" } ?? "")
        return state == .some ? "\(verb) \(what), \(part), \(tickedBytes.sizeLabel)" : "\(verb) \(what), \(items), \(bytes.sizeLabel)"
    }

    private var part: String { "\(ticked.formatted()) of \(count.formatted()) selected" }
    private var items: String { "\(count.formatted()) item\(count == 1 ? "" : "s")" }
}

/// The plain words around a "Select all" row.
public enum SelectAllText {
    /// Under it. `unlisted`: how many of what it covers are past the end of a capped list.
    public static func note(unlisted: Int, crumbs: Bool) -> String {
        if crumbs { return "Caches, logs and the like. Data is ticked one at a time. Nothing moves until you collect." }
        if unlisted > 0 {
            return "Includes \(unlisted.formatted()) smaller thing\(unlisted == 1 ? "" : "s") not listed here. Nothing moves until you collect."
        }
        return "Ticked things go on the kerb. Nothing moves until you collect."
    }

    /// The last row of a capped list.
    public static func more(count: Int, bytes: Int64) -> String {
        "And \(count.formatted()) smaller thing\(count == 1 ? "" : "s"), \(bytes.bytesString) in all. Select all covers \(count == 1 ? "it" : "them") too."
    }
}

extension KerbStore {
    /// A folder it's inside is out, so it's going anyway.
    public func covers(path: String) -> Bool { Self.ancestors(of: path).contains(where: contains(path:)) }

    /// Which of these this bin has out: what "Deselect all" takes in.
    public func outOf(_ items: some Sequence<ScanItem>, binID: String) -> [String] {
        items.lazy.map(\.path).filter { self.binID(ofPath: $0) == binID }
    }
}

extension ScanResult {
    /// The rows as the list shows them, top to bottom, at most `limit` to a group: what the arrow keys
    /// and a shift-click go through. Only what has a checkbox.
    public func listedRows(limit: Int) -> [ScanItem] {
        if category.isTrash { return [] }
        if category.id == CleanupCategory.movedOutID { return leftoverGroups.flatMap(\.items) }
        if category.id == CleanupCategory.projectsID { return projectGroups.flatMap { $0.items.prefix(limit) } }
        let sections = sections
        return sections.count > 1 ? sections.flatMap { $0.items.prefix(limit) } : Array(items.prefix(limit))
    }

    /// What one go at several rows may tick (a shift-click, or Space on several): all of them, except
    /// in "Moved out", where an app's data is only ever ticked one thing at a time.
    public func tickableTogether(_ rows: [ScanItem]) -> [ScanItem] {
        rows.count > 1 && category.id == CleanupCategory.movedOutID ? rows.filter { $0.leftover?.rebuildable == true } : rows
    }

    /// How many of `putAllItems` are past the end of a capped list.
    public func unlisted(limit: Int) -> Int {
        switch category.id {
        case CleanupCategory.movedOutID: return 0
        case CleanupCategory.projectsID: return projectGroups.reduce(0) { $0 + max(0, $1.items.count - limit) }
        default:
            var counts: [String: Int] = [:]
            for item in items { counts[item.sourceID, default: 0] += 1 }
            return counts.count > 1 ? counts.values.reduce(0) { $0 + max(0, $1 - limit) } : max(0, items.count - limit)
        }
    }
}
