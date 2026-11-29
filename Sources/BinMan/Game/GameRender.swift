import BinManCore
import SwiftUI

/// `--render-game out.png`: Bin Run as a strip of frames, built from real game states (the same
/// simulation the app plays), for checking the art without a screen: running, jumping, ducking,
/// every obstacle, a bag to grab, standing on a bin, the lorry at a milestone, dusk, night and
/// dawn, a bump, the pause and game-over cards, and the narrowest street.
@MainActor
enum GameRender {
    typealias Kind = BinRun.Kind

    /// `--print-game-sprites`: every sprite in the game as a grid of letters with its palette,
    /// straight from the drawing code (for docs/GAME.md, so a port can copy the art exactly).
    static func printSprites() {
        var palette: [String: Character] = [:]
        var order: [String] = []
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        func hex(_ c: Color) -> String {
            guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "?" }
            let a = Int((n.alphaComponent * 100).rounded())
            let rgb = String(format: "%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()),
                             Int((n.blueComponent * 255).rounded()))
            return a == 100 ? rgb : "\(rgb)@\(a)%"
        }
        func grid(_ w: Int, _ h: Int, top: Int = 0, _ paint: (@escaping (Int, Int, Int, Int, Color) -> Void) -> Void) -> [String] {
            final class Cells { var rows: [[Character]] = [] }
            let cells = Cells()
            cells.rows = Array(repeating: Array(repeating: Character("."), count: w), count: h)
            paint { x, y, cw, ch, c in
                let key = hex(c)
                if palette[key] == nil { palette[key] = letters[min(order.count, letters.count - 1)]; order.append(key) }
                for yy in y..<(y + ch) where yy - top >= 0 && yy - top < h {
                    for xx in x..<(x + cw) where xx >= 0 && xx < w { cells.rows[yy - top][xx] = palette[key] ?? "?" }
                }
            }
            return cells.rows.map { String($0) }
        }
        let layout = StreetLayout(width: 900, binCount: 0)
        let run = BinRun(seed: 0, course: [])
        var scene = BinRunScene(layout: layout, run: run, distance: 0, height: 0, skyPhase: 0, t: 0)
        scene.reduceMotion = true // still frames: wings up, cat's first step, no flies
        var out: [String] = []
        for kind in BinRun.Kind.allCases {
            let spec = BinRun.spec(kind)
            // Drawn with its left edge at column crabLeft, bottom on the road line.
            let o = BinRun.Obstacle(kind: kind, x: 0, id: 0, variant: 0)
            let top = scene.groundRow - spec.altitude - spec.height
            let rows = grid(spec.width + 2, spec.height, top: top) { px in
                scene.drawObstacle(o, { x, y, w, h, c in px(x - scene.crabLeft, y, w, h, c) }, shadow: false)
            }
            out.append("\(kind) (\(spec.width) × \(spec.height), variant 0):")
            out += rows.map { "    " + $0 }
        }
        let p = BinRun.Pickup(x: 0, y: BinRun.Rules.pickupAltitude, id: 0)
        let ptop = scene.groundRow - BinRun.Rules.pickupAltitude / BinRun.Rules.U - BinRun.Pickup.height - 1
        out.append("pickup (7 × 8, plus its glint above):")
        out += grid(8, 10, top: ptop) { px in scene.drawPickup(p, { x, y, w, h, c in px(x - scene.crabLeft, y, w, h, c) }) }.map { "    " + $0 }
        for pose in PixelCrab.Pose.allCases where pose != .normal {
            var crab = PixelCrab(t: 0.4, mood: .idle, frozen: true)
            crab.pose = pose
            out.append("crab \(pose) (24 × 16, no outline, frame 0; the first three rows are above the sprite, for the tumble's stars):")
            out += grid(24, 19, top: -3) { px in
                let surface = RecordingSurface { r, c in px(Int(r.minX), Int(r.minY), Int(r.width), Int(r.height), c) }
                crab.draw(on: surface, cell: 1, origin: CGPoint(x: 0, y: 0))
            }.map { "    " + $0 }
        }
        out.append("palette:")
        out += order.map { "    \(palette[$0] ?? "?") \($0)" }
        print(out.joined(separator: "\n"))
    }

    /// `--check-game-loop`: the controller's contract with its canvas, without a screen. Every time
    /// the game starts wanting frames again (a new run, carrying on after a pause, the tumble after
    /// a hit, Again) the canvas must be told to start: in 0.11.0 nothing told it, and the picture
    /// froze after a pause or Again. Also checks the clock: 120 ticks for a second, whoever asks.
    /// Exits 0 if all's well. CI runs it.
    static func checkLoop() -> Bool {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            print((ok ? "  ok   " : "  FAIL ") + what)
            if !ok { failures.append(what) }
        }
        let game = BinRunController()
        var woken = 0
        game.wakeCanvas = { woken += 1 }
        var now = 1000.0
        game.start(.typed, seed: 7, at: now)
        check(woken == 1 && game.phase == .playing, "a new run wakes the canvas (\(woken))")
        game.replaceRunForSmoke(BinRun(seed: 0, course: []), at: now)
        // Frames and key presses both catch the clock up; asking twice for the same moment never
        // runs extra ticks, and a second of real time is 120 ticks.
        for _ in 0..<60 { now += 1.0 / 60; game.pump(at: now); game.pump(at: now) }
        check(game.run.tick == 120, "a second is 120 ticks, however often it's asked (\(game.run.tick))")
        game.keyDown(.p, at: now)
        check(game.phase == .paused && game.frameInterval == nil, "P pauses; the canvas rests")
        now += 30
        game.pump(at: now)
        check(game.run.tick == 120, "nothing moves while paused (\(game.run.tick))")
        let beforeResume = woken
        game.keyDown(.p, at: now)
        check(game.phase == .playing && woken == beforeResume + 1, "carrying on wakes the canvas")
        for _ in 0..<30 { now += 1.0 / 60; game.pump(at: now) }
        check(game.run.tick == 180, "and picks up where it left off, not 30 s later (\(game.run.tick))")
        now += 5
        game.pump(at: now)
        check(game.run.tick == 210, "a stall (5 s with no frame) is caught up by a quarter of a second at most (\(game.run.tick))")
        // A bin just ahead: the hit, the tumble, the card.
        let bin = BinRun.Obstacle(kind: .bin, x: game.run.distance + 30 * BinRun.Rules.U, id: 0)
        game.replaceRunForSmoke(BinRun(seed: 0, startDistance: game.run.distance, course: [bin]), at: now)
        for _ in 0..<60 { now += 1.0 / 60; game.pump(at: now) }
        check(game.phase == .crashed, "a hit: the tumble (\(game.phase))")
        now += BinRunController.overDelay
        game.pump(at: now)
        var over = false
        if case .over = game.phase { over = true }
        check(over && game.frameInterval == nil, "then the card, and the canvas rests")
        let beforeAgain = woken
        game.keyDown(.space, at: now)
        check(game.phase == .playing && woken == beforeAgain + 1, "Again wakes the canvas")
        game.leave()
        check(game.phase == .off, "Back to work leaves")
        print(failures.isEmpty ? "game loop: PASSED" : "game loop: FAILED (\(failures.count))")
        return failures.isEmpty
    }

    /// `--bench-game`: what a frame costs on the live (Core Graphics) path, whole and in parts.
    static func bench() {
        let width = 900.0, scale = 2.0
        guard let ctx = CGContext(data: nil, width: Int(width * scale), height: Int(StreetView.sceneHeight * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        var run = BinRun(seed: 20_261_127, startDistance: 6_000_000)
        for _ in 0..<200 { run.step(.none) }
        func time(_ name: String, _ body: (Int) -> Void) {
            let n = 600, t0 = CACurrentMediaTime()
            for i in 0..<n { body(i) }
            print(String(format: "%-12@ %.3f ms", name as NSString, (CACurrentMediaTime() - t0) / Double(n) * 1000))
        }
        func scene(_ i: Int) -> BinRunScene {
            BinRunScene(layout: StreetLayout(width: width, binCount: 0), run: run, distance: Double(run.distance + i * 900),
                        height: 0, skyPhase: 2, t: Double(i) / 60)
        }
        time("whole") { i in scene(i).draw(on: CGSurface(ctx)) }
        time("backdrop") { i in scene(i).backdrop.drawBackdrop(on: CGSurface(ctx)) }
        time("crab") { i in
            var crab = PixelCrab(t: Double(i) / 60, mood: .idle, frozen: false)
            crab.pose = .run; crab.outlined = true
            crab.draw(on: CGSurface(ctx), cell: 4, origin: CGPoint(x: 100, y: 100))
        }
        time("full opaque") { _ in CGSurface(ctx).fill(CGRect(x: 0, y: 0, width: width, height: 236), Color(hex: 0x3F9A52)) }
        time("full alpha") { _ in CGSurface(ctx).fill(CGRect(x: 0, y: 0, width: width, height: 236), Color(hex: 0x3F9A52).opacity(0.5)) }
        time("glow x3") { _ in for k in 0..<3 { CGSurface(ctx).glow(CGRect(x: k * 200, y: 0, width: 92, height: 92), Color(hex: 0xFFE9A0).opacity(0.35)) } }
        time("fills x1000") { _ in
            let s = CGSurface(ctx)
            for k in 0..<1000 { s.fill(CGRect(x: k % 200, y: 10, width: 4, height: 4), Color(hex: 0x3F9A52)) }
        }
    }

    /// Bin Run dressed for Christmas (part of `--render-christmas`).
    static func christmas(to url: URL, almanac: Almanac, snowing: Almanac) {
        let v = BinRun.speed(at: 0), u = BinRun.Rules.U
        func picture(_ caption: String, _ course: [(BinRun.Kind, Int)], sky: Int, _ day: Almanac, ticks: Int = 4,
                     width: Double = 860, start: Int = 6_000_000, input: (Int) -> BinRun.Input = { _ in .none }) -> some View {
            let obstacles: [BinRun.Obstacle] = course.enumerated().map {
                BinRun.Obstacle(kind: $0.element.0, x: start + v * ticks + $0.element.1 * u, id: $0.offset, variant: $0.offset)
            }
            var run = BinRun(seed: 7, startDistance: start, course: obstacles)
            var crashed: Int?
            for i in 0..<ticks {
                run.step(input(i))
                if run.crashed, crashed == nil { crashed = i }
            }
            var scene = BinRunScene(layout: StreetLayout(width: width, binCount: 0), run: run, distance: Double(run.distance),
                                    height: Double(run.y), skyPhase: sky, almanac: day, t: 3.1)
            scene.best = 1840
            if let crashed { scene.crashAgo = Double(ticks - crashed) / 120 + 0.3 }
            return VStack(alignment: .leading, spacing: 2) {
                CharacterRender.label(caption)
                Canvas { ctx, _ in scene.draw(on: CanvasSurface(ctx: ctx)) }.frame(width: width, height: StreetView.sceneHeight)
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 6) {
            picture("day, every obstacle", [(.bin, 40), (.doubleBin, 70), (.overflowBin, 110), (.bag, 140), (.cone, 165)], sky: 0, almanac)
            picture("snowing, the cat and the gulls", [(.cat, 40), (.gullLow, 95), (.gullHigh, 140)], sky: 0, snowing)
            picture("a jump", [(.bin, 4)], sky: 1, almanac, ticks: 40, input: { i in BinRun.Input(jumpPressed: i == 0, jumpHeld: i < 20) })
            picture("ducking, night", [(.gullLow, 4)], sky: 2, snowing, ticks: 26, input: { _ in BinRun.Input(downHeld: true) })
            picture("a bump, dawn", [(.bin, 30 - v * 30 / u)], sky: 3, almanac, ticks: 30)
            picture("560 pt", [(.bin, 60), (.bag, 100)], sky: 0, almanac, width: 560)
        }
        .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    static func strip(to url: URL) {
        let u = BinRun.Rules.U
        let v = BinRun.speed(at: 0)
        func ahead(_ ticks: Int, _ cells: Int) -> Int { v * ticks + cells * u }

        var frames: [AnyView] = []
        func add(_ caption: String, width: Double = 860, _ course: [(Kind, Int)], pickups: [Int] = [], ticks: Int = 0,
                 input: (Int) -> BinRun.Input = { _ in .none }, sky: Int = 0, lorry: Double? = nil, line: String = "",
                 best: Int = 1840, t: Double = 3.1, startDistance: Int = 0, card: BinRunSummary? = nil, paused: Bool = false,
                 almanac: Almanac = Almanac(season: .autumn, occasion: nil, weather: .clear)) {
            let obstacles = course.enumerated().map { BinRun.Obstacle(kind: $0.element.0, x: startDistance + $0.element.1, id: $0.offset, variant: $0.offset) }
            let bags = pickups.enumerated().map { BinRun.Pickup(x: startDistance + $0.element, y: BinRun.Rules.pickupAltitude, id: $0.offset) }
            var run = BinRun(seed: 7, startDistance: startDistance, course: obstacles, pickups: bags)
            var crashTick: Int?
            for i in 0..<ticks {
                run.step(input(i))
                if run.crashed, crashTick == nil { crashTick = i }
            }
            var scene = BinRunScene(layout: StreetLayout(width: width, binCount: 0), run: run, distance: Double(run.distance),
                                    height: Double(run.y), skyPhase: sky, almanac: almanac, t: t)
            scene.line = line
            scene.typed = 999
            scene.best = best
            scene.lorryElapsed = lorry
            if let crashTick { scene.crashAgo = card != nil ? 9 : Double(ticks - crashTick) / 120 + 0.3 }
            scene.resting = card != nil || paused
            let picture = Canvas { ctx, _ in scene.draw(on: CanvasSurface(ctx: ctx)) }
                .frame(width: width, height: StreetView.sceneHeight)
            let frame = AnyView(VStack(alignment: .leading, spacing: 2) {
                CharacterRender.label(caption)
                ZStack {
                    picture
                    if let card {
                        BinRunCard(title: card.verdict == .newBest ? "New best!" : "Ouch", line: card.line,
                                   detail: "Hauled \(BinRun.scoreLabel(card.score))   Best \(BinRun.scoreLabel(card.best))",
                                   trophy: card.trophy, primary: ("Again", "Space"), secondary: ("Back to work", "Esc"),
                                   onPrimary: {}, onSecondary: {})
                    } else if paused {
                        BinRunCard(title: "Paused", line: "Having a breather.", detail: nil, trophy: nil,
                                   primary: ("Carry on", "Space"), secondary: ("Back to work", "Esc"), onPrimary: {}, onSecondary: {})
                    }
                }
                .frame(width: width, height: StreetView.sceneHeight)
            })
            frames.append(frame)
            // Each frame on its own too, next to the strip, for looking at closely.
            let folder = url.deletingPathExtension().appendingPathExtension("frames")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            Snapshot.write(frame.padding(4).background(Color.black),
                           to: folder.appendingPathComponent(String(format: "%02d.png", frames.count)))
        }
        let hold: (Int) -> BinRun.Input = { i in BinRun.Input(jumpPressed: i == 0, jumpHeld: i < 20) }
        let tap: (Int) -> BinRun.Input = { i in BinRun.Input(jumpPressed: i == 0, jumpHeld: i == 0) }
        let duck: (Int) -> BinRun.Input = { _ in BinRun.Input(downHeld: true) }

        add("running, day, his opening line", [(.bin, ahead(0, 110)), (.bag, ahead(0, 190))], ticks: 2,
            line: "Right. Twenty years of dodging bins. Watch this.")
        add("a held jump over a bin, at the top", [(.bin, ahead(40, 4))], ticks: 40, input: hold)
        add("coming down after a tap", [(.cone, ahead(48, 70))], ticks: 48, input: tap)
        add("ducking under a low gull", [(.gullLow, ahead(26, 4))], ticks: 26, input: duck)
        add("standing on a bin top (they hold his weight)", [(.doubleBin, ahead(64, -10))], ticks: 64,
            input: { i in BinRun.Input(jumpPressed: i == 8, jumpHeld: i == 8) })
        add("every obstacle: bin, two bins, overflowing, bag, cone", [(.bin, ahead(0, 40)), (.doubleBin, ahead(0, 70)),
            (.overflowBin, ahead(0, 115)), (.bag, ahead(0, 145)), (.cone, ahead(0, 170))], ticks: 0)
        add("the cat strolling his way, a gull low (duck), a gull high (leave it)", [(.cat, ahead(0, 40)),
            (.gullLow, ahead(0, 95)), (.gullHigh, ahead(0, 140))], ticks: 0)
        add("a sitting cat further off (she gets up as he nears)", width: 1500, [(.cat, ahead(0, 275))], ticks: 0)
        add("a bin bag to grab, floating", [(.bin, ahead(0, 150))], pickups: [ahead(36, 40)], ticks: 22, input: hold)
        add("1 GB: the lorry goes by, dusk", [(.bin, ahead(0, 120))], sky: 1, lorry: 1.4, best: 2210, startDistance: 6_000_000)
        add("night", [(.overflowBin, ahead(0, 60)), (.gullHigh, ahead(0, 140))], sky: 2, best: 2210, startDistance: 12_000_000)
        add("dawn, in the rain", [(.cone, ahead(0, 80))], sky: 3, best: 2210, startDistance: 18_000_000,
            almanac: Almanac(season: .autumn, occasion: nil, weather: .rain))
        add("bump: knocked over", [(.bin, ahead(0, 30))], ticks: 30)
        add("paused", [(.bin, ahead(0, 90))], ticks: 4, paused: true)
        add("game over (new best, a trophy)", [(.bin, ahead(0, 30))], ticks: 30,
            card: BinRunSummary(score: 2134, best: 2134, verdict: .newBest,
                                line: Voice.Game.over(.newBest, score: BinRun.scoreLabel(2134)), trophy: .binRunner))
        add("game over (the very first bin)", [(.bin, ahead(0, 30))], ticks: 30,
            card: BinRunSummary(score: 4, best: 2134, verdict: .faceplant, line: Voice.Game.over(.faceplant, score: "4 MB"), trophy: .faceplant))
        add("the narrowest street (560 pt)", width: 560, [(.bin, ahead(0, 60)), (.gullLow, ahead(0, 110))], ticks: 0)

        let sheet = VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(frames.enumerated()), id: \.offset) { _, f in f }
        }
        .padding(10)
        .background(Color.black)
        Snapshot.write(sheet, to: url)
    }
}

/// A surface that hands each filled block to a closure (for printing sprites as grids).
private struct RecordingSurface: PixelSurface {
    let record: (CGRect, Color) -> Void
    func fill(_ rect: CGRect, _ color: Color) { record(rect, color) }
    func glow(_ rect: CGRect, _ color: Color) {}
    func measure(_ text: String, size: CGFloat, maxWidth: Double) -> CGSize { .zero }
    func text(_ text: String, size: CGFloat, color: Color, in rect: CGRect) {}
}
