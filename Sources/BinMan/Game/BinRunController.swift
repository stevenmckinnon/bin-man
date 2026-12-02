import AppKit
import BinManCore
import Observation
import QuartzCore

/// How a run ended, for the card.
struct BinRunSummary: Equatable {
    let score: Int
    let best: Int
    let verdict: BinRunRecord.Verdict
    let line: String
    /// A trophy this run earned, if any.
    let trophy: Trophy?
}

/// Runs a game of Bin Run: the clock, the keys, the sounds and the hand-off to and from the real
/// street. The simulation itself is `BinRun` (Core); this feeds it ticks at 120 a second from the
/// frame clock, and draws it at up to 60 frames a second only while it's being played.
///
/// Only `phase` is observed. The game's state changes every tick and is read by the canvas as it
/// draws, never by SwiftUI, so playing never makes the window lay itself out again.
@MainActor
@Observable
final class BinRunController {
    enum Phase: Equatable {
        /// Not playing: the real street.
        case off
        case playing
        case paused
        /// Hit something: the tumble and the short freeze before the card.
        case crashed
        case over(BinRunSummary)
        /// Real work came along (bin day, a notification, the menu bar): the street's back, the
        /// game waits, paused, behind it.
        case suspended
    }

    /// How someone found it.
    enum Entry: String {
        case reply, hint, typed
    }

    private(set) var phase: Phase = .off {
        didSet {
            // Paused → playing, over → playing (Again), playing → crashed: the canvas went to rest
            // (or may have), and nothing else will start it again. 0.11.0 relied on SwiftUI
            // updating the canvas when `phase` changed, which it doesn't do, so carrying on after
            // a pause, or Again, left the picture frozen.
            if phase != oldValue, frameInterval != nil { wakes += 1; wakeCanvas?() }
        }
    }
    /// How many times the canvas has been told to start again (the smoke run checks it).
    @ObservationIgnored private(set) var wakes = 0
    /// Set by the view: starts the game's canvas drawing again.
    @ObservationIgnored var wakeCanvas: (() -> Void)?

    /// The game is over the street (anything but off or suspended).
    var isUp: Bool { phase != .off && phase != .suspended }

    // MARK: State (not observed)

    @ObservationIgnored private(set) var run = BinRun(seed: 1)
    @ObservationIgnored private var clock = BinRunClock()
    @ObservationIgnored private var previous = (distance: 0, y: 0)
    /// Everything the player did, by tick: the same form as a test vector, so a run can be replayed.
    @ObservationIgnored private(set) var actions: [(tick: Int, action: BinRun.Action)] = []
    @ObservationIgnored private(set) var entry: Entry = .typed
    @ObservationIgnored private var suspendedFrom: Phase?

    // Input: which keys (or the mouse) hold jump and down.
    @ObservationIgnored private var jumpPending = false
    @ObservationIgnored private var jumpHolders: Set<Int> = []
    @ObservationIgnored private var downHolders: Set<Int> = []
    private var jumpHeld: Bool { !jumpHolders.isEmpty }
    private var downHeld: Bool { !downHolders.isEmpty }

    // Presentation.
    @ObservationIgnored private(set) var line = ""
    @ObservationIgnored private var lineStart = 0.0
    @ObservationIgnored private var landedAt = -10.0
    @ObservationIgnored private var dust: [BinRunScene.Dust] = []
    @ObservationIgnored private var lorryStart: Double?
    @ObservationIgnored private var crashTime: Double?
    @ObservationIgnored private var startPhase = 0
    @ObservationIgnored private(set) var bestAtStart = 0
    @ObservationIgnored private var reduceMotion = false
    /// Frames drawn, ever (the smoke run checks the game is really on screen).
    @ObservationIgnored private(set) var framesDrawn = 0

    /// The tumble and freeze before the card, in seconds.
    static let overDelay = 1.1
    /// His opening line stays up this long.
    static let lineTime = 3.0

    // MARK: Hooks (set by the model)

    @ObservationIgnored var sounds: SoundBoard?
    @ObservationIgnored var loadRecord: () -> BinRunRecord? = { nil }
    @ObservationIgnored var saveRecord: (BinRunRecord) -> Void = { _ in }
    /// Trophies earned, given a record (the rest come from the haul history).
    @ObservationIgnored var trophies: (BinRunRecord) -> Set<Trophy> = { _ in [] }
    @ObservationIgnored var almanac: () -> Almanac = { Almanac(season: .autumn, occasion: nil, weather: .clear) }
    @ObservationIgnored var wearing: () -> Wearing = { .whateverHeLikes }
    /// What he set off in (asked once a run, not every frame).
    @ObservationIgnored private var wornThisRun: Wearing = .whateverHeLikes
    /// Told when a run starts and when the game goes away, to hand the keyboard back and forth.
    @ObservationIgnored var onStart: (() -> Void)?
    @ObservationIgnored var onLeave: (() -> Void)?

