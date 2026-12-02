import BinManCore
import SwiftUI

/// One frame of Bin Run, drawn on the street's own grid with the street's own pieces: the sky,
/// rooftops, wall, pavement and road scroll past (the rooftops slower), he runs about a quarter of
/// the way in, and everything coming at him is drawn here block by block. Pure drawing: the
/// controller decides what's where.
struct BinRunScene {
    let layout: StreetLayout
    let run: BinRun
    /// How far he's come and how high he is, in course units, smoothed between ticks.
    let distance: Double
    let height: Double
    /// 0 day, 1 dusk, 2 night, 3 dawn.
    let skyPhase: Int
    var almanac = Almanac(season: .autumn, occasion: nil, weather: .clear)
    /// What's on his head (see `StreetScene.wearing`).
    var wearing: Wearing = .whateverHeLikes
    /// Seconds, for flapping, bobbing and twinkling.
    let t: Double
    var line = ""
    var typed = 0
    var landedAgo = 9.0
    var crashAgo: Double?
    var lorryElapsed: Double?
    var dust: [Dust] = []
    var reduceMotion = false
    var best = 0
    /// Paused or over: the picture sits back a little behind the card.
    var resting = false

    /// A speck kicked up on landing: where and when, and which way it went (cells, cells/s).
    struct Dust: Equatable {
        let x: Double, y: Double, vx: Double, vy: Double, born: Double
    }

    static let u = Double(BinRun.Rules.U)
    /// The hour each sky phase is drawn at (day, dusk, night, dawn).
    static let phaseClock: [(hour: Int, minute: Int)] = [(11, 0), (18, 40), (22, 0), (6, 30)]
    static let lorryLength = StreetScene.lorryLength
    static let ink = Color(hex: 0x1C171A)

    /// The road line his feet run on.
    var groundRow: Int { layout.rows - 3 }
    /// His sprite's left edge on screen.
    var crabLeft: Int { max(2, layout.cols / 4 - 12) }
    var dark: Bool { skyPhase == 1 || skyPhase == 2 }

    /// Screen column of a point on the course.
    func column(_ x: Int) -> Int { crabLeft + Int(((Double(x) - distance) / Self.u).rounded(.down)) }

    typealias Px = (Int, Int, Int, Int, Color) -> Void

    func draw(on surface: PixelSurface) {
        let cell = layout.cell
        let shake = shakeOffset
        func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) {
            guard w > 0, h > 0 else { return }
            surface.fill(CGRect(x: Double(x) * cell, y: Double(y) * cell, width: Double(w) * cell, height: Double(h) * cell), c)
        }
        // The cast and everything on the road shake together on a hit.
        func px(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) { fill(x + shake, y, w, h, c) }

