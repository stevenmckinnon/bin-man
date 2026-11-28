import Foundation

/// Bin Run: the street as an endless runner. He scuttles along the road, the street scrolls past,
/// and things to dodge come at him: bins to hop, gulls to duck, a cat who won't get out of the way.
///
/// This is the whole game as a value: no clock, no drawing, no randomness from outside. `step`
/// advances it by one tick (1/120 s) with that tick's input. The same seed and the same inputs
/// always give the same game, bit for bit, because everything is integer arithmetic (positions in
/// 1/1200ths of a cell) and the course comes from its own 32-bit generator. `docs/GAME.md` is the
/// specification, written so the game can be ported exactly; keep the two in step.
///
/// Coordinates: x runs along the street (to the right, in units of the course: the distance he's
/// covered), y is height above the road (up). The app draws it on the street's pixel grid.
public struct BinRun: Sendable, Equatable {

    // MARK: Rules

    /// Every constant, in fixed-point units. `U` units make a cell; at 120 ticks a second, one cell
    /// a second is 10 units a tick. The comments give each in cells and seconds.
    public enum Rules {
        public static let ticksPerSecond = 120
        /// Units per grid cell.
        public static let U = 1200

        // Speed: worked out from the distance covered, so the course generator knows exactly how
        // fast he'll be going when he reaches anything it places.
        /// 80 cells/s.
        public static let startSpeed = 800
        /// 190 cells/s: still humanly playable for minutes.
        public static let maxSpeed = 1900
        /// +1 unit/tick for every 10 cells covered (so +1 cell/s every 100 cells); full speed after
        /// 11,000 cells, about 87 seconds in.
        public static let rampDistance = 12_000

        // Jumping.
        /// 150 cells/s up.
        public static let jumpVelocity = 1500
        /// 516 cells/s² falling, and rising once the jump is let go.
        public static let gravity = 43
        /// 264 cells/s² while the jump is held on the way up: a held jump goes higher.
        public static let holdGravity = 22
        /// The hold counts for at most 0.15 s.
        public static let maxHoldTicks = 18
        /// Down in the air adds 1,548 cells/s²: a fast fall.
        public static let fastFallGravity = 129
        /// A jump pressed up to 0.1 s before landing happens on landing.
        public static let bufferTicks = 12
        /// A jump pressed up to 0.075 s after walking off the end of a bin still counts.
        public static let coyoteTicks = 9
        /// Coming down onto a bin top from up to a cell below it still lands on it.
        public static let landTolerance = U

        // The course.
        /// Nothing for the first 240 cells (three seconds): time for his opening line.
        public static let firstObstacle = 240 * U
        /// The course is laid out this far ahead of him (more than any window shows).
        public static let lookahead = 640 * U
        /// Things are forgotten once they're this far behind him.
        public static let behind = 120 * U
        /// The gap after an obstacle (between its right edge and the next one's left), in ticks of
        /// travel at the speed he'll be going there, plus a few cells.
        public static let gapTicks = 64
        public static let gapBase = 24 * U
        /// A random extra on top, up to this many ticks of travel.
        public static let gapExtraTicks = 48
        /// Extra room either side of a high gull, so a jump is never forced into it.
        public static let highGullClearance = 30
        /// The cat strolls towards him once she's this close, at 30 cells/s.
        public static let catWake = 260 * U
        public static let catSpeed = 300

        // Pick-ups.
        /// One gap in this many gets a floating bin bag (when the gap is long enough).
        public static let pickupOneIn = 3
        /// Bags float this high (bottom of the bag above the road).
        public static let pickupAltitude = 19 * U

        // Score: what he's "hauled", in MB.
        /// 1 MB per 5 cells.
        public static let distancePerMB = 6000
        /// A bag is worth 25 MB.
        public static let bagMB = 25
        /// The lorry comes past every 1,000 MB (1 GB).
        public static let milestoneMB = 1000
    }

    // MARK: Things on the street

    public enum Kind: Int, CaseIterable, Sendable, Codable {
        case bin, bag, cone, doubleBin, gullLow, cat, overflowBin, gullHigh
    }

