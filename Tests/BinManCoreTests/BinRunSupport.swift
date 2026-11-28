import Foundation

/// Running under Thread Sanitizer (CI's second test pass), where everything is some ten times
/// slower. The ideal-player searches (pure and single-threaded) run only in the ordinary pass, and
/// wall-clock bounds (the scanner's cancellation) are checked only there.
let underThreadSanitizer: Bool = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") != nil
@testable import BinManCore

/// A perfect player for Bin Run: searches the inputs (nothing, jump held, down held, decided every
/// few ticks) for a way through the course, depth first, never visiting the same state twice. If
/// it can't get through, nobody can (with that decision rate): that's the proof a course is fair.
enum IdealPlayer {
    private struct Key: Hashable {
        let tick: Int, y: Int, vy: Int, flags: Int, holdTicks: Int, buffer: Int, coyote: Int
        let held: Bool, down: Bool
    }

    private struct Frame {
        var run: BinRun
        let held: Bool
        let down: Bool
        var choice = 0
        let actionsBefore: Int
    }

    struct Result {
        /// Actions that get him to the goal, or nil if there's no way.
        let actions: [(tick: Int, action: BinRun.Action)]?
        let nodes: Int
        /// Gave up (too many nodes): not a proof either way.
        let exhausted: Bool
    }

    /// Looks for inputs that keep him going until tick `until`.
    static func play(_ start: BinRun, until: Int, every: Int = 2, maxNodes: Int = 3_000_000) -> Result {
        var stack = [Frame(run: start, held: false, down: false, actionsBefore: 0)]
        var actions: [(tick: Int, action: BinRun.Action)] = []
        var visited = Set<Key>()
        var nodes = 0
        while !stack.isEmpty {
            let i = stack.count - 1
            if stack[i].run.tick >= until { return Result(actions: actions, nodes: nodes, exhausted: false) }
            let choice = stack[i].choice
            stack[i].choice += 1
            if choice > 2 {
                let frame = stack.removeLast()
                actions.removeLast(actions.count - frame.actionsBefore)
                continue
            }
            nodes += 1
            if nodes > maxNodes { return Result(actions: nil, nodes: nodes, exhausted: true) }
            let jump = choice == 1, down = choice == 2
            let frame = stack[i]
            var run = frame.run
            var fresh: [(tick: Int, action: BinRun.Action)] = []
            if jump != frame.held { fresh.append((run.tick, jump ? .jumpDown : .jumpUp)) }
            if down != frame.down { fresh.append((run.tick, down ? .downDown : .downUp)) }
            var dead = false
            for k in 0..<every {
                run.step(BinRun.Input(jumpPressed: k == 0 && jump && !frame.held, jumpHeld: jump, downHeld: down))
                if run.crashed { dead = true; break }
            }
            if dead { continue }
            let flags = (run.grounded ? 1 : 0) | (run.holding ? 2 : 0) | (run.onPlatform ? 4 : 0)
            let key = Key(tick: run.tick, y: run.y, vy: run.vy, flags: flags, holdTicks: run.holdTicks,
                          buffer: run.bufferLeft, coyote: run.coyoteLeft, held: jump, down: down)
            guard visited.insert(key).inserted else { continue }
            let before = actions.count
            actions += fresh
            stack.append(Frame(run: run, held: jump, down: down, actionsBefore: before))
        }
        return Result(actions: nil, nodes: nodes, exhausted: false)
    }

    /// Ticks until he's gone `cells` past `x` (in units), at the speeds the course will give him.
    static func ticks(from run: BinRun, until x: Int) -> Int {
        var d = run.distance, t = run.tick
        while d < x {
            d += BinRun.speed(at: d)
            t += 1
        }
        return t
    }
}