        let street = backdrop
        street.drawBackdrop(on: surface)
        street.drawLights(surface, fill, columns: lampColumns)
        if let lorryElapsed {
            let route = LorryRoute(stopColumns: [], streetCols: layout.cols, lorryLength: Self.lorryLength, budget: 3.2)
            street.drawLorry(route.state(at: lorryElapsed), top: layout.kerbRow - 17, fill)
        }
        // Everything in his way gets the same dark outline he has, so it reads on the road, the
        // wall or the sky, at any speed: an outline pass, then the colours.
        let half = cell / 2
        func outline(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) {
            guard w > 0, h > 0 else { return }
            surface.fill(CGRect(x: Double(x + shake) * cell - half, y: Double(y) * cell - half,
                                width: Double(w) * cell + cell, height: Double(h) * cell + cell), Self.ink)
        }
        // A floating bag is black: its rim is cream instead, so it shows against a night sky too.
        func rim(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) {
            guard w > 0, h > 0 else { return }
            surface.fill(CGRect(x: Double(x + shake) * cell - half, y: Double(y) * cell - half,
                                width: Double(w) * cell + cell, height: Double(h) * cell + cell), Color(hex: 0xFFF8E7))
        }
        for p in run.pickups where !p.collected { drawPickup(p, rim); drawPickup(p, px) }
        for o in run.obstacles {
            drawObstacle(o, outline, shadow: false)
            drawObstacle(o, px, shadow: true)
        }
        drawDust(px)
        drawCrab(on: surface, shake: shake)
        if !reduceMotion { street.drawWeather(on: surface) }
        drawHUD(fill)
        if !line.isEmpty { street.drawSpeech(surface) }
        if let crashAgo, crashAgo < 0.07, !reduceMotion {
            fill(0, 0, layout.cols, layout.rows, Color.white.opacity(0.45))
        }
        if resting { fill(0, 0, layout.cols, layout.rows, Color.black.opacity(0.18)) }
    }

    /// The street behind it all, scrolled to where he's got to.
    var backdrop: StreetScene {
        let clock = Self.phaseClock[((skyPhase % 4) + 4) % 4]
        var s = StreetScene(layout: layout, t: reduceMotion ? 0.4 : t, frozen: reduceMotion, hour: clock.hour, minute: clock.minute,
                            almanac: almanac, life: !reduceMotion, bins: [], crabX: crabLeft - 6, crabMood: .idle, crabWalking: false,
                            speech: line, typed: typed, lorryElapsed: nil)
        s.scroll = distance / Self.u
        // The far rooftops drift by at a fifth of the speed; with Reduce Motion they stay put.
        s.skylineScroll = reduceMotion ? 0 : distance / Self.u * 0.2
        return s
    }

    private var shakeOffset: Int {
        guard let crashAgo, crashAgo < 0.25, !reduceMotion else { return 0 }
        return Int(crashAgo * 30) % 2 == 0 ? 1 : -1
    }

    /// Lamp posts at the back of the pavement, every 72 cells along the course.
    var lampColumns: [Int] {
        let spacing = 72
        let first = Int((distance / Self.u).rounded(.down)) / spacing - 2
        return (first..<(first + layout.cols / spacing + 4)).map { k in
            crabLeft + Int(((Double(k * spacing * BinRun.Rules.U) - distance) / Self.u).rounded(.down)) + 40
        }
    }

    // MARK: Things in the way

    func drawObstacle(_ o: BinRun.Obstacle, _ px: Px, shadow: Bool) {
        let spec = o.spec
        let left = column(o.x)
        guard left < layout.cols + 2, left + spec.width > -2 else { return }
        let top = groundRow - o.y / BinRun.Rules.U - spec.height
        func at(_ dx: Int, _ dy: Int, _ w: Int, _ h: Int, _ c: Color) { px(left + dx, top + dy, w, h, c) }
        // A shadow on the road under whatever's on the ground.
        if shadow, o.y == 0 { px(left + 1, groundRow, spec.width - 2, 1, .black.opacity(0.18)) }
        switch o.kind {
        case .bin:
            drawBin(variant: o.variant, at)
        case .doubleBin:
            drawBin(variant: o.variant, at)
            drawBin(variant: (o.variant + 1) % 4) { dx, dy, w, h, c in at(dx + 13, dy, w, h, c) }
        case .overflowBin:
            drawBin(variant: o.variant) { dx, dy, w, h, c in at(dx, dy + 4, w, h, c) }
            drawHeap(at)
        case .bag:
            drawBag(at)
        case .cone:
            drawCone(at)
        case .cat:
            drawCat(awake: o.x - Int(distance) < BinRun.Rules.catWake, at)
        case .gullLow, .gullHigh:
            drawGull(seed: o.id, at)
        }
    }

    /// The street's wheelie bin, in one of the street's colours: 12 × 14.
    private func drawBin(variant: Int, _ at: Px) {
        // Bright ones only: a dark bin vanishes on the road.
        let colours: [(UInt32, UInt32, UInt32)] = [(0x3F9A52, 0x2E7A3F, 0x55B869), (0xE09A2B, 0xB87A1C, 0xF2B550),
                                                    (0x3A6FD8, 0x2A55A8, 0x6E9BF0), (0xC9483F, 0x99302A, 0xE8705F)]
        let (body, shade, lid) = colours[((variant % 4) + 4) % 4]
        at(5, 0, 2, 1, Color(hex: shade))                    // handle
        at(1, 1, 10, 1, Color(hex: lid)); at(0, 2, 12, 1, Color(hex: lid))
        at(1, 3, 10, 4, Color(hex: body))
        at(2, 7, 8, 4, Color(hex: body))
        at(1, 4, 10, 1, Color(hex: shade))
        at(9, 5, 2, 2, Color(hex: shade)); at(8, 7, 2, 4, Color(hex: shade))
        at(2, 3, 1, 2, Color(hex: lid))
        at(2, 12, 2, 2, Color(hex: 0x1F2024)); at(8, 12, 2, 2, Color(hex: 0x1F2024))
        at(3, 11, 6, 1, Color(hex: shade))
    }

    /// Bags piled up out of an overflowing bin, lid propped on top: 4 rows above the bin.
    private func drawHeap(_ at: Px) {
        let bag = Color(hex: 0x24252B), sheen = Color(hex: 0x50535F), tie = Color(hex: 0xF2C14E)
        at(1, 0, 4, 1, bag); at(6, 0, 3, 1, bag)
        at(1, 1, 9, 3, bag); at(0, 3, 12, 2, bag)
        at(2, 1, 1, 2, sheen); at(7, 1, 1, 1, sheen)
        at(3, 0, 1, 1, tie); at(7, 0, 1, 1, tie)
        if !reduceMotion {
            // Flies, of course.
            for i in 0..<2 {
                let a = t * 6 + Double(i) * 2.6
                at(5 + Int((cos(a) * 4).rounded()), -3 + Int((sin(a * 1.4) * 1.5).rounded()), 1, 1, Color(hex: 0x1B1B1F))
            }
        }
    }

    /// A recycling sack sat in the road (a clear one, so it shows up on the tarmac): 7 × 7.
    private func drawBag(_ at: Px) {
        let sack = Color(hex: 0xD7E3EE), shade = Color(hex: 0xA9BCCF), tie = Color(hex: 0x3A6FD8)
        at(1, 0, 1, 1, sack); at(5, 0, 1, 1, sack)
        at(2, 1, 3, 1, tie)
        at(1, 2, 5, 1, sack)
        at(0, 3, 7, 3, sack)
        at(1, 6, 5, 1, sack)
        at(4, 3, 2, 1, shade); at(2, 4, 2, 1, shade); at(5, 5, 1, 1, Color(hex: 0x3BA55C)) // what's inside
        at(1, 3, 1, 2, .white)
    }

    /// A traffic cone: 7 × 11, two reflective bands.
    private func drawCone(_ at: Px) {
        let orange = Color(hex: 0xF08A24), dark = Color(hex: 0xB85E14), white = Color(hex: 0xF4F4F0)
        at(3, 0, 1, 2, orange)
        at(2, 2, 3, 2, orange); at(2, 3, 3, 1, white)
        at(2, 4, 3, 2, orange)
        at(1, 6, 5, 3, orange); at(1, 7, 5, 1, white)
        at(4, 2, 1, 7, dark)
        at(0, 9, 7, 2, dark); at(0, 9, 7, 1, Color(hex: 0xD06A1A))
    }

    /// The ginger cat from the wall, down on the road and strolling his way: 11 × 7, facing left.
    private func drawCat(awake: Bool, _ at: Px) {
        let fur = Color(hex: 0xD98A3D), stripe = Color(hex: 0xA8601F), eye = Color(hex: 0x7BD45A)
        if !awake {
            // Sat in the road, tail curled, not budging.
            at(4, 1, 1, 1, fur); at(6, 1, 1, 1, fur)
            at(4, 2, 3, 2, fur); at(5, 2, 1, 1, eye)
            at(3, 4, 5, 3, fur); at(4, 4, 1, 1, stripe); at(6, 4, 1, 1, stripe)
            at(8, 6, 3, 1, fur); at(10, 5, 1, 1, fur)
            return
        }
        let step = reduceMotion ? 0 : Int(t * 10) % 2
        at(1, 0, 1, 1, fur); at(3, 0, 1, 1, fur)             // ears
        at(0, 1, 4, 2, fur); at(1, 1, 1, 1, eye)             // head
        at(3, 2, 7, 3, fur)                                   // body
        at(5, 2, 1, 1, stripe); at(7, 2, 1, 1, stripe); at(9, 2, 1, 1, stripe)
        at(10, 0, 1, 2, fur); at(9, 1, 1, 1, fur)             // tail up
        if step == 0 {
            at(3, 5, 1, 2, fur); at(8, 5, 1, 2, fur)
        } else {
            at(4, 5, 1, 2, fur); at(7, 5, 1, 2, fur)
        }
    }

    /// A seagull, flapping, looking for chips: 12 × 7, facing left.
    private func drawGull(seed: Int, _ at: Px) {
        let white = Color(hex: 0xF7F8FA), grey = Color(hex: 0x8E959E), beak = Color(hex: 0xF2B43A), ink = Color(hex: 0x1C171A)
        let up = reduceMotion ? true : (Int(t * 7) + seed) % 2 == 0
        at(1, 1, 3, 3, white); at(2, 2, 1, 1, ink); at(0, 3, 1, 1, beak)    // head, eye, beak
        at(3, 3, 8, 2, white); at(4, 5, 5, 1, white)                       // body
        at(10, 3, 2, 1, grey); at(11, 4, 1, 1, grey)                       // tail
        if up {
            at(5, 2, 4, 1, grey); at(6, 1, 3, 1, grey); at(7, 0, 2, 1, grey)
        } else {
            at(5, 5, 4, 1, grey); at(6, 6, 3, 1, grey)
        }
    }

    /// A bin bag floating at jump height, glinting: grab it.
    func drawPickup(_ p: BinRun.Pickup, _ px: Px) {
        let left = column(p.x)
        guard left < layout.cols + 2, left + BinRun.Pickup.width > -2 else { return }
        let bob = reduceMotion ? 0 : Int((sin(t * 5 + Double(p.id)) * 1.2).rounded())
        let top = groundRow - p.y / BinRun.Rules.U - BinRun.Pickup.height + bob
        func at(_ dx: Int, _ dy: Int, _ w: Int, _ h: Int, _ c: Color) { px(left + dx, top + dy, w, h, c) }
        let bag = Color(hex: 0x24252B), sheen = Color(hex: 0x50535F), tie = Color(hex: 0xF2C14E), glint = Color(hex: 0xFFE58A)
        at(1, 1, 1, 1, bag); at(5, 1, 1, 1, bag)
        at(2, 2, 3, 1, tie)
        at(1, 3, 5, 1, bag)
        at(0, 4, 7, 3, bag)
        at(1, 7, 5, 1, bag)
        at(1, 4, 1, 2, sheen)
        let on = reduceMotion || Int(t * 4 + Double(p.id)) % 2 == 0
        at(6, 0, 1, 1, glint)
        if on { at(5, 0, 1, 1, glint); at(7, 0, 1, 1, glint); at(6, -1, 1, 1, glint); at(6, 1, 1, 1, glint) }
    }

    private func drawDust(_ px: Px) {
        for d in dust {
            let age = t - d.born
            guard age >= 0, age < 0.35 else { continue }
            let x = d.x + d.vx * age - distance / Self.u
            let y: Double = d.y + d.vy * age - 40 * age * age
            let c = Color(hex: 0xC9CDD1).opacity(1 - age / 0.35)
            px(crabLeft + Int(x.rounded()), groundRow - 1 - Int(max(0, y).rounded()), 1, 1, c)
        }
    }

    // MARK: Him

    private func drawCrab(on surface: PixelSurface, shake: Int) {
        let cell = layout.cell
        var crab = PixelCrab(t: t, mood: .idle, frozen: reduceMotion && crashAgo == nil)
        crab.fixedX = true
        crab.outlined = true
        if let hat = LostProperty.onHead(wearing, earned: { _ in true }, almanac: almanac) {
            crab.hat = PixelCrab.Hat(kit: hat.id, size: .tall)
        }
        var x = Double(crabLeft), lift = height / Self.u
        if let crashAgo {
            // Knocked back and over, a little hop, then flat on his back.
            crab.pose = .tumble
            let k: Double = min(1, crashAgo / 0.45)
            let hop: Double = reduceMotion ? 0 : sin(Double.pi * k) * 6
            x -= 6 * k
            lift = max(lift * (1 - k), 0) + hop
        } else if run.ducking {
            crab.pose = .duck
        } else if !run.grounded {
            crab.pose = run.vy > 0 ? .jump : .fall
        } else {
            crab.pose = .run
            crab.runFrame = Int(distance / (Self.u * 10))
            crab.squash = landedAgo < 0.08
        }
        let liftCells = Int(lift.rounded())
        // His shadow on the road, smaller the higher he goes.
        let shrink = min(4, liftCells / 6)
        let shadowLeft = Int(x.rounded()) + 6 + shrink + shake
        surface.fill(CGRect(x: Double(shadowLeft) * cell, y: Double(groundRow) * cell,
                            width: Double(12 - shrink * 2) * cell, height: cell), .black.opacity(0.2))
        let originX = (x.rounded() + Double(shake)) * cell
        let originY = Double(groundRow - PixelCrab.rows - liftCells) * cell
        crab.draw(on: surface, cell: cell, origin: CGPoint(x: originX, y: originY))
    }

    // MARK: Score

    /// "HI 2.10 GB   0.84 GB" in the top right, in the game's own little pixel letters.
    private func drawHUD(_ px: Px) {
        let ink = Color(hex: dark ? 0xFFF8E7 : 0x24252B)
        let soft = ink.opacity(0.6)
        let now = BinRun.scoreLabel(run.score)
        // Left of the sun (or moon), which lives in the top right corner.
        let right = layout.cols - 25
        let nowWidth = PixelFont.width(now)
        let hi = best > 0 ? "HI " + BinRun.scoreLabel(best) : ""
        let hiWidth = PixelFont.width(hi)
        if dark {
            // After dark, a strip of night behind the numbers so the stars don't get in among them.
            let left = right - nowWidth - (hi.isEmpty ? 0 : hiWidth + 6) - 2
            px(left, 1, right - left + 2, 7, Color(hex: 0x0B1030).opacity(0.85))
        }
        PixelFont.draw(now, x: right - nowWidth, y: 2, color: ink, px)
        if !hi.isEmpty { PixelFont.draw(hi, x: right - nowWidth - 6 - hiWidth, y: 2, color: soft, px) }
    }
}