    nonisolated static func now() -> Double { CACurrentMediaTime() }

    // MARK: Starting and stopping

    /// A new run. `seed` pins the course (the smoke run, renders).
    func start(_ entry: Entry, seed: UInt32? = nil, at now: Double = BinRunController.now()) {
        self.entry = entry
        run = BinRun(seed: seed ?? UInt32.random(in: 1...UInt32.max))
        clock = BinRunClock()
        clock.resume(at: now)
        previous = (run.distance, run.y)
        actions = []
        jumpPending = false
        jumpHolders = []
        downHolders = []
        dust = []
        lorryStart = nil
        crashTime = nil
        landedAt = -10
        line = Voice.Game.start
        lineStart = now
        startPhase = Self.skyPhase(hour: Calendar.current.component(.hour, from: Date()))
        wornThisRun = wearing()
        bestAtStart = loadRecord()?.best ?? 0
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        suspendedFrom = nil
        phase = .playing
        onStart?()
    }

    func again() { start(entry) }

    func pause(at now: Double = BinRunController.now()) {
        guard phase == .playing else { return }
        advance(to: now)
        releaseAll()
        clock.pause()
        phase = .paused
    }

    func resume(at now: Double = BinRunController.now()) {
        guard phase == .paused else { return }
        clock.resume(at: now)
        phase = .playing
    }

    /// "Back to work": the street exactly as it was.
    func leave() {
        guard phase != .off else { return }
        if phase == .crashed { finish() }
        releaseAll()
        clock.pause()
        phase = .off
        suspendedFrom = nil
        onLeave?()
    }

    /// Real work arrived: pause and step aside. `resumeSuspended` brings it back, paused.
    func suspend() {
        guard isUp else { return }
        if phase == .playing { pause() }
        if phase == .crashed { finish() }
        suspendedFrom = phase
        phase = .suspended
        onLeave?()
    }

    func resumeSuspended() {
        guard phase == .suspended else { return }
        phase = suspendedFrom ?? .paused
        suspendedFrom = nil
        onStart?()
    }

    // MARK: Input

    /// Keys that make him jump, duck, pause or leave, and the mouse (`mouse`).
    enum Key: Int {
        case space = 49, up = 126, down = 125, p = 35, escape = 53, returnKey = 36, keypadEnter = 76
        case mouse = -1
    }

    /// A key went down. Returns whether the game used it.
    @discardableResult
    func keyDown(_ key: Key, repeat isRepeat: Bool = false, at now: Double = BinRunController.now()) -> Bool {
        switch phase {
        case .playing:
            switch key {
            case .space, .up, .mouse:
                guard !isRepeat else { return true }
                // Catch the simulation up to this moment first, so the press lands on the right tick.
                advance(to: now)
                if !jumpHeld { jumpPending = true; actions.append((run.tick, .jumpDown)) }
                jumpHolders.insert(key.rawValue)
            case .down:
                guard !isRepeat else { return true }
                advance(to: now)
                if !downHeld { actions.append((run.tick, .downDown)) }
                downHolders.insert(key.rawValue)
            case .p, .escape:
                pause(at: now)
            case .returnKey, .keypadEnter:
                break
            }
            return true
        case .paused:
            switch key {
            case .p, .space, .returnKey, .keypadEnter: resume(at: now)
            case .escape: leave()
            default: break
            }
            return true
        case .over:
            switch key {
            case .space, .returnKey, .keypadEnter: if !isRepeat { again() }
            case .escape: leave()
            default: break
            }
            return true
        case .crashed:
            if key == .escape { leave() }
            return true
        case .off, .suspended:
            return false
        }
    }

    func keyUp(_ key: Key, at now: Double = BinRunController.now()) {
        guard phase == .playing else { return }
        advance(to: now)
        switch key {
        case .space, .up, .mouse:
            jumpHolders.remove(key.rawValue)
            if !jumpHeld { actions.append((run.tick, .jumpUp)) }
        case .down:
            downHolders.remove(key.rawValue)
            if !downHeld { actions.append((run.tick, .downUp)) }
        default:
            break
        }
    }

    private func releaseAll() {
        if jumpHeld { actions.append((run.tick, .jumpUp)) }
        if downHeld { actions.append((run.tick, .downUp)) }
        jumpHolders = []
        downHolders = []
        jumpPending = false
    }

    // MARK: The loop

    /// Seconds to the next frame: 60 a second while anything moves, none while it rests.
    var frameInterval: Double? {
        switch phase {
        case .playing, .crashed: 1.0 / 60
        default: nil
        }
    }