    /// A box, in units, half-open: [x0, x1) × [y0, y1), y up from the road.
    public struct Box: Sendable, Equatable {
        public let x0: Int, y0: Int, x1: Int, y1: Int
        public init(x0: Int, y0: Int, x1: Int, y1: Int) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }
        public func overlaps(_ o: Box) -> Bool { x0 < o.x1 && o.x0 < x1 && y0 < o.y1 && o.y0 < y1 }
    }

    /// Everything about a kind of obstacle, in cells. The sprite is `width` × `height`; the hit box
    /// is a little smaller (forgiving), relative to the sprite's bottom-left corner.
    public struct Spec: Sendable {
        public let width: Int, height: Int
        /// Where its bottom sits above the road.
        public let altitude: Int
        public let box: (x0: Int, y0: Int, x1: Int, y1: Int)
        /// He can land on top of it and run along it.
        public let platform: Bool
        /// It turns up once the course is this many cells long…
        public let unlock: Int
        /// …and this often, relative to the others.
        public let weight: Int
    }

    public static func spec(_ kind: Kind) -> Spec {
        switch kind {
        case .bin: Spec(width: 12, height: 14, altitude: 0, box: (1, 0, 11, 13), platform: true, unlock: 0, weight: 6)
        case .bag: Spec(width: 7, height: 7, altitude: 0, box: (1, 0, 6, 5), platform: false, unlock: 0, weight: 4)
        case .cone: Spec(width: 7, height: 11, altitude: 0, box: (1, 0, 6, 9), platform: false, unlock: 500, weight: 4)
        case .doubleBin: Spec(width: 25, height: 14, altitude: 0, box: (1, 0, 24, 13), platform: true, unlock: 1200, weight: 3)
        case .gullLow: Spec(width: 12, height: 7, altitude: 9, box: (2, 1, 10, 5), platform: false, unlock: 2000, weight: 3)
        case .cat: Spec(width: 11, height: 7, altitude: 0, box: (1, 0, 10, 5), platform: false, unlock: 3000, weight: 2)
        case .overflowBin: Spec(width: 12, height: 18, altitude: 0, box: (1, 0, 11, 17), platform: true, unlock: 4000, weight: 3)
        case .gullHigh: Spec(width: 12, height: 7, altitude: 22, box: (2, 1, 10, 5), platform: false, unlock: 5500, weight: 2)
        }
    }

    public struct Obstacle: Sendable, Equatable {
        public let kind: Kind
        /// Left edge of the sprite, in units along the course.
        public var x: Int
        /// Bottom of the sprite above the road, in units.
        public let y: Int
        /// Its number in the course, from 0.
        public let id: Int
        /// A cosmetic choice (the bin's colour), 0…3.
        public let variant: Int

        public init(kind: Kind, x: Int, id: Int, variant: Int = 0) {
            self.kind = kind
            self.x = x
            self.y = BinRun.spec(kind).altitude * Rules.U
            self.id = id
            self.variant = variant
        }

        public var spec: Spec { BinRun.spec(kind) }

        public var box: Box {
            let b = spec.box, u = Rules.U
            return Box(x0: x + b.x0 * u, y0: y + b.y0 * u, x1: x + b.x1 * u, y1: y + b.y1 * u)
        }

        public var right: Int { x + spec.width * Rules.U }
    }

    /// A bin bag floating in the air: worth a chunk of score.
    public struct Pickup: Sendable, Equatable {
        public static let width = 7, height = 8
        public let x: Int
        public let y: Int
        public let id: Int
        public var collected = false

        public init(x: Int, y: Int, id: Int, collected: Bool = false) {
            self.x = x
            self.y = y
            self.id = id
            self.collected = collected
        }

        public var box: Box {
            Box(x0: x, y0: y, x1: x + Self.width * Rules.U, y1: y + Self.height * Rules.U)
        }
    }

    // MARK: Him

    /// His sprite is 24 × 16 cells. Boxes are relative to its left edge (x) and his feet (y).
    public enum Crab {
        public static let width = 24
        /// Standing, running or in the air: the shell and vest, not the claws or eye stalks.
        public static let standBox = (x0: 5, y0: 1, x1: 19, y1: 11)
        /// Ducking: flatter and a little wider.
        public static let duckBox = (x0: 3, y0: 1, x1: 21, y1: 7)
        /// Where his feet are, for standing on things.
        public static let feet = (x0: 6, x1: 18)
    }

    // MARK: Input and events

    /// What the player is doing during one tick.
    public struct Input: Sendable, Equatable {
        /// Jump went down at some point since the last tick (a key-down, a click).
        public var jumpPressed: Bool
        /// Jump is held at the end of the tick.
        public var jumpHeld: Bool
        /// Down is held at the end of the tick.
        public var downHeld: Bool

        public init(jumpPressed: Bool = false, jumpHeld: Bool = false, downHeld: Bool = false) {
            self.jumpPressed = jumpPressed
            self.jumpHeld = jumpHeld
            self.downHeld = downHeld
        }

        public static let none = Input()
    }

    /// What happened during a tick, for sound and the little touches the app adds.
    public enum Event: Sendable, Equatable {
        case jumped
        case landed
        case bag
        case hit(Kind)
        case milestone(Int)
    }

    // MARK: State

    public private(set) var tick = 0
    /// How far he's come, in units. He's always at x = distance (his sprite's left edge).
    public private(set) var distance: Int
    /// Units per tick, from `speed(at:)`.
    public private(set) var speed: Int
    /// His feet above the road, in units, and how fast that's changing (up is positive).
    public private(set) var y = 0
    public private(set) var vy = 0
    public private(set) var grounded = true
    public private(set) var ducking = false
    /// The jump is still being held on its way up, and for how many ticks it has been.
    public private(set) var holding = false
    public private(set) var holdTicks = 0
    /// Ticks left on a buffered jump, and on coyote time.
    public private(set) var bufferLeft = 0
    public private(set) var coyoteLeft = 0
    /// He's standing on top of something (a bin), not the road.
    public private(set) var onPlatform = false
    public private(set) var crashed = false
    /// What he ran into.
    public private(set) var crashedInto: Obstacle?
    public private(set) var bags = 0
    public private(set) var milestones = 0
    public private(set) var obstacles: [Obstacle] = []
    public private(set) var pickups: [Pickup] = []

    // The course generator.
    public private(set) var rng: UInt32
    /// Where the next obstacle's left edge goes.
    public private(set) var nextX: Int
    /// Obstacles placed so far (the next one's id).
    public private(set) var spawned = 0
    public private(set) var pickupsSpawned = 0
    /// False when the course was handed in (tests): nothing more is generated.
    public let generating: Bool

    public let seed: UInt32

    /// A new run. `startDistance` starts further along the course (and so faster); `course`
    /// replaces the generator with a fixed list of obstacles (tests).
    public init(seed: UInt32, startDistance: Int = 0, course: [Obstacle]? = nil, pickups: [Pickup] = []) {
        self.seed = seed
        rng = seed
        distance = startDistance
        speed = Self.speed(at: startDistance)
        nextX = startDistance + Rules.firstObstacle
        generating = course == nil
        if let course {
            obstacles = course
            spawned = course.count
        }
        self.pickups = pickups
        pickupsSpawned = pickups.count
        generate()
    }

    /// Speed, in units per tick, once he's covered `distance` units.
    public static func speed(at distance: Int) -> Int {
        min(Rules.maxSpeed, Rules.startSpeed + max(0, distance) / Rules.rampDistance)
    }

    /// What he's hauled so far, in MB.
    public var score: Int { distance / Rules.distancePerMB + bags * Rules.bagMB }

    /// Seconds played.
    public var seconds: Double { Double(tick) / Double(Rules.ticksPerSecond) }

    /// His hit box now.
    public var crabBox: Box {
        let b = ducking ? Crab.duckBox : Crab.standBox, u = Rules.U
        return Box(x0: distance + b.x0 * u, y0: y + b.y0 * u, x1: distance + b.x1 * u, y1: y + b.y1 * u)
    }

    // MARK: The tick

    /// Advances one tick. Returns what happened. Does nothing once he's crashed.
    @discardableResult
    public mutating func step(_ input: Input) -> [Event] {
        guard !crashed else { return [] }
        var events: [Event] = []
        let u = Rules.U

        // 1. Remember the jump press for a moment, in case he's in the air.
        if input.jumpPressed { bufferLeft = Rules.bufferTicks }

        // 2. Jump, from the ground, a bin top, or just after walking off one.
        if bufferLeft > 0, grounded || coyoteLeft > 0 {
            vy = Rules.jumpVelocity
            grounded = false
            onPlatform = false
            holding = true
            holdTicks = 0
            bufferLeft = 0
            coyoteLeft = 0
            events.append(.jumped)
        }

        // 3. Along the street. The cat walks towards him once she's close.
        speed = Self.speed(at: distance)
        distance += speed
        for i in obstacles.indices where obstacles[i].kind == .cat && obstacles[i].x - distance < Rules.catWake {
            obstacles[i].x -= Rules.catSpeed
        }
        generate()

        // 4. Up and down.
        let previousY = y
        if grounded {
            // Still something under him? Walking off the end of a bin starts a fall, with a few
            // ticks' grace to jump anyway.
            if onPlatform, supportTop(below: y, tolerance: 0) != y {
                grounded = false
                onPlatform = false
                vy = 0
                coyoteLeft = Rules.coyoteTicks
            }
        }
        if !grounded {
            holding = holding && input.jumpHeld && vy > 0 && holdTicks < Rules.maxHoldTicks
            if holding {
                vy -= Rules.holdGravity
                holdTicks += 1
            } else {
                vy -= Rules.gravity
            }
            if input.downHeld { vy -= Rules.fastFallGravity }
            y += vy
            let top = supportTop(below: previousY, tolerance: Rules.landTolerance)
            if vy <= 0, y <= top {
                y = top
                vy = 0
                grounded = true
                onPlatform = top > 0
                holding = false
                coyoteLeft = 0
                events.append(.landed)
            }
        }
        ducking = grounded && input.downHeld

        // 5. Anything in the way?
        let me = crabBox
        if let hit = obstacles.first(where: { $0.box.overlaps(me) }) {
            crashed = true
            crashedInto = hit
            events.append(.hit(hit.kind))
        }

        // 6. Bags.
        if !crashed {
            for i in pickups.indices where !pickups[i].collected && pickups[i].box.overlaps(me) {
                pickups[i].collected = true
                bags += 1
                events.append(.bag)
            }
        }

        // 7. Milestones.
        let reached = score / Rules.milestoneMB
        if reached > milestones {
            milestones = reached
            events.append(.milestone(reached))
        }

        // 8. Forget what's well behind him; count down the grace timers.
        obstacles.removeAll { $0.right < distance - Rules.behind }
        pickups.removeAll { $0.x + Pickup.width * u < distance - Rules.behind }
        if bufferLeft > 0 { bufferLeft -= 1 }
        if coyoteLeft > 0 { coyoteLeft -= 1 }
        tick += 1
        return events
    }

    /// The highest thing he could be standing on: the road (0), or the top of a bin under his feet
    /// whose top he was at or above (within `tolerance`) at height `fromY`.
    private func supportTop(below fromY: Int, tolerance: Int) -> Int {
        let u = Rules.U
        let feet0 = distance + Crab.feet.x0 * u, feet1 = distance + Crab.feet.x1 * u
        var best = 0
        for o in obstacles where o.spec.platform {
            let b = o.box
            guard feet0 < b.x1, b.x0 < feet1, fromY + tolerance >= b.y1 else { continue }
            best = max(best, b.y1)
        }
        return best
    }

    // MARK: The course

    /// Lays out the course ahead, so it always reaches `lookahead` past him.
    private mutating func generate() {
        guard generating else { return }
        while nextX < distance + Rules.lookahead {
            placeNext()
        }
    }

    /// Where an obstacle of `kind` goes when the course has reached `at`, and where the next one
    /// starts. `start` is where it's put; `met` is the right edge of where he meets it (the cat has
    /// walked by then); `gap` runs from `met` to `next`.
    public static func placement(of kind: Kind, at: Int, gapRoll: Int) -> (start: Int, met: Int, gap: Int, next: Int) {
        let u = Rules.U
        let v = speed(at: at)
        let spec = spec(kind)
        // A high gull wants room around it: nothing to jump just before, nothing just after.
        var x = at
        if kind == .gullHigh { x += v * Rules.highGullClearance }
        // The cat walks towards him: start her further off, by as far as she'll walk.
        var start = x
        if kind == .cat { start = x + Rules.catSpeed * Rules.catWake / (v + Rules.catSpeed) }
        let met = x + spec.width * u
        var gap = v * Rules.gapTicks + Rules.gapBase + gapRoll % (v * Rules.gapExtraTicks + 1)
        if kind == .gullHigh { gap += v * Rules.highGullClearance }
        var next = met + gap
        // Never lay the next thing where the cat's still sitting.
        if kind == .cat { next = max(next, start + spec.width * u + 4 * u) }
        return (start, met, gap, next)
    }

    /// Mulberry32: four 32-bit words of state change per call, the same in every language with
    /// 32-bit wrapping multiplication.
    static func mulberry32(_ state: inout UInt32) -> UInt32 {
        state = state &+ 0x6D2B_79F5
        var t = state
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return t ^ (t >> 14)
    }

    private mutating func roll(_ n: Int) -> Int { Int(Self.mulberry32(&rng) % UInt32(n)) }

    /// One obstacle (and perhaps a bag after it). Always draws exactly four numbers.
    private mutating func placeNext() {
        let u = Rules.U
        let kindRoll = roll(1 << 30), gapRoll = roll(1 << 30), pickupRoll = roll(1 << 30), variantRoll = roll(4)

        let at = nextX
        let cells = at / u
        let kind: Kind
        if spawned == 0 {
            kind = .bin // always a plain bin first
        } else {
            let unlocked = Kind.allCases.filter { Self.spec($0).unlock <= cells }
            let total = unlocked.reduce(0) { $0 + Self.spec($1).weight }
            var r = kindRoll % total
            var chosen = Kind.bin
            for k in unlocked {
                let w = Self.spec(k).weight
                if r < w { chosen = k; break }
                r -= w
            }
            kind = chosen
        }
        let place = Self.placement(of: kind, at: at, gapRoll: gapRoll)
        obstacles.append(Obstacle(kind: kind, x: place.start, id: spawned, variant: variantRoll))
        spawned += 1
        let v = Self.speed(at: at), met = place.met, next = place.next, gap = place.gap

        // Now and then a bag in the middle of a long enough gap.
        if pickupRoll % Rules.pickupOneIn == 0, gap >= v * (Rules.gapTicks + Rules.gapExtraTicks / 4) + Rules.gapBase {
            let middle = met + (next - met) / 2 - Pickup.width * u / 2
            pickups.append(Pickup(x: middle, y: Rules.pickupAltitude, id: pickupsSpawned))
            pickupsSpawned += 1
        }
        nextX = next
    }

    // MARK: Checking a port

    /// A 32-bit fingerprint of the whole state (FNV-1a over 32-bit words), so a port can check it
    /// matches tick for tick. See `docs/GAME.md` for the exact order.
    public var stateHash: UInt32 {
        var h: UInt32 = 2_166_136_261
        func add(_ v: Int) {
            h ^= UInt32(truncatingIfNeeded: v)
            h = h &* 16_777_619
        }
        let flags = (grounded ? 1 : 0) | (ducking ? 2 : 0) | (crashed ? 4 : 0) | (holding ? 8 : 0) | (onPlatform ? 16 : 0)
        for v in [tick, distance, speed, y, vy, flags, holdTicks, bufferLeft, coyoteLeft, score, bags, milestones,
                  Int(rng), nextX, spawned, pickupsSpawned, obstacles.count] {
            add(v)
        }
        for o in obstacles { add(o.kind.rawValue); add(o.x); add(o.y); add(o.id); add(o.variant) }
        add(pickups.count)
        for p in pickups { add(p.x); add(p.y); add(p.id); add(p.collected ? 1 : 0) }
        return h
    }
}