/// Little 3 × 5 pixel letters for the score, so it's drawn like everything else (and costs
/// nothing to lay out).
enum PixelFont {
    static let glyphs: [Character: [String]] = [
        "0": ["XXX", "X.X", "X.X", "X.X", "XXX"], "1": [".X.", "XX.", ".X.", ".X.", "XXX"],
        "2": ["XXX", "..X", "XXX", "X..", "XXX"], "3": ["XXX", "..X", ".XX", "..X", "XXX"],
        "4": ["X.X", "X.X", "XXX", "..X", "..X"], "5": ["XXX", "X..", "XXX", "..X", "XXX"],
        "6": ["XXX", "X..", "XXX", "X.X", "XXX"], "7": ["XXX", "..X", ".X.", ".X.", ".X."],
        "8": ["XXX", "X.X", "XXX", "X.X", "XXX"], "9": ["XXX", "X.X", "XXX", "..X", "XXX"],
        ".": ["...", "...", "...", "...", ".X."], " ": ["...", "...", "...", "...", "..."],
        "M": ["X.X", "XXX", "XXX", "X.X", "X.X"], "G": ["XXX", "X..", "X.X", "X.X", "XXX"],
        "B": ["XX.", "X.X", "XX.", "X.X", "XX."], "H": ["X.X", "X.X", "XXX", "X.X", "X.X"],
        "I": ["XXX", ".X.", ".X.", ".X.", "XXX"],
    ]

    static func width(_ text: String) -> Int { max(0, text.count * 4 - 1) }

    static func draw(_ text: String, x: Int, y: Int, color: Color, _ px: (Int, Int, Int, Int, Color) -> Void) {
        for (i, ch) in text.enumerated() {
            guard let rows = glyphs[ch] else { continue }
            for (r, row) in rows.enumerated() {
                for (c, bit) in row.enumerated() where bit == "X" { px(x + i * 4 + c, y + r, 1, 1, color) }
            }
        }
    }
}
