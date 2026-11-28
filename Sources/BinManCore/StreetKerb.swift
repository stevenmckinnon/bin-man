import Foundation

/// What's on the kerb, as the street shows it: a pile in front of each bin on the street, the
/// uninstall crate, and one pile of extras for everything else (dropped on him, put out from head
/// office's card and in no bin's folder, or from a bin that's switched off). Everything on the
/// kerb is in exactly one pile, so nothing can be out without showing.
public struct StreetKerb: Sendable, Equatable {
    public struct Pile: Sendable, Equatable {
        public var count: Int
        public var bytes: Int64

        public init(count: Int = 0, bytes: Int64 = 0) {
            self.count = count
            self.bytes = bytes
        }

        public var isEmpty: Bool { count == 0 }

        fileprivate mutating func add(_ item: KerbItem) {
            count += 1
            bytes += item.bytes
        }
    }

    /// Street bins with something out.
    public private(set) var piles: [String: Pile] = [:]
    public private(set) var uninstalls = Pile()
    public private(set) var extras = Pile()

    /// Nothing out.
    public init() {}

    public init(_ kerb: KerbStore, streetBins: Set<String>) {
        for item in kerb.items {
            if item.binID == KerbStore.uninstallBinID {
                uninstalls.add(item)
            } else if streetBins.contains(item.binID) {
                piles[item.binID, default: Pile()].add(item)
            } else {
                extras.add(item)
            }
        }
    }

    public func pile(_ binID: String) -> Pile { piles[binID] ?? Pile() }

    /// Bags in front of a bin: never none when something's out, even if its size isn't known.
    public static func bags(_ pile: Pile) -> Int {
        guard !pile.isEmpty else { return 0 }
        switch pile.bytes {
        case ..<100_000_000: return 1
        case ..<1_000_000_000: return 2
        default: return 3
        }
    }

    /// Bags in the extras pile. There's no bin behind it to hide, so a real load can heap up.
    public static func extraBags(_ pile: Pile) -> Int {
        pile.bytes >= 5_000_000_000 ? 5 : bags(pile)
    }
}