// MARK: - Inputs over time

extension BinRun {
    /// Something the player did, at a tick: the form test vectors are written in.
    public enum Action: Sendable, Equatable {
        case jumpDown, jumpUp, downDown, downUp
    }

    /// Turns a timeline of actions into each tick's input, the way the app does: a press at a
    /// tick counts for that tick even if it's let go in the same tick.
    public struct InputTimeline: Sendable {
        private var byTick: [Int: [Action]] = [:]
        private var jumpHeld = false
        private var downHeld = false

        public init(_ actions: [(tick: Int, action: Action)]) {
            for a in actions { byTick[a.tick, default: []].append(a.action) }
        }

        /// The input for `tick`. Call once per tick, in order.
        public mutating func input(at tick: Int) -> Input {
            var pressed = false
            for a in byTick[tick] ?? [] {
                switch a {
                case .jumpDown: pressed = true; jumpHeld = true
                case .jumpUp: jumpHeld = false
                case .downDown: downHeld = true
                case .downUp: downHeld = false
                }
            }
            return Input(jumpPressed: pressed, jumpHeld: jumpHeld, downHeld: downHeld)
        }
    }

    /// Plays `ticks` ticks from `seed` with `actions`, the way a test vector is checked.
    public static func replay(seed: UInt32, actions: [(tick: Int, action: Action)], ticks: Int) -> BinRun {
        var run = BinRun(seed: seed)
        var timeline = InputTimeline(actions)
        for t in 0..<ticks { run.step(timeline.input(at: t)) }
        return run
    }
}

