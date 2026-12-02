import BinManCore
import SwiftUI

enum CrabMood: Equatable, CaseIterable {
    case idle, scanning, thinking, happy, worried, sleeping, poked
    /// A quick look at the bin he's beside (something was ticked).
    case glancing
    /// A lot went out at once: whistling while he works.
    case whistling
    /// First sight of a bin over 5 GB.
    case wincing
    /// Waving the lorry off.
    case waving
    /// A haul was put back. Ah.
    case sheepish
    /// Head office is thinking: radio handset up to his eye stalk.
    case onRadio
    /// A proposal arrived: holding up the clipboard.
    case clipboard
    /// Holding up a rummage find.
    case holdingUp
}

/// The Bin Man: an 8-bit hermit crab in a hi-vis vest, drawn on a 24 × 16 pixel grid
/// and animated in stepped frames like an old game sprite.
struct CrabView: View {
    var mood: CrabMood = .idle
    /// Freeze on a single frame (used for the Dock and menu bar icons).
    var still = false
    /// Leave a margin for props (the radio's aerial, the clipboard, music notes). Icons don't.
    var roomForProps = true
    /// Eyes up at whatever's just gone on his head.
    var glanceUp = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    @Environment(\.wornHat) private var wornHat

    var body: some View {
        Group {
            if still || reduceMotion {
                // A still sprite: a plain Canvas, which also works in image renders.
                Canvas { ctx, size in paint(CanvasSurface(ctx: ctx), size, t: 0.4, frozen: true, hat: wornHat) }
            } else {
                // Moving: drawn by a plain view on its own clock, 8 frames a second (his animation
                // steps at 8), and not at all while its window is hidden.
                let mood = mood, paused = animationsPaused, hat = wornHat
                PixelCanvas(draw: { surface, size, now in
                    paint(surface, size, t: now.timeIntervalSinceReferenceDate, frozen: false, mood: mood, hat: hat)
                }, interval: { _ in paused ? nil : 1.0 / 8 })
            }
        }
        .accessibilityLabel("Bin Man the crab")
    }

    private func paint(_ surface: PixelSurface, _ size: CGSize, t: Double, frozen: Bool, mood: CrabMood? = nil, hat: Kit?) {
        // Props reach 4 cells above the grid and a cell either side.
        // Everything typed as Double up front: older Swift compilers find the mixed
        // CGFloat/Double arithmetic here ambiguous.
        let padX: Int = roomForProps ? 1 : 0
        let padTop: Int = roomForProps ? 4 : 0
        let cols = Double(PixelCrab.cols + padX * 2), rows = Double(PixelCrab.rows + padTop)
        let width = Double(size.width), height = Double(size.height)
        let cell: Double = min(width / cols, height / rows)
        let originX: Double = (width - cell * cols) / 2 + Double(padX) * cell
        let originY: Double = (height - cell * rows) / 2 + Double(padTop) * cell
        let origin = CGPoint(x: originX, y: originY)
        var crab = PixelCrab(t: t, mood: mood ?? self.mood, frozen: frozen)
        crab.lookUp = glanceUp
        guard let hat else {
            crab.draw(on: surface, cell: cell, origin: origin)
            return
        }
        // Room for the hat: the props' rows above him, or two rows of his legs. He bobs no higher than
        // it fits.
        crab.hat = PixelCrab.Hat(kit: hat.id, size: roomForProps ? .tall : .small)
        crab.maxLift = roomForProps ? 1 : 0
        let down: Double = roomForProps ? 0 : Double(PixelCrab.smallHatRows) * cell
        crab.draw(on: surface, cell: cell, origin: CGPoint(x: origin.x, y: origin.y + down))
    }
}

extension EnvironmentValues {
    /// The window can't be seen: anything animating should stop.
    @Entry var animationsPaused = false
    /// What's on his head: pictures of him wear it (the app's icon never does). The Santa hat at
    /// Christmas, unless he's been asked to wear something else off the lost-property pegs.
    @Entry var wornHat: Kit? = nil
}

struct PixelCrab {
    static let cols = 24
    static let rows = 16

