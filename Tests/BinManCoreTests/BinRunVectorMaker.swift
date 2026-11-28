import Foundation
import Testing
@testable import BinManCore

/// `BINRUN_VECTORS=1 swift test --filter BinRunVectorMaker`: prints fresh test vectors (only
/// needed if the rules change on purpose; then update BinRunTests and docs/GAME.md together).
@Suite struct BinRunVectorMaker {
    @Test func make() {
        guard ProcessInfo.processInfo.environment["BINRUN_VECTORS"] != nil else { return }
        var out: [String] = []
        func describe(_ name: String, seed: UInt32, actions: [(tick: Int, action: BinRun.Action)], checkpoints: [Int]) {
            out.append("== \(name) seed \(seed)")
            out.append("actions: " + actions.map { "(\($0.tick), .\($0.action))" }.joined(separator: ", "))
            var run = BinRun(seed: seed)
            var tl = BinRun.InputTimeline(actions)
            var t = 0
            for c in checkpoints {
                while t < c { run.step(tl.input(at: t)); t += 1 }
                out.append("at \(c): tick \(run.tick) score \(run.score) distance \(run.distance) y \(run.y) crashed \(run.crashed) into \(run.crashedInto.map { "\($0.kind) #\($0.id)" } ?? "-") hash 0x\(String(run.stateHash, radix: 16))")
            }
        }
        describe("A: no input", seed: 1, actions: [], checkpoints: [120, 600, 1200])
        let b = IdealPlayer.play(BinRun(seed: 20_261_127), until: 3600, every: 6)
        describe("B: ideal player", seed: 20_261_127, actions: b.actions ?? [], checkpoints: [600, 1200, 2400, 3600])
        let c: [(tick: Int, action: BinRun.Action)] = [
            (5, .downDown), (40, .downUp), (60, .jumpDown), (66, .jumpUp), (100, .jumpDown), (130, .jumpUp),
            (118, .downDown), (125, .jumpDown), (126, .jumpUp), (140, .downUp), (200, .jumpDown), (201, .jumpUp),
            (209, .jumpDown), (230, .jumpUp), (300, .jumpDown), (318, .jumpUp), (330, .downDown), (338, .downUp),
            (420, .downDown), (520, .downUp),
        ]
        describe("C: buffer, hold, fast fall, duck", seed: 0xB1A5, actions: c, checkpoints: [150, 300, 450, 900])
        try? out.joined(separator: "\n").write(toFile: "/private/tmp/claude-501/-Users-stevemckinnon-orca-workspaces-bin-man-krill/0b01f43e-3049-458e-b73d-624607714caa/scratchpad/game-work/vectors.txt", atomically: true, encoding: .utf8)
    }
}