// MARK: - The score as words

extension BinRun {
    /// "312 MB", "1.24 GB". Hauls are counted in decimal, like the rest of the app.
    public static func scoreLabel(_ mb: Int) -> String {
        if mb < 1000 { return "\(mb) MB" }
        let hundredths = mb / 10
        let whole = hundredths / 100, frac = hundredths % 100
        return "\(whole).\(frac < 10 ? "0" : "")\(frac) GB"
    }
}

// MARK: - Real time to ticks

/// The fixed-timestep clock: turns the frame clock's seconds into whole ticks, keeps the
/// remainder for next time, and stands still while paused. A long stall (the Mac asleep, a
/// window dragged) is never caught up all at once: at most `maxCatchUp` seconds of ticks run.
public struct BinRunClock: Sendable, Equatable {
    public static let tick = 1.0 / Double(BinRun.Rules.ticksPerSecond)
    public static let maxCatchUp = 0.25

    public private(set) var last: Double?
    public private(set) var accumulator = 0.0
    public private(set) var paused = false

    public init() {}

    /// Ticks to run to catch up with `now` (seconds, any monotonic clock).
    public mutating func ticks(until now: Double) -> Int {
        guard !paused else { return 0 }
        guard let last else {
            self.last = now
            return 0
        }
        self.last = now
        accumulator += min(Self.maxCatchUp, max(0, now - last))
        // A hair of slack, so 0.1 s is 12 ticks and not 11.999…
        let n = Int((accumulator + 1e-9) / Self.tick)
        accumulator -= Double(n) * Self.tick
        return n
    }