    var t: Double
    let mood: CrabMood
    let frozen: Bool
    /// Legs alternate as if walking, whatever the mood.
    var walking = false
    /// Something else is moving him around, so don't scuttle on the spot.
    var fixedX = false
    /// Dark outline, so he stands out against a busy background.
    var outlined = false
    /// Which way he's paying attention: -1 left, 1 right, 0 straight ahead.
    var facing = 0
    /// Reaching up with the claw on this side (-1 left, 1 right) to hold a bin.
    var reach = 0
    /// Bin Run poses. They override the mood's body language.
    var pose: Pose = .normal
    /// Which step of the run he's on (it follows the distance, so faster running is faster legs).
    var runFrame = 0
    /// Just landed: squashed down a row.
    var squash = false
    var hat: Hat?
    /// Eyes up, at his hat.
    var lookUp = false

    /// Something off the lost-property pegs (`HatArt`), on one eye. Small: two rows lower, for
    /// little pictures of him with no room above; he's drawn two rows further down to make space,
    /// up to his knees.
    struct Hat: Equatable {
        let kit: String
        let size: HatSprite.Size
        /// The Santa hat, as it's always been.
        static let tall = Hat(kit: LostProperty.santa.id, size: .tall)
        static let small = Hat(kit: LostProperty.santa.id, size: .small)
    }
    static let smallHatRows = 2
    /// How far off the ground he may bob, in rows (pictures of him with no headroom).
    var maxLift = 99

    enum Pose: Equatable, CaseIterable {
        case normal
        /// Running in place, legs going, fists pumping.
        case run
        /// Going up: claws in the air, legs tucked.
        case jump
        /// Coming down: claws out for balance.
        case fall
        /// Flat to the ground, eyes down on the shell.
        case duck
        /// Ran into something: on his back, legs in the air, seeing stars.
        case tumble
    }

    /// Colour layers, painted in this order.
    enum Tone: CaseIterable {
        // Props held in a claw sit behind it (board, radio), their details in front.
        case hat, hatShade, fur, furShade, orange, orangeShade, yellow, yellowShade, brass, blue, hatInk, shadow, board, radio, shade, shell, light, vest, reflector, paper, metal, white, ink, blush, sparkle, sweat, dots, lamp

        var color: Color {
            switch self {
            case .shadow: .black.opacity(0.18)
            case .shade: Color(red: 0.68, green: 0.24, blue: 0.16)
            case .shell: Color(red: 0.89, green: 0.38, blue: 0.25)
            case .light: Color(red: 0.97, green: 0.55, blue: 0.40)
            case .vest: Color(red: 0.80, green: 0.93, blue: 0.20)
            case .reflector: Color(red: 0.86, green: 0.88, blue: 0.92)
            case .white: Color(red: 0.99, green: 0.97, blue: 0.93)
            case .ink: Color(red: 0.11, green: 0.09, blue: 0.10)
            case .blush: Color(red: 1.0, green: 0.55, blue: 0.62)
            case .sparkle: Color(red: 1.0, green: 0.82, blue: 0.30)
            case .sweat: Color(red: 0.45, green: 0.80, blue: 1.0)
            case .dots: .gray
            case .board: Color(red: 0.62, green: 0.43, blue: 0.24)
            case .paper: Color(red: 0.98, green: 0.98, blue: 0.96)
            case .metal: Color(red: 0.70, green: 0.74, blue: 0.78)
            case .radio: Color(red: 0.22, green: 0.24, blue: 0.27)
            case .lamp: Color(red: 1.0, green: 0.30, blue: 0.22)
            case .hat: Color(red: 0.80, green: 0.13, blue: 0.17)
            case .hatShade: Color(red: 0.60, green: 0.08, blue: 0.13)
            case .fur: Color(red: 0.97, green: 0.97, blue: 0.99)
            case .furShade: Color(red: 0.75, green: 0.80, blue: 0.87)
            case .orange: Color(red: 0.95, green: 0.50, blue: 0.11)
            case .orangeShade: Color(red: 0.70, green: 0.32, blue: 0.07)
            case .yellow: Color(red: 0.98, green: 0.79, blue: 0.13)
            case .yellowShade: Color(red: 0.72, green: 0.52, blue: 0.13)
            case .brass: Color(red: 0.85, green: 0.66, blue: 0.29)
            case .blue: Color(red: 0.22, green: 0.47, blue: 0.86)
            case .hatInk: Color(red: 0.20, green: 0.18, blue: 0.22)
            }
        }

        /// The hat layer: painted first, outline and all, so his eyes keep theirs.
        static let hatLayer: [Tone] = [.hat, .hatShade, .fur, .furShade, .orange, .orangeShade, .yellow, .yellowShade, .brass, .blue, .hatInk]

