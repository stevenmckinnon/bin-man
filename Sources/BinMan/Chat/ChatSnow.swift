import AppKit
import BinManCore
import SwiftUI

/// The chat's bit of Christmas, on the same days the street has snow lying (`Almanac.snowLies`:
/// the Christmas window, up north, with "Dress up for the season" on). Two things only: snow
/// settled along the composer's top edge, which never moves, and a few slow flakes over the empty
/// pane, which stop the moment there's a conversation to read (and never fall under Reduce Motion).
enum ChatSnow {
    /// Settled snow: pure white would vanish on the light pane, so there it's a cold blue-white
    /// with a firmer edge; on dark, a hair off white.
    static let cap = Color(nsColor: ChatTheme.dynamic(light: NSColor(srgbRed: 0.90, green: 0.93, blue: 0.97, alpha: 1),
                                                      dark: NSColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1)))
    static let capEdge = Color(nsColor: ChatTheme.dynamic(light: NSColor(srgbRed: 0.58, green: 0.65, blue: 0.77, alpha: 0.7),
                                                          dark: NSColor(white: 1, alpha: 0.35)))
    /// Falling flakes: white reads on dark, but on the light pane they need a cold grey-blue.
    static let flake = ChatTheme.dynamic(light: NSColor(srgbRed: 0.60, green: 0.67, blue: 0.79, alpha: 0.55),
                                         dark: NSColor(white: 1, alpha: 0.55))
}

extension EnvironmentValues {
    /// Renders: force the chat's snow on or off, whatever today is.
    @Entry var chatSnowOverride: Bool? = nil
}

/// Snow lying on top of a rounded rectangle of the given corner radius: thickest along the middle,
/// lumpy, thinning to nothing as it slides off round the corners. Drawn in the composer's own
/// frame, rising above its top edge.
struct SnowCap: Shape {
    var cornerRadius: CGFloat
    /// The deepest the snow gets above the edge.
    var depth: CGFloat = 4.5

    func path(in rect: CGRect) -> Path {
        let w = rect.width, r = min(cornerRadius, w / 2)
        guard w > 2 * r else { return Path() }
        // The composer's top edge, corners included: where the snow's underside rests.
        func edge(_ x: CGFloat) -> CGFloat {
            let dx: CGFloat = x < r ? r - x : (x > w - r ? x - (w - r) : 0)
            return r - (r * r - dx * dx).squareRoot()
        }
        // Thickness: tapers in over the corners, then lumps (fixed sines, so it never shifts).
        let start = r * 0.35, end = w - r * 0.35
        func thickness(_ x: CGFloat) -> CGFloat {
            guard x > start, x < end else { return 0 }
            let ramp = min(1, (x - start) / (r * 1.4), (end - x) / (r * 1.4))
            let eased = ramp * ramp * (3 - 2 * ramp)
            let lumps = 0.72 + 0.16 * sin(x * 0.11 + 0.6) + 0.09 * sin(x * 0.29 + 2.1) + 0.05 * sin(x * 0.67 + 4.0)
            return depth * eased * lumps
        }
        var top: [CGPoint] = []
        var bottom: [CGPoint] = []
        var x = start
        while x <= end {
            bottom.append(CGPoint(x: rect.minX + x, y: rect.minY + edge(x) + 0.5))
            top.append(CGPoint(x: rect.minX + x, y: rect.minY + edge(x) - thickness(x)))
            x += 1
        }
        var path = Path()
        path.move(to: bottom[0])
        top.forEach { path.addLine(to: $0) }
        bottom.reversed().forEach { path.addLine(to: $0) }
        path.closeSubpath()
        return path
    }
}

extension View {
    /// Settles snow on this view's top edge when `on`.
    func snowCap(_ on: Bool, cornerRadius: CGFloat) -> some View {
        overlay {
            if on {
                ZStack {
                    SnowCap(cornerRadius: cornerRadius).fill(ChatSnow.cap)
                    SnowCap(cornerRadius: cornerRadius).stroke(ChatSnow.capEdge, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.06), radius: 0.5, y: 0.5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// A light, slow snowfall: about twenty flakes, drifting on their own sine, fading in at the top
/// and out just before the bottom. Thirty frames a second is plenty for something this slow.
/// Drawn by `PixelCanvas`, not a `TimelineView`, which laid out the whole window for every frame
/// (about 30% of a core) and carried on while the window was hidden.
struct Snowfall: View {
    private struct Flake {
        let x: Double, size: Double, speed: Double, sway: Double, phase: Double, offset: Double
    }

    private static let flakes: [Flake] = (0..<22).map { i in
        // A fixed scatter (golden-ratio steps), so the fall looks the same every time.
        let a = Double(i) * 0.618_033_988_75
        let b = Double(i) * 0.414_213_562_37
        let c = Double(i) * 0.732_050_807_57
        func frac(_ v: Double) -> Double { v - v.rounded(.down) }
        return Flake(x: frac(a), size: 1.4 + 1.8 * frac(b), speed: 9 + 10 * frac(c), sway: 4 + 8 * frac(b + 0.3),
                     phase: frac(c + 0.5) * .pi * 2, offset: frac(a + b))
    }

    var body: some View {
        PixelCanvas(draw: Self.draw, interval: { _ in 1.0 / 30 })
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static func draw(_ surface: PixelSurface, size: CGSize, now: Date) {
        // Straight to Core Graphics: the flakes are round, and their colour follows light and dark,
        // which `CGSurface`'s kept colours don't.
        guard let cg = (surface as? CGSurface)?.cg else { return }
        let t = now.timeIntervalSinceReferenceDate
        cg.setShouldAntialias(true)  // `CGSurface` switches it off for pixel art.
        cg.setFillColor(ChatSnow.flake.cgColor)
        for flake in flakes {
            // Each flake's own loop: the pane's height plus a little, at its own speed.
            let travel = size.height + 20
            let y = (flake.offset * travel + t * flake.speed).truncatingRemainder(dividingBy: travel) - 10
            let x = flake.x * size.width + sin(t * 0.35 + flake.phase) * flake.sway
            let fade = min(1, max(0, (y + 10) / 40), max(0, (size.height - y) / 60))
            guard fade > 0 else { continue }
            cg.setAlpha(fade)
            cg.fillEllipse(in: CGRect(x: x - flake.size / 2, y: y - flake.size / 2, width: flake.size, height: flake.size))
        }
    }
}
