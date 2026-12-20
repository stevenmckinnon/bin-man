import Foundation

/// The delivery when a new version is waiting: a van drives in from the right, stops at the left
/// end of the street, tosses the parcel onto the garden wall and drives off. Worked out from the
/// time since it set off, so the street needs no per-frame state (like `LorryRoute`).
public struct ParcelDrop: Sendable, Equatable {
    public static let vanLength = 24
    /// Cells a second.
    public static let speed = 80.0
    public static let toss = 0.7
    public static let pause = 0.35

    public let streetCols: Int

    public init(streetCols: Int) {
        self.streetCols = max(1, streetCols)
    }

    /// Where the van's front (its left end) stops: at the street's left edge, the parcel's spot on
    /// the wall just behind its side.
    public var stopX: Double { 0 }
    var startX: Double { Double(streetCols + 2) }
    var goneX: Double { -Double(Self.vanLength + 4) }

    public var driveIn: Double { (startX - stopX) / Self.speed }
    var driveOff: Double { (stopX - goneX) / Self.speed }
    public var duration: Double { driveIn + Self.toss + Self.pause + driveOff }

    public enum Parcel: Equatable, Sendable {
        case inVan
        /// On its way from the van to the wall: 0 … 1.
        case flying(Double)
        case landed
    }

    public struct State: Equatable, Sendable {
        /// The van's left end, in cells; nil once it's gone.
        public let vanX: Double?
        public let parked: Bool
        public let parcel: Parcel

        public init(vanX: Double?, parked: Bool, parcel: Parcel) {
            self.vanX = vanX
            self.parked = parked
            self.parcel = parcel
        }

        /// Delivered and sat on the wall, no van about.
        public static let delivered = State(vanX: nil, parked: false, parcel: .landed)
    }

    public func state(at elapsed: Double) -> State {
        let t = max(0, elapsed)
        if t < driveIn {
            return State(vanX: startX - t * Self.speed, parked: false, parcel: .inVan)
        }
        let afterIn = t - driveIn
        if afterIn < Self.toss {
            return State(vanX: stopX, parked: true, parcel: .flying(afterIn / Self.toss))
        }
        if afterIn < Self.toss + Self.pause {
            return State(vanX: stopX, parked: true, parcel: .landed)
        }
        let off = afterIn - Self.toss - Self.pause
        let x = stopX - off * Self.speed
        return State(vanX: x > goneX ? x : nil, parked: false, parcel: .landed)
    }
}
