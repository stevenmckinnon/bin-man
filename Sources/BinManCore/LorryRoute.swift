import Foundation

/// The lorry's little show when the kerb is collected: it drives in from the left, stops at each
/// bin that has bags out so they can hop into the hopper, and drives off. Worked out from the
/// clock alone, in street columns, and always over within `budget` seconds whatever the number of
/// stops. It's only a picture: the real collection runs alongside and never waits for it.
public struct LorryRoute: Sendable, Equatable {
    /// The whole show, stops and all, never runs longer than this.
    public static let budget: Double = 3.6

    /// Where the hopper (the back of the lorry, its leftmost column) stops, left to right.
    public let stops: [Double]
    public let start: Double
    public let end: Double
    /// Columns per second while moving.
    public let speed: Double
    /// Seconds parked at each stop.
    public let stopTime: Double

    public struct State: Sendable, Equatable {
        /// The hopper's column.
        public let x: Double
        /// The stop it's parked at, if parked.
        public let parkedAt: Int?
        /// 0…1 through the current stop.
        public let stopProgress: Double
        /// Stops already finished (their bags are in).
        public let done: Int
        /// It's driven off the end of the street.
        public let finished: Bool
    }

    /// - Parameters:
    ///   - stopColumns: hopper column for each bin with bags (any order).
    ///   - streetCols: the street's width in columns.
    ///   - lorryLength: the lorry's length in columns.
    public init(stopColumns: [Int], streetCols: Int, lorryLength: Int, budget: Double = LorryRoute.budget) {
        start = Double(-lorryLength)
        end = Double(streetCols)
        stops = stopColumns.map(Double.init).filter { $0 > Double(-lorryLength) && $0 < Double(streetCols) }.sorted()
        let distance = max(1, end - start)
        // Most of the time on the move, so it reads as a drive-by with pauses, not a crawl.
        let driving = min(2.2, budget * 0.6)
        speed = max(70, distance / driving)
        let left = max(0, budget - distance / speed)
        stopTime = stops.isEmpty ? 0 : min(0.42, left / Double(stops.count))
    }

    public var duration: Double { (end - start) / speed + stopTime * Double(stops.count) }

    public func state(at t: Double) -> State {
        var clock = max(0, t)
        var x = start
        for (i, stop) in stops.enumerated() {
            let leg = (stop - x) / speed
            if clock < leg { return State(x: x + clock * speed, parkedAt: nil, stopProgress: 0, done: i, finished: false) }
            clock -= leg
            x = stop
            if clock < stopTime {
                return State(x: x, parkedAt: i, stopProgress: stopTime > 0 ? clock / stopTime : 1, done: i, finished: false)
            }
            clock -= stopTime
        }
        let leg = (end - x) / speed
        if clock < leg { return State(x: x + clock * speed, parkedAt: nil, stopProgress: 0, done: stops.count, finished: false) }
        return State(x: end, parkedAt: nil, stopProgress: 0, done: stops.count, finished: true)
    }
}