        /// A `HatArt` character. `~` (the brim) and the bobble are worked out where they're drawn.
        static func hat(_ ch: Character) -> Tone? {
            switch ch {
            case "r": .hat
            case "R": .hatShade
            case "w", "l", "p": .fur
            case "W", "P": .furShade
            case "o": .orange
            case "O": .orangeShade
            case "y": .yellow
            case "Y": .yellowShade
            case "b": .brass
            case "u": .blue
            case "k": .hatInk
            default: nil
            }
        }
    }

    var f8: Int { Int(t * 8) }
    var f4: Int { Int(t * 4) }

    var dx: Int {
        switch mood {
        case .scanning: fixedX ? 0 : Int((sin(t * 2.4) * 3).rounded())
        case .worried: f8 % 6 == 0 ? 1 : 0
        case .wincing: -1
        default: 0
        }
    }

    var dy: Int { max(-maxLift, naturalDy) }

    private var naturalDy: Int {
        switch pose {
        case .run: return squash ? 1 : (runFrame % 2 == 0 ? 0 : -1)
        case .jump, .fall, .tumble: return 0
        case .duck: return 3
        case .normal: break
        }
        if squash { return 1 }
        if frozen { return 0 }
        switch mood {
        case .happy: return [0, -1, -3, -4, -3, -1, 0, 0][Int(t * 10) % 8]
        case .poked: return -2
        case .scanning: return f8 % 2 == 0 ? 0 : -1
        case .worried, .sleeping, .wincing, .sheepish: return 0
        case .whistling, .waving: return f4 % 2 == 0 ? 0 : -1
        case .holdingUp: return -1
        default: return Int(t * 1.6) % 2 == 0 ? 0 : -1
        }
    }

    func draw(in ctx: inout GraphicsContext, cell: Double, origin: CGPoint) {
        draw(on: CanvasSurface(ctx: ctx), cell: cell, origin: origin)
    }

