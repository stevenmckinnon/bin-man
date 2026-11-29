import Foundation

/// How he picks what to say: one of several variants, never the same one twice in a row for the
/// same kind of remark. Shared by every `Voice` line.
public final class LineMemory: @unchecked Sendable {
    public static let shared = LineMemory()

    // Voice is called from the main actor and from background work alike; a lock keeps it simple.
    private let lock = NSLock()
    private var last: [String: String] = [:]
    private var random: () -> Double

    public init(random: @escaping () -> Double = { Double.random(in: 0..<1) }) {
        self.random = random
    }

    /// Tests pin the dice.
    public func setRandom(_ random: @escaping () -> Double) {
        lock.lock(); defer { lock.unlock() }
        self.random = random
    }

    public func forget() {
        lock.lock(); defer { lock.unlock() }
        last = [:]
    }

    /// True about `odds` of the time.
    func chance(_ odds: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return random() < odds
    }

    /// One of `options`, avoiding whatever this `key` said last time.
    public func pick(_ key: String, _ options: [String]) -> String {
        Lines.capture?.add(key, options)
        guard !options.isEmpty else { return "" }
        lock.lock(); defer { lock.unlock() }
        let previous = last[key]
        var pool = options.filter { $0 != previous }
        if pool.isEmpty { pool = options }
        let index = min(pool.count - 1, max(0, Int(random() * Double(pool.count))))
        let choice = pool[index]
        last[key] = choice
        return choice
    }
}

public enum Lines {
    /// Every variant offered while capturing, for tests that check all of his lines.
    public final class Capture: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(key: String, options: [String])] = []
        public init() {}
        func add(_ key: String, _ options: [String]) {
            lock.lock(); defer { lock.unlock() }
            entries.append((key, options))
        }
        public var all: [(key: String, options: [String])] {
            lock.lock(); defer { lock.unlock() }
            return entries
        }
    }

    @TaskLocal public static var capture: Capture?

    /// Runs `body` and returns every variant any line inside it could have said.
    public static func capturing(_ body: () throws -> Void) rethrows -> [(key: String, options: [String])] {
        let capture = Capture()
        try $capture.withValue(capture) { try body() }
        return capture.all
    }
}

/// A remark that has seasonal variants today: one of those about a third of the time, otherwise one
/// of the usual ones. No seasonal ones, and it's exactly `say`.
func say(_ usual: [String], seasonal: [String], odds: Double = 1.0 / 3, key: String = #function) -> String {
    guard !seasonal.isEmpty else { return LineMemory.shared.pick(key, usual) }
    Lines.capture?.add(key, usual)
    Lines.capture?.add(key, seasonal)
    return LineMemory.shared.pick(key, LineMemory.shared.chance(odds) ? seasonal : usual)
}

/// Shorthand: `say(["…", "…"])`, keyed by the calling line's name so each remark has its own memory.
@inline(__always)
func say(_ options: [String], key: String = #function) -> String {
    LineMemory.shared.pick(key, options)
}