    /// How far between the last tick and the next one we are, 0…1, for smooth drawing.
    public var alpha: Double { min(1, max(0, accumulator / Self.tick)) }

    public mutating func pause() {
        paused = true
        last = nil
        accumulator = 0
    }

    /// Carries on from `now`: the paused time never happened.
    public mutating func resume(at now: Double) {
        paused = false
        last = now
        accumulator = 0
    }
}

// MARK: - His record

/// What he remembers about Bin Run between launches: his best, how many runs, and the two
/// moments that earn a trophy. Kept with his other memories (`CharacterState`), not the haul
/// history, so an older Bin Man reading the history file never trips over it.
public struct BinRunRecord: Codable, Equatable, Sendable {
    /// A best of at least this many MB earns the trainers.
    public static let runnerMB = 2000

    public var best: Int
    public var bestDate: Date?
    public var runs: Int
    /// When the best first reached `runnerMB`.
    public var runnerDate: Date?
    /// When he first ran straight into the very first thing on the course.
    public var faceplantDate: Date?

    public init(best: Int = 0, bestDate: Date? = nil, runs: Int = 0, runnerDate: Date? = nil, faceplantDate: Date? = nil) {
        self.best = best
        self.bestDate = bestDate
        self.runs = runs
        self.runnerDate = runnerDate
        self.faceplantDate = faceplantDate
    }