    func draw(on surface: PixelSurface, cell: Double, origin: CGPoint) {
        // Each pixel block is filled on its own: one combined path per colour can mis-fill
        // the gaps between far-apart blocks when antialiasing is off.
        var blocks: [Tone: [CGRect]] = [:]
        // On his back (a tumble), everything but the shadow is drawn upside down.
        let flipped = pose == .tumble
        let floor = hat?.size == .small ? Self.rows - Self.smallHatRows : 99
        func px(_ x: Int, _ y: Int, _ w: Int = 1, _ height: Int = 1, _ tone: Tone) {
            let h = min(height, floor - y)
            guard w > 0, h > 0 else { return }
            let row = flipped && tone != .shadow ? Self.rows - 1 - y - (h - 1) : y
            blocks[tone, default: []].append(CGRect(
                x: origin.x + Double(x) * cell, y: origin.y + Double(row) * cell,
                width: Double(w) * cell, height: Double(h) * cell))
        }

        let dx = dx, dy = dy

        // Shadow, shrinking while he's in the air. In the game the shadow is drawn on the road.
        let shrink = dy < -1 ? 2 : 0
        if pose == .normal { px(6 + dx + shrink, 15, 12 - shrink * 2, 1, .shadow) }

        // Legs: three a side, alternating while he scuttles.
        let bodyBottom = 12 + dy
        let airborne = dy < -1 || pose == .jump || pose == .fall
        for (i, x) in [6, 8, 10, 13, 15, 17].enumerated() {
            switch pose {
            case .duck:
                // Splayed out flat either side.
                px(i < 3 ? x - 1 - (2 - i) : x + 1 + (i - 3), 15, 2, 1, .shade)
                continue
            case .tumble:
                // Kicking at the sky.
                let kick = frozen ? 0 : (i + f8) % 2
                px(x + dx, bodyBottom + 1, 1, 2 + kick, .shade)
                continue
            case .run:
                // A proper stride: legs reach forward and back in turn.
                let stride = (i + runFrame) % 2
                px(x + dx + (stride == 0 ? 1 : 0), bodyBottom + 1, 1, max(1, 14 - bodyBottom - stride), .shade)
                continue
            default:
                break
            }
            var length = airborne ? 2 : 14 - bodyBottom
            if mood == .scanning || walking, (i + f8) % 2 == 0 { length -= 1 }
            px(x + dx, bodyBottom + 1, 1, length, .shade)
        }

        drawHat(dx: dx, dy: dy, px: px)
        for side in 0..<2 { drawClaw(side: side, dx: dx, dy: dy, px: px) }
        drawStalksAndEyes(dx: dx, dy: dy, px: px)

        // Shell: a rounded block (corners nipped off), with a highlight.
        px(6 + dx, 6 + dy, 12, 1, .shell)
        px(5 + dx, 7 + dy, 14, 5, .shell)
        px(6 + dx, 12 + dy, 12, 1, .shade)
        px(7 + dx, 6 + dy, 4, 1, .light)
        px(6 + dx, 7 + dy, 1, 1, .light)

        // Hi-vis vest: yellow with a reflective band.
        px(5 + dx, 9 + dy, 14, 3, .vest)
        px(5 + dx, 10 + dy, 14, 1, .reflector)
        px(11 + dx, 9 + dy, 2, 1, .shell) // V-neck

        drawMouth(dx: dx, dy: dy, px: px)

        if pose == .tumble {
            // Stars going round above him (rows past the bottom, which the flip puts up top).
            let turn = frozen ? 0 : f4 % 4
            let spots = [(4, 16), (11, 17), (19, 16), (11, 15)]
            for (k, (x, y)) in spots.enumerated() where k != turn { px(x, y, 1, 1, .sparkle) }
        }
        let moodProps = pose == .normal
        switch moodProps ? mood : .idle {
        case .thinking:
            for i in 0..<(Int(t * 3) % 4) { px(19 + i * 2, 1 + dy, 1, 1, .dots) }
        case .happy:
            for (i, (x, y)) in [(5, 2), (19, 1), (1, 12), (22, 11)].enumerated() {
                px(x, y, 1, 1, .sparkle)
                if (f8 + i) % 3 != 0 {
                    px(x - 1, y, 1, 1, .sparkle); px(x + 1, y, 1, 1, .sparkle)
                    px(x, y - 1, 1, 1, .sparkle); px(x, y + 1, 1, 1, .sparkle)
                }
            }
        case .worried, .wincing:
            px(19, 2 + f4 % 3, 1, 2, .sweat)
        case .sheepish:
            px(4, 2 + f4 % 2, 1, 2, .sweat)
        case .whistling:
            drawNotes(px: px)
        case .onRadio:
            drawRadio(dx: dx, dy: dy, px: px)
        case .clipboard:
            drawClipboard(dx: dx, dy: dy, px: px)
        case .holdingUp:
            drawFindTwinkle(px: px)
        case .sleeping:
            // Little "z"s drifting up.
            let rise = Int(t * 2) % 4
            drawZ(x: 18, y: 4 - rise / 2, px: px)
            if rise >= 2 { drawZ(x: 21, y: 1, px: px) }
        default:
            break
        }

        // The hat first, outline and all, then him over it, so his eyes keep their own outline.
        let hatTones = Tone.hatLayer
        if outlined {
            let o = cell / 2
            for tone in hatTones {
                for rect in blocks[tone] ?? [] { surface.fill(rect.insetBy(dx: -o, dy: -o), Tone.ink.color) }
            }
        }
        for tone in hatTones {
            for rect in blocks[tone] ?? [] { surface.fill(rect, tone.color) }
        }
        if outlined {
            let o = cell / 2
            let ink = Tone.ink.color
            for tone in [Tone.shade, .shell, .light, .vest, .reflector, .white, .ink, .blush, .board, .paper, .metal, .radio] {
                for rect in blocks[tone] ?? [] {
                    surface.fill(rect.insetBy(dx: -o, dy: -o), ink)
                }
            }
        }
        for tone in Tone.allCases where !hatTones.contains(tone) {
            let colour = tone.color
            for rect in blocks[tone] ?? [] {
                surface.fill(rect, colour)
            }
        }
    }

