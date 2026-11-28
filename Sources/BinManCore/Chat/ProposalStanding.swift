import Foundation

/// Where the things a proposal card put on the kerb have got to since. Worked out from the kerb and
/// the haul history each time, so a card can't go on saying "out on the kerb" after collection,
/// put-back or being taken in somewhere else.
public struct ProposalStanding: Sendable, Equatable {
    /// On the kerb because of this card: what "Take them back in" takes in.
    public private(set) var out: [String] = []
    /// Their folder has gone out since, and covers them.
    public private(set) var covered: [String] = []
    /// Moved to the Trash by a collection.
    public private(set) var collected: [String] = []
    /// Not on the kerb and not collected: taken in, kept, put back, or gone.
    public private(set) var off: [String] = []

    /// - Parameters:
    ///   - paths: what the card put out.
    ///   - putOut: when (the kerb items' own `added`, so the same path put out again some other way
    ///     isn't mistaken for this card's).
    public init(paths: [String], putOut: Date, kerb: KerbStore, history: HaulHistory) {
        let mine = Set(kerb.items.filter { $0.added == putOut }.map(\.path))
        var fate: [String: Bool] = [:] // path → still in the Trash, by its latest collection
        for haul in history.hauls where haul.date >= putOut {
            for item in haul.items { fate[item.originalPath] = !item.restored }
        }
        for path in paths {
            let here = [path] + KerbStore.ancestors(of: path)
            if mine.contains(path) {
                out.append(path)
            } else if here.contains(where: kerb.contains(path:)) {
                covered.append(path)
            } else if let went = here.lazy.compactMap({ fate[$0] }).first {
                if went { collected.append(path) } else { off.append(path) }
            } else {
                off.append(path)
            }
        }
    }

    public var onKerb: [String] { out + covered }
}