    private enum Keys: String, CodingKey { case best, bestDate, runs, runnerDate, faceplantDate }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func v<T: Decodable>(_ k: Keys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } }
        self.init(best: max(0, v(.best) ?? 0), bestDate: v(.bestDate), runs: max(0, v(.runs) ?? 0),
                  runnerDate: v(.runnerDate), faceplantDate: v(.faceplantDate))
    }

    /// How a finished run went, for his line.
    public enum Verdict: Equatable, Sendable {
        /// Straight into the very first thing.
        case faceplant
        case dreadful
        case decent
        case newBest
    }

    /// Below this a run is dreadful (unless it's a best worth crowing about).
    public static let decentMB = 500

    /// Notes a finished run and says how it went.
    public mutating func record(score: Int, hitFirst: Bool, at date: Date) -> Verdict {
        let previous = best
        runs += 1
        if score > best {
            best = score
            bestDate = date
        }
        if best >= Self.runnerMB, runnerDate == nil { runnerDate = date }
        if hitFirst {
            if faceplantDate == nil { faceplantDate = date }
            return .faceplant
        }
        // A first run, or a whisker over a tiny best, isn't worth a fanfare.
        if score > previous, score >= Self.decentMB { return .newBest }
        return score >= Self.decentMB ? .decent : .dreadful
    }
}