    /// On top of one eye, at an angle, with the bobble hanging in the gap between them. It goes where
    /// that eye goes, sits above any brow, and is painted behind it: his eyes are left exactly as they
    /// are without it. Each hat's pixels are in `HatArt`.
    private func drawHat(dx: Int, dy: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        guard let hat else { return }
        let santa = hat.kit == LostProperty.santa.id
        switch pose {
        case .tumble:
            // Knocked off, lying on the road beside him (rows counted from the ground up: he's
            // drawn upside down).
            if santa {
                px(19, 0, 5, 1, .fur)
                px(20, 1, 4, 1, .hat); px(21, 2, 3, 1, .hat); px(23, 2, 2, 1, .fur)
            } else if let sprite = HatArt.sprite(hat.kit, .small) {
                // The right way up, on the road.
                stamp(sprite, x: 20, top: 0, upsideDown: true, px: px)
            }
            return
        case .duck where santa:
            // Flat out behind him, no higher than his eyes.
            px(5, 6, 1, 3, .fur)
            px(3, 6, 2, 3, .hat); px(2, 7, 1, 2, .hat); px(0, 7, 2, 2, .fur)
            return
        default:
            break
        }
        // Ducking, anything else is held on, small, down on the eye that's down on the shell.
        let size = pose == .duck ? .small : hat.size
        guard let sprite = HatArt.sprite(hat.kit, size) else { return }
        let eye = hatEye(dx: dx, dy: dy)
        let x = eye.x, y = eye.y - (eye.brow ? 1 : 0)
        // The bobble flops as he goes, trails behind a jump and lags a fall.
        let flop: Int
        switch pose {
        case .jump: flop = 1
        case .fall: flop = -1
        case .run: flop = runFrame % 2 == 0 ? 0 : -1
        default:
            let moving: Bool = !frozen && (walking || mood == .scanning || mood == .happy || mood == .whistling)
            flop = moving && f4 % 2 == 1 ? -1 : 0
        }
        // The duck rides a frame behind him: up after he's gone up, down after he's come down.
        var lag = 0
        if hat.kit == LostProperty.duck.id, !frozen, pose == .normal {
            var before = self
            before.t -= 1.0 / 8
            lag = before.dy - dy
        }
        // Poke him and the cone wobbles.
        let wobble = hat.kit == LostProperty.cone.id && mood == .poked && !frozen && pose == .normal ? [0, 1, 0, -1][f8 % 4] : 0
        stamp(sprite, x: x + sprite.dx, top: y - sprite.rows.count + lag, flop: flop, wobble: wobble, px: px)
    }

    /// Lays a hat's rows down with their top-left at (`x`, `top`), a run of one colour at a time.
    /// `wobble` shifts the top half sideways; `upsideDown` puts the last row first (for when he is).
    private func stamp(_ sprite: HatSprite, x: Int, top: Int, flop: Int = 0, wobble: Int = 0, upsideDown: Bool = false,
                       px: (Int, Int, Int, Int, Tone) -> Void) {
        let count = sprite.rows.count
        for (i, row) in sprite.rows.enumerated() {
            let y = top + (upsideDown ? count - 1 - i : i)
            let shift = i < count / 2 ? wobble : 0
            var run: (start: Int, length: Int, tone: Tone, bobble: Bool)?
            func flush() {
                if let r = run { px(x + r.start + shift, y + (r.bobble ? flop : 0), r.length, 1, r.tone) }
                run = nil
            }
            for (j, ch) in row.enumerated() {
                // Without his outline the white brim would run into the white of his eye: a grey one.
                let tone: Tone? = ch == "~" ? (outlined ? .fur : .furShade) : Tone.hat(ch)
                guard let tone else { flush(); continue }
                let bobble = ch == "p" || ch == "P"
                if let r = run, r.tone == tone, r.bobble == bobble, r.start + r.length == j {
                    run?.length += 1
                } else {
                    flush()
                    run = (j, 1, tone, bobble)
                }
            }
            flush()
        }
    }

    /// The eye with the hat (the left one as we see it): its left edge, its top, and whether there's a
    /// brow over it.
    private func hatEye(dx: Int, dy: Int) -> (x: Int, y: Int, brow: Bool) {
        if pose == .duck { return (7 + dx, 3 + dy, false) }
        guard pose == .normal else { return (7 + dx, 1 + dy, pose == .run) }
        let droop = (mood == .worried || mood == .sleeping || mood == .sheepish) ? 1 : 0
        let sway = (mood == .idle && !frozen) ? [0, 0, 1, 0, 0, -1][Int(t * 1.2) % 6] : 0
        return (7 + dx + sway, 1 + dy + droop, mood == .worried || mood == .sheepish)
    }

    /// Two quavers drifting up and to the right.
    private func drawNotes(px: (Int, Int, Int, Int, Tone) -> Void) {
        let rise = frozen ? 1 : Int(t * 3) % 4
        // A quaver: round head, stem, flag.
        func note(_ x: Int, _ y: Int) {
            px(x, y + 3, 2, 2, .white); px(x + 1, y, 1, 3, .white); px(x + 2, y, 1, 1, .white); px(x + 3, y + 1, 1, 1, .white)
        }
        note(18, -1 - rise / 2)
        if rise >= 2 { note(22, -5 + rise / 2) }
    }