    /// Runs the ticks owed up to `now`.
    func advance(to now: Double) {
        guard phase == .playing else { return }
        let ticks = clock.ticks(until: now)
        for _ in 0..<ticks {
            previous = (run.distance, run.y)
            let input = BinRun.Input(jumpPressed: jumpPending, jumpHeld: jumpHeld, downHeld: downHeld)
            jumpPending = false
            for event in run.step(input) { handle(event, at: now) }
            if run.crashed {
                crashTime = now
                phase = .crashed
                break
            }
        }
    }

    private func handle(_ event: BinRun.Event, at now: Double) {
        switch event {
        case .jumped: sounds?.play(.hop)
        case .landed:
            landedAt = now
            sounds?.play(.land)
            kickUpDust(at: now)
        case .bag: sounds?.play(.grab)
        case .hit: sounds?.play(.bump)
        case .milestone:
            lorryStart = now
            sounds?.play(.honk)
        }
    }

    private func kickUpDust(at now: Double) {
        dust.removeAll { now - $0.born > 0.4 }
        let x = Double(run.distance) / Double(BinRun.Rules.U)
        let base = run.y / BinRun.Rules.U
        for (dx, vx, vy) in [(6.0, -9.0, 9.0), (8.0, -14.0, 5.0), (16.0, 6.0, 8.0), (18.0, 11.0, 4.0)] {
            dust.append(BinRunScene.Dust(x: x + dx, y: Double(base), vx: vx, vy: vy, born: now))
        }
    }

    /// The run's over: note it, work out his line and any trophy, and show the card.
    private func finish() {
        let before = loadRecord() ?? BinRunRecord()
        var record = before
        let verdict = record.record(score: run.score, hitFirst: run.crashedInto?.id == 0, at: Date())
        saveRecord(record)
        let fresh = trophies(record).subtracting(trophies(before))
        let trophy = Trophy.allCases.last { fresh.contains($0) }
        let summary = BinRunSummary(score: run.score, best: record.best, verdict: verdict,
                                    line: Voice.Game.over(verdict, score: BinRun.scoreLabel(run.score)), trophy: trophy)
        if verdict == .newBest || trophy != nil { sounds?.play(.best) }
        phase = .over(summary)
    }

    // MARK: Drawing

    /// Draws the frame for `now`, advancing the game first.
    func draw(on surface: PixelSurface, size: CGSize, now: Double = BinRunController.now()) {
        framesDrawn += 1
        pump(at: now)
        scene(width: size.width, now: now).draw(on: surface)
    }

    /// One turn of the loop without drawing: the ticks owed, and the card once the tumble's done.
    /// Each frame does this; the smoke run calls it itself when the screen is asleep.
    func pump(at now: Double = BinRunController.now()) {
        advance(to: now)
        if phase == .crashed, let crashTime, now - crashTime >= Self.overDelay { finish() }
    }

    func scene(width: Double, now: Double) -> BinRunScene {
        let layout = StreetLayout(width: width, binCount: 0)
        let alpha: Double = phase == .playing ? clock.alpha : 1
        let d = Double(previous.distance) + Double(run.distance - previous.distance) * alpha
        let y = Double(previous.y) + Double(run.y - previous.y) * alpha
        let since = now - lineStart
        var scene = BinRunScene(layout: layout, run: run, distance: d, height: y,
                                skyPhase: startPhase + run.milestones, almanac: almanac(), wearing: wornThisRun, t: now)
        if since < Self.lineTime, phase == .playing || phase == .paused {
            scene.line = line
            scene.typed = reduceMotion ? line.count : Int(since / 0.022)
        }
        scene.landedAgo = now - landedAt
        scene.crashAgo = crashTime.map { now - $0 }
        if case .over = phase { scene.crashAgo = 9 }
        scene.lorryElapsed = lorryStart.map { now - $0 }.flatMap { $0 < 3.4 ? $0 : nil }
        scene.dust = dust
        scene.reduceMotion = reduceMotion
        scene.best = max(bestAtStart, 0)
        scene.resting = phase == .paused || { if case .over = phase { true } else { false } }()
        return scene
    }

    /// Day, dusk, night or dawn (0…3) for the real hour, where a run's sky starts.
    static func skyPhase(hour: Int) -> Int {
        switch hour {
        case 5..<8: 3
        case 8..<17: 0
        case 17..<20: 1
        default: 2
        }
    }

    // MARK: For the smoke run and renders

    /// `--ui-smoke`: swaps the course for `run` (an empty street, so the key checks can take their time).
    func replaceRunForSmoke(_ run: BinRun, at now: Double = BinRunController.now()) {
        self.run = run
        previous = (run.distance, run.y)
        actions = []
        clock = BinRunClock()
        clock.resume(at: now)
    }

    /// Pretends to be part-way into a run (renders): `ticks` of play with no input but jumping
    /// whatever's in the way.
    func loadForRender(_ run: BinRun, phase: Phase, line: String = "", now: Double) {
        self.run = run
        previous = (run.distance, run.y)
        self.line = line
        lineStart = now
        self.phase = phase
    }
}
