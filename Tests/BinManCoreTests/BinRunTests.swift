import Foundation
import Testing
@testable import BinManCore

// MARK: - The simulation

@Suite struct BinRunTests {
    typealias R = BinRun.Rules
    typealias Kind = BinRun.Kind
    let u = BinRun.Rules.U

    /// A run on an empty street (no generator, nothing in the way).
    func empty(at distance: Int = 0) -> BinRun { BinRun(seed: 0, startDistance: distance, course: []) }

    /// Steps until `done`, at most `limit` ticks. Returns the ticks taken.
    @discardableResult
    func run(_ r: inout BinRun, _ input: (Int) -> BinRun.Input = { _ in .none }, limit: Int = 2000,
             until done: (BinRun) -> Bool) -> Int {
        for i in 0..<limit {
            if done(r) { return i }
            r.step(input(r.tick))
        }
        return limit
    }

    // MARK: Determinism

    @Test func sameSeedAndInputsGiveTheSameGame() {
        let actions: [(tick: Int, action: BinRun.Action)] = [(300, .jumpDown), (318, .jumpUp), (700, .downDown), (760, .downUp)]
        var a = BinRun(seed: 99), b = BinRun(seed: 99)
        var ta = BinRun.InputTimeline(actions), tb = BinRun.InputTimeline(actions)
        for t in 0..<2000 {
            a.step(ta.input(at: t))
            b.step(tb.input(at: t))
            if t % 50 == 0 { #expect(a.stateHash == b.stateHash) }
        }
        #expect(a == b)
        // A different seed lays a different course.
        let c = BinRun(seed: 100)
        #expect(c.obstacles.map(\.x) != BinRun(seed: 99).obstacles.map(\.x))
    }

    @Test func theGeneratorIsMulberry32() {
        // The reference values of mulberry32 for seed 1, so a port can check its generator alone.
        var state: UInt32 = 1
        let first = (0..<3).map { _ in BinRun.mulberry32(&state) }
        #expect(first == [2_693_262_067, 11_749_833, 2_265_367_787])
        // And stable: the same three every time.
        var again: UInt32 = 1
        #expect((0..<3).map { _ in BinRun.mulberry32(&again) } == first)
    }

    // MARK: Recorded vectors (docs/GAME.md lists the same ones)

    struct Checkpoint { let tick: Int, score: Int, hash: UInt32, crashed: Bool }

    func check(seed: UInt32, actions: [(tick: Int, action: BinRun.Action)], _ checkpoints: [(at: Int, Checkpoint)]) {
        var r = BinRun(seed: seed)
        var timeline = BinRun.InputTimeline(actions)
        var t = 0
        for (at, expected) in checkpoints {
            while t < at { r.step(timeline.input(at: t)); t += 1 }
            #expect(r.tick == expected.tick, "seed \(seed) at \(at): tick")
            #expect(r.score == expected.score, "seed \(seed) at \(at): score")
            #expect(r.crashed == expected.crashed, "seed \(seed) at \(at): crashed")
            #expect(r.stateHash == expected.hash, "seed \(seed) at \(at): hash 0x\(String(r.stateHash, radix: 16))")
        }
    }

    @Test func vectorA_noInputRunsIntoTheFirstBin() {
        check(seed: 1, actions: [], [
            (120, Checkpoint(tick: 120, score: 16, hash: 0x0186_c93d, crashed: false)),
            (600, Checkpoint(tick: 329, score: 44, hash: 0xcf70_63ba, crashed: true)),
            (1200, Checkpoint(tick: 329, score: 44, hash: 0xcf70_63ba, crashed: true)),
        ])
        let r = BinRun.replay(seed: 1, actions: [], ticks: 600)
        #expect(r.crashedInto?.id == 0 && r.crashedInto?.kind == .bin)
    }

    static let vectorB: [(tick: Int, action: BinRun.Action)] = [
        (318, .jumpDown), (324, .jumpUp), (462, .jumpDown), (468, .jumpUp), (594, .jumpDown), (600, .jumpUp),
        (750, .jumpDown), (756, .jumpUp), (870, .jumpDown), (876, .jumpUp), (990, .jumpDown), (996, .jumpUp),
        (1104, .jumpDown), (1110, .jumpUp), (1212, .jumpDown), (1218, .jumpUp), (1362, .jumpDown), (1368, .jumpUp),
        (1470, .jumpDown), (1476, .jumpUp), (1572, .jumpDown), (1578, .jumpUp), (1692, .jumpDown), (1698, .jumpUp),
        (1806, .jumpDown), (1812, .jumpUp), (1932, .jumpDown), (1938, .jumpUp), (2046, .jumpDown), (2052, .jumpUp),
        (2178, .jumpDown), (2184, .jumpUp), (2310, .jumpDown), (2316, .jumpUp), (2454, .jumpDown), (2460, .jumpUp),
        (2580, .jumpDown), (2586, .jumpUp), (2718, .downDown), (2748, .downUp), (2862, .jumpDown), (2868, .jumpUp),
        (2964, .jumpDown), (2970, .jumpUp), (3108, .jumpDown), (3114, .jumpUp), (3216, .jumpDown), (3222, .jumpUp),
        (3372, .jumpDown), (3378, .jumpUp), (3540, .jumpDown), (3546, .jumpUp),
    ]

    @Test func vectorB_aCleanHalfMinute() {
        check(seed: 20_261_127, actions: Self.vectorB, [
            (600, Checkpoint(tick: 600, score: 81, hash: 0xf91a_6f34, crashed: false)),
            (1200, Checkpoint(tick: 1200, score: 168, hash: 0x0d89_139c, crashed: false)),
            (2400, Checkpoint(tick: 2400, score: 354, hash: 0x442c_c44b, crashed: false)),
            (3600, Checkpoint(tick: 3600, score: 559, hash: 0x63b8_6570, crashed: false)),
        ])
    }

    static let vectorC: [(tick: Int, action: BinRun.Action)] = [
        (5, .downDown), (40, .downUp), (60, .jumpDown), (66, .jumpUp), (100, .jumpDown), (118, .downDown),
        (125, .jumpDown), (126, .jumpUp), (130, .jumpUp), (140, .downUp), (200, .jumpDown), (201, .jumpUp),
        (209, .jumpDown), (230, .jumpUp), (300, .jumpDown), (318, .jumpUp), (330, .downDown), (338, .downUp),
        (420, .downDown), (520, .downUp),
    ]

    @Test func vectorC_bufferHoldFastFallAndDuck() {
        check(seed: 0xB1A5, actions: Self.vectorC, [
            (150, Checkpoint(tick: 150, score: 20, hash: 0xf54f_2056, crashed: false)),
            (300, Checkpoint(tick: 300, score: 40, hash: 0x2875_05e4, crashed: false)),
            (450, Checkpoint(tick: 450, score: 61, hash: 0x9665_c145, crashed: false)),
            (900, Checkpoint(tick: 463, score: 62, hash: 0x04e0_be50, crashed: true)),
        ])
    }

    // MARK: Speed and score

    @Test func speedRampsGentlyAndCaps() {
        #expect(BinRun.speed(at: 0) == R.startSpeed)
        #expect(BinRun.speed(at: 10 * u) == R.startSpeed + 1)
        #expect(BinRun.speed(at: 11_000 * u) == R.maxSpeed)
        #expect(BinRun.speed(at: 1_000_000 * u) == R.maxSpeed)
        var last = 0
        for d in stride(from: 0, through: 12_000 * u, by: 7 * u) {
            let v = BinRun.speed(at: d)
            #expect(v >= last)
            last = v
        }
        // Full speed takes over a minute of running (time = sum of distance / speed).
        var r = empty()
        let ticks = run(&r, limit: 20_000) { $0.speed >= R.maxSpeed }
        #expect(ticks > 70 * 120 && ticks < 100 * 120, "\(ticks) ticks to full speed")
    }

    @Test func scoreIsDistanceInMBPlusBags() {
        let bag = BinRun.Pickup(x: 40 * u, y: 0, id: 0)
        var r = BinRun(seed: 0, course: [], pickups: [bag])
        run(&r) { $0.bags == 1 }
        #expect(r.score == r.distance / R.distancePerMB + R.bagMB)
        #expect(r.score == r.distance / 6000 + 25)
    }

    @Test func scoreReadsInMBThenGB() {
        #expect(BinRun.scoreLabel(0) == "0 MB")
        #expect(BinRun.scoreLabel(999) == "999 MB")
        #expect(BinRun.scoreLabel(1000) == "1.00 GB")
        #expect(BinRun.scoreLabel(1049) == "1.04 GB")
        #expect(BinRun.scoreLabel(12_345) == "12.34 GB")
    }

    @Test func milestonesEveryGigabyte() {
        var r = empty(at: 999 * R.distancePerMB)
        var events: [BinRun.Event] = []
        for _ in 0..<10 { events += r.step(.none) }
        #expect(events.contains(.milestone(1)))
        #expect(r.milestones == 1)
    }

    // MARK: The course

    @Test func theFirstThingIsAlwaysAPlainBinAfterAClearRun() {
        for seed: UInt32 in [1, 2, 3, 77, 0xFFFF_FFFF] {
            let r = BinRun(seed: seed)
            #expect(r.obstacles.first?.kind == .bin)
            #expect(r.obstacles.first?.x == R.firstObstacle)
        }
    }

    @Test(.disabled(if: underThreadSanitizer, "a long search; the ordinary test pass runs it")) func kindsArriveOnlyOnceUnlocked() {
        var seen: [Int: BinRun.Obstacle] = [:]
        let play = IdealPlayer.play(BinRun(seed: 5), until: 14_000, every: 6)
        #expect(play.actions != nil)
        var r = BinRun(seed: 5)
        var timeline = BinRun.InputTimeline(play.actions ?? [])
        for t in 0..<14_000 {
            r.step(timeline.input(at: t))
            for o in r.obstacles where seen[o.id] == nil { seen[o.id] = o }
        }
        #expect(seen.count > 100)
        for o in seen.values where o.kind != .cat {
            #expect(o.x / u >= BinRun.spec(o.kind).unlock, "\(o.kind) at \(o.x / u)")
        }
        #expect(Set(seen.values.map(\.kind)) == Set(Kind.allCases), "every kind turns up in a long run")
    }

    // MARK: Jumping

    func apex(holding ticks: Int) -> Int {
        var r = empty()
        var best = 0
        for i in 0..<200 {
            r.step(BinRun.Input(jumpPressed: i == 0, jumpHeld: i < ticks))
            best = max(best, r.y)
            if r.grounded, i > 0 { break }
        }
        return best
    }

    @Test func holdingJumpsHigher() {
        let tap = apex(holding: 1), held = apex(holding: 1000)
        #expect(tap > 21 * u && tap < 23 * u, "tap \(Double(tap) / Double(u)) cells")
        #expect(held > 30 * u && held < 32 * u, "held \(Double(held) / Double(u)) cells")
        // In between for in-between holds, and holding past the limit makes no difference.
        #expect(apex(holding: 9) > tap && apex(holding: 9) < held)
        #expect(apex(holding: R.maxHoldTicks + 1) == apex(holding: 500))
    }

    @Test func aJumpLeavesTheGroundOnTheTickItsPressed() {
        var r = empty()
        let events = r.step(BinRun.Input(jumpPressed: true, jumpHeld: true))
        #expect(events.contains(.jumped))
        #expect(!r.grounded && r.y > 0)
    }

    @Test func downInTheAirFallsFaster() {
        func landing(fastFall: Bool) -> Int {
            var r = empty()
            r.step(BinRun.Input(jumpPressed: true, jumpHeld: false))
            return run(&r, { _ in BinRun.Input(downHeld: fastFall) }) { $0.grounded }
        }
        #expect(landing(fastFall: true) < landing(fastFall: false) - 20)
    }

    /// The tick on which a tap jump from tick 0 lands.
    var tapLanding: Int {
        var r = empty()
        r.step(BinRun.Input(jumpPressed: true))
        return run(&r) { $0.grounded } + 1
    }

    @Test func aPressJustBeforeLandingIsKept() {
        let land = tapLanding
        // Pressed at tick p, honoured on any of the 12 ticks from p: he jumps at land (the tick
        // after landing is the first he can) as long as land - p < 12.
        for (early, expected) in [(1, true), (5, true), (11, true), (12, false), (20, false)] {
            var r = empty()
            var jumpedAgain = false
            for t in 0..<(land + 40) {
                let events = r.step(BinRun.Input(jumpPressed: t == 0 || t == land - early, jumpHeld: false))
                if t >= land, events.contains(.jumped) { jumpedAgain = true; #expect(t == land) }
            }
            #expect(jumpedAgain == expected, "pressed \(early) ticks before he could jump")
        }
    }

    @Test func aJumpJustAfterWalkingOffABinStillCounts() {
        // Stand him on a bin, let him run off the end, press a few ticks later.
        func trial(pressAfter: Int) -> Bool {
            let bins = BinRun.Obstacle(kind: .doubleBin, x: 40 * u, id: 0)
            var r = BinRun(seed: 0, course: [bins])
            // Put him up there: hop on.
            run(&r, { t in BinRun.Input(jumpPressed: t == 10, jumpHeld: t >= 10 && t < 20) }) { $0.onPlatform }
            guard r.onPlatform else { return false }
            run(&r) { !$0.grounded }
            let walkedOff = r.tick - 1
            #expect(r.coyoteLeft == R.coyoteTicks - 1)
            var jumped = false
            for t in walkedOff + 1...walkedOff + 20 {
                let events = r.step(BinRun.Input(jumpPressed: t == walkedOff + pressAfter))
                if events.contains(.jumped) { jumped = true }
            }
            return jumped
        }
        #expect(trial(pressAfter: 1))
        #expect(trial(pressAfter: 8))
        #expect(!trial(pressAfter: 9))
        #expect(!trial(pressAfter: 15))
    }

    @Test func binsHoldHisWeight() {
        let bin = BinRun.Obstacle(kind: .doubleBin, x: 40 * u, id: 0)
        var r = BinRun(seed: 0, course: [bin])
        var landedOnTop = false
        for t in 0..<300 {
            let events = r.step(BinRun.Input(jumpPressed: t == 10, jumpHeld: t >= 10 && t < 20))
            if events.contains(.landed), r.onPlatform { landedOnTop = true; #expect(r.y == 13 * u) }
        }
        #expect(landedOnTop)
        #expect(!r.crashed && r.grounded && !r.onPlatform && r.y == 0, "ran along it and dropped off the end")
    }

    // MARK: Hit boxes

    @Test func hitBoxesTouchingDontCount() {
        // After one tick his box's right edge is at distance + 19 cells. A bin whose box starts
        // exactly there doesn't hit; one unit closer does.
        let v = BinRun.speed(at: 0)
        let edge = v + R.U * 19
        for (offset, hits) in [(0, false), (-1, true)] {
            let bin = BinRun.Obstacle(kind: .bin, x: edge - R.U + offset, id: 0)
            var r = BinRun(seed: 0, course: [bin])
            r.step(.none)
            #expect(r.crashed == hits, "offset \(offset)")
        }
    }

    @Test func hitBoxesAreForgivingInsideTheSprites() {
        let crab = BinRun.Crab.standBox, duck = BinRun.Crab.duckBox
        #expect(crab.x0 > 0 && crab.x1 < BinRun.Crab.width && crab.y0 >= 1)
        #expect(duck.y1 < crab.y1)
        for kind in Kind.allCases {
            let s = BinRun.spec(kind)
            #expect(s.box.x0 >= 1 && s.box.x1 <= s.width - 1, "\(kind) is narrower than its sprite")
            #expect(s.box.y1 < s.height, "\(kind) is shorter than its sprite")
        }
    }

    @Test func duckingPassesUnderALowGullAndStandingDoesnt() {
        for (ducking, hits) in [(true, false), (false, true)] {
            let gull = BinRun.Obstacle(kind: .gullLow, x: 60 * u, id: 0)
            var r = BinRun(seed: 0, course: [gull])
            run(&r, { _ in BinRun.Input(downHeld: ducking) }, limit: 300) { $0.crashed || $0.distance > 100 * self.u }
            #expect(r.crashed == hits, ducking ? "ducking" : "standing")
        }
    }

    @Test func aHighGullIsHarmlessUnlessHeJumpsIntoIt() {
        for (jump, hits) in [(false, false), (true, true)] {
            let gull = BinRun.Obstacle(kind: .gullHigh, x: 60 * u, id: 0)
            var r = BinRun(seed: 0, course: [gull])
            run(&r, { t in BinRun.Input(jumpPressed: jump && t == 40, jumpHeld: jump) }, limit: 300) {
                $0.crashed || $0.distance > 100 * self.u
            }
            #expect(r.crashed == hits, jump ? "jumping" : "running under")
        }
    }

    @Test func theCatComesToMeetHim() {
        let cat = BinRun.Obstacle(kind: .cat, x: 400 * u, id: 0)
        var r = BinRun(seed: 0, course: [cat])
        run(&r, limit: 2000) { $0.crashed }
        #expect(r.crashed && r.crashedInto?.kind == .cat)
        #expect(r.crashedInto.map { $0.x < 400 * u } == true, "she walked")
    }

    // MARK: Fair courses

    /// For every pair of kinds, at speeds right along the curve, the generator's tightest gap
    /// (no random extra) can be cleared by a player deciding 20 times a second.
    @Test(.disabled(if: underThreadSanitizer, "a long search; the ordinary test pass runs it")) func everyPairIsClearableAtEverySpeed() {
        var failures: [String] = []
        // Every 200 along the curve, and the top speed itself.
        for v in Array(stride(from: R.startSpeed, to: R.maxSpeed, by: 200)) + [R.maxSpeed] {
            let d0 = (v - R.startSpeed) * R.rampDistance
            for a in Kind.allCases {
                for b in Kind.allCases {
                    let aAt = d0 + 120 * u
                    let pa = BinRun.placement(of: a, at: aAt, gapRoll: 0)
                    let pb = BinRun.placement(of: b, at: pa.next, gapRoll: 0)
                    let course = [BinRun.Obstacle(kind: a, x: pa.start, id: 0), BinRun.Obstacle(kind: b, x: pb.start, id: 1)]
                    let start = BinRun(seed: 0, startDistance: d0, course: course)
                    let until = IdealPlayer.ticks(from: start, until: pb.met + 40 * u)
                    let result = IdealPlayer.play(start, until: until, every: 6)
                    if result.actions == nil { failures.append("v=\(v) \(a)→\(b)\(result.exhausted ? " (gave up)" : "")") }
                }
            }
        }
        #expect(failures.isEmpty, "\(failures)")
    }

    /// Whole generated courses (a dozen; kept modest, since CI runs the timing-sensitive tests
    /// alongside), long enough to reach full speed and stay there: never a hit that
    /// couldn't be avoided.
    @Test(.disabled(if: underThreadSanitizer, "a long search; the ordinary test pass runs it")) func longCoursesNeverForceAHit() {
        var failures: [UInt32] = []
        for seed: UInt32 in (1...12).map({ UInt32($0) &* 2_654_435_761 }) {
            let result = IdealPlayer.play(BinRun(seed: seed), until: 18_000, every: 6)
            if result.actions == nil { failures.append(seed) }
        }
        #expect(failures.isEmpty, "seeds with an unavoidable hit: \(failures)")
    }

    // MARK: Pausing

    @Test func pausingStopsTheClockAndChangesNothing() {
        var clock = BinRunClock()
        #expect(clock.ticks(until: 10.0) == 0) // the first call only starts it
        #expect(clock.ticks(until: 10.1) == 12)
        var r = empty()
        for _ in 0..<12 { r.step(.none) }
        let before = r
        clock.pause()
        #expect(clock.ticks(until: 60.0) == 0, "nothing while paused")
        #expect(r == before)
        clock.resume(at: 60.0)
        #expect(clock.ticks(until: 60.05) == 6, "picks up from the resume, not from before the pause")
    }

    @Test func aStallIsNeverCaughtUpAllAtOnce() {
        var clock = BinRunClock()
        _ = clock.ticks(until: 0)
        #expect(clock.ticks(until: 30) == 30, "at most a quarter of a second's ticks")
        #expect(clock.alpha >= 0 && clock.alpha <= 1)
    }

    @Test func noMoreTicksAfterACrash() {
        var r = BinRun.replay(seed: 1, actions: [], ticks: 400)
        let frozen = r
        #expect(r.step(BinRun.Input(jumpPressed: true, jumpHeld: true)).isEmpty)
        #expect(r == frozen)
    }
}

// MARK: - His record and the trophies

@Suite struct BinRunRecordTests {
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func verdicts() {
        var r = BinRunRecord()
        #expect(r.record(score: 4, hitFirst: true, at: date) == .faceplant)
        #expect(r.faceplantDate == date && r.runs == 1 && r.best == 4)
        #expect(r.record(score: 120, hitFirst: false, at: date) == .dreadful, "a tiny best isn't worth a fanfare")
        #expect(r.record(score: 900, hitFirst: false, at: date) == .newBest)
        #expect(r.record(score: 700, hitFirst: false, at: date) == .decent)
        #expect(r.record(score: 300, hitFirst: false, at: date) == .dreadful)
        #expect(r.best == 900 && r.runs == 5 && r.runnerDate == nil)
        #expect(r.record(score: 2000, hitFirst: false, at: date.addingTimeInterval(60)) == .newBest)
        #expect(r.runnerDate == date.addingTimeInterval(60))
        // The first time counts; later bests don't move the date.
        _ = r.record(score: 3000, hitFirst: false, at: date.addingTimeInterval(120))
        #expect(r.runnerDate == date.addingTimeInterval(60) && r.best == 3000)
    }

    @Test func trophiesComeFromTheRecord() {
        let history = HaulHistory(directory: nil)
        #expect(TrophyShelf.awards(history: history, binRun: nil).isEmpty)
        #expect(TrophyShelf.awards(history: history, binRun: BinRunRecord(best: 1999, runs: 3)).isEmpty)
        let won = TrophyShelf.awards(history: history, binRun: BinRunRecord(best: 2500, runs: 9, runnerDate: date, faceplantDate: date))
        #expect(won.map(\.trophy) == [.binRunner, .faceplant])
        #expect(won.first?.detail == "2.50 GB")
    }

    @Test func theRecordRidesInHisMemoriesAndToleratesJunk() throws {
        var state = CharacterState()
        state.binRun = BinRunRecord(best: 1234, bestDate: date, runs: 7)
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(CharacterState.self, from: data).binRun == state.binRun)
        // Older files have no record; odd values are cleaned up.
        #expect(try JSONDecoder().decode(CharacterState.self, from: Data("{}".utf8)).binRun == nil)
        let odd = try JSONDecoder().decode(BinRunRecord.self, from: Data(#"{"best": -5, "runs": "lots"}"#.utf8))
        #expect(odd.best == 0 && odd.runs == 0)
    }

    @Test func linesFitTheBubble() {
        let lines = Lines.capturing {
            _ = Voice.Game.start; _ = Voice.Game.hint; _ = Voice.Game.refusedBusy
            _ = Voice.Game.refusedWelcome; _ = Voice.Game.refusedQuestion
            for v: BinRunRecord.Verdict in [.faceplant, .dreadful, .decent, .newBest] {
                for score in [0, 999, 1000, 99_999_999] { _ = Voice.Game.over(v, score: BinRun.scoreLabel(score)) }
            }
        }.flatMap(\.options)
        #expect(lines.count > 30)
        for line in lines { #expect(line.count <= Voice.bubbleLimit, "\(line)") }
    }
}

// MARK: - Finding it

@Suite struct BinRunDialogueTests {
    func situation(talked: Set<SmallTalk> = [.vest], offered: Bool = false, available: Bool = true) -> Situation {
        var s = Situation()
        s.talkedAbout = talked
        s.gameOffered = offered
        s.gameAvailable = available
        return s
    }

    @Test func fancyAGameIsOfferedSparingly() {
        func offers(_ s: Situation) -> Bool {
            Dialogue.line(for: .chatMenu, in: s).replies.contains { $0.action == .playGame }
        }
        #expect(offers(situation()))
        #expect(!offers(situation(talked: [])), "never on the first chat")
        #expect(!offers(situation(offered: true)), "once a session")
        #expect(!offers(situation(available: false)), "not when it couldn't start")
        let line = Dialogue.line(for: .chatMenu, in: situation())
        #expect(line.replies.count == 3 && line.replies.last?.label == "Never mind", "it takes a topic's place, the way out stays")
        #expect(line.replies.allSatisfy { $0.label.count <= Dialogue.labelLimit })
    }

    @Test func aStaleGameReplyIsRefused() {
        let reply = Reply(Dialogue.gameReplyID, "Fancy a game?", action: .playGame)
        #expect(Dialogue.stillValid(reply, in: situation()))
        var busy = situation()
        busy.busy = true
        #expect(!Dialogue.stillValid(reply, in: busy))
        #expect(!Dialogue.stillValid(reply, in: situation(available: false)))
    }
}