    /// A walkie-talkie, held up beside the right eye stalk, with its light blinking.
    private func drawRadio(dx: Int, dy: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        let x = 18 + dx, y = 1 + dy
        px(x, y, 3, 6, .radio)
        px(x + 2, y - 3, 1, 3, .radio)               // aerial
        px(x, y + 1, 3, 1, .metal); px(x, y + 3, 3, 1, .metal) // grille
        if frozen || f4 % 2 == 0 { px(x + 2, y - 4, 1, 1, .lamp) }
        if !frozen, Int(t * 2) % 2 == 0 {
            // A crackle of signal.
            px(x + 4, y - 4, 1, 1, .white); px(x + 5, y - 3, 1, 2, .white)
        }
    }

    /// The clipboard, held up in the left claw, with a list on it.
    private func drawClipboard(dx: Int, dy: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        let x = -1 + dx, y = 0 + dy
        px(x, y, 6, 7, .board)
        px(x + 1, y + 1, 4, 5, .paper)
        px(x + 2, y - 1, 2, 2, .metal) // clip
        for row in [2, 4] { px(x + 2, y + row, 3, 1, .dots) }
        px(x + 1, y + 2, 1, 1, .sweat); px(x + 1, y + 4, 1, 1, .sweat) // ticks
    }

    /// Twinkles round whatever he's holding up.
    private func drawFindTwinkle(px: (Int, Int, Int, Int, Tone) -> Void) {
        let on = frozen || f4 % 2 == 0
        px(21, -2, 1, 1, .sparkle)
        if on { px(20, -2, 1, 1, .sparkle); px(22, -2, 1, 1, .sparkle); px(21, -3, 1, 1, .sparkle); px(21, -1, 1, 1, .sparkle) }
        px(17, 0, 1, 1, on ? .white : .sparkle)
    }

    private func drawZ(x: Int, y: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        px(x, y, 3, 1, .white); px(x + 1, y + 1, 1, 1, .white); px(x, y + 2, 3, 1, .white)
    }

    private func drawClaw(side: Int, dx: Int, dy: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        var top: Int
        var open: Bool
        var shift = 0
        switch mood {
        case .idle:
            top = 4
            open = (f4 + side * 5) % 12 != 0 // the occasional snap
        case .scanning:
            top = 4 + (f8 + side) % 2
            open = (f8 + side) % 2 == 0
        case .happy:
            top = frozen ? 2 : 2 + (f8 + side) % 2
            open = true
        case .poked:
            top = 2
            open = true
        case .thinking:
            // One claw up to the chin, having a ponder.
            top = side == 1 ? 5 : 4
            open = false
        case .worried, .sleeping:
            top = 6
            open = false
        case .glancing:
            top = 4
            open = true
        case .whistling:
            // One claw swinging in time.
            top = side == 0 ? 4 + f4 % 2 : 4
            open = side == 1
        case .wincing:
            top = 5
            open = false
            shift = 1 // pulled in tight
        case .waving:
            if side == 1 {
                top = frozen ? 0 : f4 % 2
                shift = frozen ? 0 : (f4 % 2 == 0 ? 0 : -1)
                open = true
            } else {
                top = 4
                open = false
            }
        case .sheepish:
            // One claw up behind the head, scratching.
            top = side == 0 ? 2 + (frozen ? 0 : f4 % 2) : 6
            shift = side == 0 ? 2 : 0
            open = false
        case .onRadio:
            // The right claw holds the handset up; the left hangs about.
            top = side == 1 ? 4 : 5
            open = side == 0
        case .clipboard:
            top = side == 0 ? 6 : 5
            open = false
        case .holdingUp:
            top = side == 1 ? 0 : 4
            open = side == 0
        }
        switch pose {
        case .normal: break
        case .run:
            // Fists pumping, one up as the other comes down.
            top = 4 + (runFrame + side) % 2
            open = false
            shift = 0
        case .jump:
            top = 1
            open = true
            shift = -1
        case .fall:
            top = 3
            open = true
            shift = -1
        case .duck:
            top = 7
            open = false
            shift = -1
        case .tumble:
            top = 4
            open = true
            shift = 0
        }
        // Reaching for a bin: that claw goes up and out, arm and all.
        let reaching = pose == .normal && reach != 0 && (reach < 0 ? side == 0 : side == 1)
        if reaching {
            top = -3
            open = false
            shift = -1
        }

        // Left-hand coordinates; the right side is mirrored across the grid.
        func cell(_ x: Int, _ y: Int, _ w: Int, _ tone: Tone) {
            let mx = side == 0 ? x + shift : Self.cols - x - w - shift
            px(mx + dx, y + dy, w, 1, tone)
        }

        let pincer = open ? ["X.X", "X.X", "XXX", ".X."] : [".X.", "XXX", "XXX", ".X."]
        for (row, line) in pincer.enumerated() {
            for (col, ch) in line.enumerated() where ch == "X" {
                cell(col, top + row, 1, row == 0 ? .light : .shell)
            }
        }
        if top + 4 <= 9 { for y in (top + 4)...9 { cell(1, y, 1, .shade) } }
        if reaching {
            // A knuckle halfway up, so the long reach reads as an arm with an elbow.
            cell(0, 3, 1, .shade); cell(2, 3, 1, .shade)
        }
        // The arm meets the body; with a shift, the gap is bridged.
        cell(2, 9, 3 - shift, .shade)
    }

    private func drawStalksAndEyes(dx: Int, dy: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        if pose != .normal {
            drawGameEyes(dx: dx, dy: dy, px: px)
            return
        }
        let droop = (mood == .worried || mood == .sleeping || mood == .sheepish) ? 1 : 0
        let sway = (mood == .idle && !frozen) ? [0, 0, 1, 0, 0, -1][Int(t * 1.2) % 6] : 0
        let eyeY = 1 + dy + droop
        let eyeX = [7 + dx + sway, 14 + dx + sway]

        for x in eyeX {
            px(x + 1, eyeY + 3, 1, 6 - (eyeY + 3 - dy), .shade) // stalk down to the shell
        }

        if mood == .wincing {
            // Squeezed shut: > <
            px(eyeX[0], eyeY, 3, 3, .light); px(eyeX[1], eyeY, 3, 3, .light)
            px(eyeX[0], eyeY, 1, 1, .ink); px(eyeX[0] + 1, eyeY + 1, 2, 1, .ink); px(eyeX[0], eyeY + 2, 1, 1, .ink)
            px(eyeX[1] + 2, eyeY, 1, 1, .ink); px(eyeX[1], eyeY + 1, 2, 1, .ink); px(eyeX[1] + 2, eyeY + 2, 1, 1, .ink)
            return
        }
        if mood == .happy || mood == .waving && frozen {
            // Squinty happy arcs.
            for x in eyeX {
                px(x, eyeY, 3, 3, .light)
                px(x, eyeY + 2, 1, 1, .ink); px(x + 1, eyeY + 1, 1, 1, .ink); px(x + 2, eyeY + 2, 1, 1, .ink)
            }
            return
        }

        // Long enough to be caught at the street's idle frame rate.
        let blinking = mood != .poked && !frozen && t.truncatingRemainder(dividingBy: 4.3) < 0.22
        if mood == .sleeping || blinking {
            // Closed lids, so there's still a face there.
            for x in eyeX { px(x, eyeY, 3, 3, .light); px(x, eyeY + 2, 3, 1, .ink) }
            return
        }

        var look = (x: 0, y: 0)
        switch mood {
        case .thinking: look = (1, -1)
        case .onRadio: look = (1, 0)
        case .clipboard: look = (-1, 0)
        case .holdingUp: look = (1, -1)
        case .whistling: look = (0, -1)
        case .sheepish: look = (-1, 1)
        case .glancing: look = (facing == 0 ? 1 : facing, 1)
        case .waving: look = (1, 0)
        case .scanning: look = (cos(t * 2.4) >= 0 ? 1 : -1, 0)
        case .worried: look = (0, 1)
        case .poked: look = (0, 0)
        default:
            look = ([0, 1, 0, 0, -1, 0][Int(t * 0.7) % 6], [0, 0, 0, 1][Int(t * 0.3) % 4])
            // Beside a bin, he keeps half an eye on it.
            if facing != 0, mood == .idle { look.x = Int(t * 0.5) % 5 == 0 ? 0 : facing }
        }
        // Up at the hat, the one with it a little more so.
        if lookUp { look = (0, -1) }

        for x in eyeX {
            px(x, eyeY, 3, 3, .white)
            px(x + 1 + look.x, eyeY + 1 + look.y, 1, 1, .ink)
        }
        if mood == .worried {
            // Worried brows, sloping down at the outside.
            px(eyeX[0], eyeY - 1, 2, 1, .ink); px(eyeX[1] + 1, eyeY - 1, 2, 1, .ink)
        }
        if mood == .sheepish {
            // Brows up in the middle: sorry.
            px(eyeX[0] + 1, eyeY - 1, 2, 1, .ink); px(eyeX[1], eyeY - 1, 2, 1, .ink)
        }
    }

    /// Eyes for the game: always on the job, looking where he's going.
    private func drawGameEyes(dx: Int, dy: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        // Ducking, the stalks fold away and the eyes sit right on the shell.
        let eyeY = pose == .duck ? 3 + dy : 1 + dy
        let eyeX = [7 + dx, 14 + dx]
        if pose != .duck {
            for x in eyeX { px(x + 1, eyeY + 3, 1, 6 - (eyeY + 3 - dy), .shade) }
        }
        if pose == .tumble {
            // Seeing stars: an x for each eye.
            for x in eyeX {
                px(x, eyeY, 3, 3, .white)
                px(x, eyeY, 1, 1, .ink); px(x + 2, eyeY, 1, 1, .ink); px(x + 1, eyeY + 1, 1, 1, .ink)
                px(x, eyeY + 2, 1, 1, .ink); px(x + 2, eyeY + 2, 1, 1, .ink)
            }
            return
        }
        let look: (x: Int, y: Int) = switch pose {
        case .jump: (1, -1)
        case .fall: (1, 1)
        case .duck: (1, 0)
        default: (1, 0)
        }
        for x in eyeX {
            px(x, eyeY, 3, 3, .white)
            px(x + 1 + look.x, eyeY + 1 + look.y, 1, 1, .ink)
        }
        // Determined brows while he runs.
        if pose == .run || pose == .duck {
            px(eyeX[0], eyeY - 1, 2, 1, .ink); px(eyeX[1] + 1, eyeY - 1, 2, 1, .ink)
        }
    }

    private func drawMouth(dx: Int, dy: Int, px: (Int, Int, Int, Int, Tone) -> Void) {
        let y = 7 + dy
        switch pose {
        case .jump:
            // "Whee."
            px(11 + dx, y, 2, 2, .ink)
            return
        case .fall, .run, .duck:
            px(10 + dx, y, 4, 1, .ink)
            return
        case .tumble:
            px(10 + dx, y + 1, 1, 1, .ink); px(11 + dx, y, 2, 1, .ink); px(13 + dx, y + 1, 1, 1, .ink)
            return
        case .normal:
            break
        }
        switch mood {
        case .happy:
            px(10 + dx, y, 4, 1, .ink); px(11 + dx, y + 1, 2, 1, .blush)
            px(6 + dx, y, 2, 1, .blush); px(16 + dx, y, 2, 1, .blush)
        case .poked:
            px(11 + dx, y, 2, 2, .ink)
        case .worried:
            px(10 + dx, y + 1, 1, 1, .ink); px(11 + dx, y, 2, 1, .ink); px(13 + dx, y + 1, 1, 1, .ink)
        case .thinking:
            px(13 + dx, y, 1, 1, .ink)
        case .sleeping:
            px(11 + dx, y + 1, 2, 1, .ink)
        case .whistling:
            px(12 + dx, y, 1, 2, .ink); px(13 + dx, y, 1, 1, .ink)
        case .wincing:
            // Gritted teeth.
            px(10 + dx, y, 4, 2, .ink); px(10 + dx, y, 4, 1, .white)
        case .waving, .holdingUp:
            // A proper grin, cheeks and all.
            px(10 + dx, y, 1, 1, .ink); px(11 + dx, y + 1, 2, 1, .ink); px(13 + dx, y, 1, 1, .ink)
            px(7 + dx, y, 2, 1, .blush); px(15 + dx, y, 2, 1, .blush)
        case .sheepish:
            px(10 + dx, y + 1, 1, 1, .ink); px(11 + dx, y, 1, 1, .ink); px(12 + dx, y + 1, 1, 1, .ink); px(13 + dx, y, 1, 1, .ink)
            px(6 + dx, y, 2, 1, .blush); px(16 + dx, y, 2, 1, .blush)
        case .onRadio:
            // Talking: open, shut, open.
            if !frozen && f4 % 3 == 0 { px(11 + dx, y, 2, 1, .ink) } else { px(11 + dx, y, 2, 2, .ink) }
        default:
            px(10 + dx, y, 1, 1, .ink); px(11 + dx, y + 1, 2, 1, .ink); px(13 + dx, y, 1, 1, .ink)
        }
    }
}

#Preview {
    HStack {
        ForEach(CrabMood.allCases, id: \.self) {
            CrabView(mood: $0).frame(width: 140, height: 95)
        }
    }
    .padding()
}
