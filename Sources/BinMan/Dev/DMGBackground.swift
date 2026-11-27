import AppKit
import SwiftUI

/// The installer window's background: the street at dusk, him between the app and the
/// Applications folder, pointing the way, and an arrow painted on the road. Drawn on the same
/// pixel grid and with the same palette as the street, so it's reproducible from code.
///
/// `BinMan --render-dmg-background out.png` writes `out.png` (660 × 440 px) and `out@2x.png`
/// (1320 × 880 px); scripts/make-dmg.sh uses them (packaging/dmg/). The window shows the top
/// 660 × 400 points; the extra 40 covers a Finder whose title bar is shorter than this one.
///
/// The layout must match packaging/dmg/settings.py: icons centred at `appIcon` and `applications`,
/// 128 pt, labels under them on the mid-grey pavement (readable in Finder's dark and light text).
@MainActor
enum DMGBackground {
    static let size = CGSize(width: 660, height: 440)
    static let appIcon = CGPoint(x: 165, y: 214)
    static let applications = CGPoint(x: 495, y: 214)
    static let line = "Drag me to Applications.\nI'll take it from there."

    static func write(to url: URL) {
        let base = url.deletingPathExtension()
        let retina = base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + "@2x.png")
        for (scale, out) in [(1.0, url), (2.0, retina)] {
            guard let image = render(scale: scale),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                FileHandle.standardError.write(Data("BinMan: couldn't render the DMG background\n".utf8))
                exit(1)
            }
            // 72 dpi at 1x, 144 dpi at 2x, so tools treat both as the same size in points.
            let rep = NSBitmapImageRep(data: png)
            rep?.size = size
            try? (rep?.representation(using: .png, properties: [:]) ?? png).write(to: out)
        }
    }

    static func render(scale: Double) -> CGImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Top-left origin, in points, like Finder and the street.
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        draw(on: CGSurface(cg))
        NSGraphicsContext.restoreGraphicsState()
        return cg.makeImage()
    }

    // MARK: Drawing

    /// One street cell is 4 points, as on a wide street in the app.
    static let cell = 4.0
    static var cols: Int { Int(size.width / cell) }
    static var rows: Int { Int(size.height / cell) }
    /// Rows (in cells) where things start.
    static let wallTop = 40, paveTop = 52, kerbRow = 80

    static func draw(on surface: PixelSurface) {
        func px(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Color) {
            guard w > 0, h > 0 else { return }
            surface.fill(CGRect(x: Double(x) * cell, y: Double(y) * cell, width: Double(w) * cell, height: Double(h) * cell), color)
        }
        sky(px)
        skyline(px)
        ground(px)
        lamps(surface, px)
        roadArrow(px)
        crab(surface)
        bubble(surface)
    }

    /// Dusk, as the street has it at seven in the evening, with the first stars.
    private static func sky(_ px: (Int, Int, Int, Int, Color) -> Void) {
        let bands: [UInt32] = [0x2B2560, 0x3B2E6E, 0x5A3C7E, 0x7A4A8C, 0xA95A86, 0xD9737A, 0xF5A66B]
        let bandHeight = Int((Double(wallTop) / Double(bands.count)).rounded(.up))
        for (i, hex) in bands.enumerated() { px(0, i * bandHeight, cols, bandHeight, Color(hex: hex)) }
        // Stars scattered over the top of the sky (a fixed little generator, so it's the same every time).
        var seed: UInt32 = 0x2B25_6000
        for i in 0..<30 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let x = Int(seed >> 8) % cols
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let y = Int(seed >> 8) % 18
            px(x, y, 1, 1, Color.white.opacity(i % 3 == 0 ? 0.9 : 0.55))
        }
        // The moon, top right.
        let moon = Color(hex: 0xF3F1DC), shade = Color(hex: 0xCFCDB6)
        let ox = cols - 20, oy = 4
        px(ox + 1, oy, 4, 6, moon); px(ox, oy + 1, 6, 4, moon)
        px(ox + 3, oy + 1, 1, 1, shade); px(ox + 1, oy + 3, 2, 1, shade)
    }

    /// Far-off rooftops with their windows coming on.
    private static func skyline(_ px: (Int, Int, Int, Int, Color) -> Void) {
        let wall = Color(hex: 0x5F4580), roof = Color(hex: 0x4F376E), glass = Color(hex: 0x735893), lit = Color(hex: 0xFFD76A)
        var x = -6, index = 0
        while x < cols {
            let height = 9 + (index * 7) % 3 * 2
            let top = wallTop - height
            px(x, top, 22, height, wall)
            for step in 0..<4 { px(x + step * 2 - 1, top - 1 - step, 24 - step * 4, 1, roof) }
            px(x + 15, top - 6, 2, 3, roof)
            for (slot, wx) in [4, 14].enumerated() {
                px(x + wx, top + 3, 4, 3, (index * 5 + slot * 3) % 4 != 0 ? lit : glass)
            }
            x += 22
            index += 1
        }
    }

    /// Garden wall, a wide pavement in a mid grey (Finder's labels sit on it, and they're dark on a
    /// light Mac and white on a dark one), the kerb and the road.
    private static func ground(_ px: (Int, Int, Int, Int, Color) -> Void) {
        px(0, wallTop, cols, paveTop - wallTop, Color(hex: 0xB9A9AE))
        px(0, wallTop, cols, 1, Color(hex: 0xCDBFC2))
        var row = wallTop + 3
        while row < paveTop { px(0, row, cols, 1, Color(hex: 0xA99A9F)); row += 3 }
        px(0, paveTop, cols, kerbRow - paveTop, Color(hex: 0x6F7882))
        px(0, paveTop, cols, 1, Color(hex: 0x5E6670))
        // Paving slabs.
        for r in stride(from: paveTop + 7, to: kerbRow - 1, by: 7) { px(0, r, cols, 1, Color(hex: 0x67707A)) }
        for r in stride(from: paveTop, to: kerbRow - 1, by: 7) {
            let shift = (r / 7) % 2 == 0 ? 0 : 7
            for c in stride(from: shift, to: cols, by: 14) { px(c, r + 1, 1, 6, Color(hex: 0x67707A)) }
        }
        px(0, kerbRow - 1, cols, 1, Color(hex: 0x9198A0))
        px(0, kerbRow, cols, rows - kerbRow, Color(hex: 0x3E414A))
        px(0, kerbRow, cols, 1, Color(hex: 0x30323A))
    }

    /// A lamp at each end of the street, lit.
    private static func lamps(_ surface: PixelSurface, _ px: (Int, Int, Int, Int, Color) -> Void) {
        let pole = Color(hex: 0x2E3138)
        for x in [8, cols - 9] {
            let top = wallTop - 12
            surface.glow(CGRect(x: (Double(x) - 13) * cell, y: (Double(top) - 12) * cell, width: 27 * cell, height: 27 * cell),
                         Color(hex: 0xFFE9A0).opacity(0.4))
            px(x, top, 1, paveTop + 6 - top, pole)
            px(x - 1, top - 1, 3, 1, pole)
            px(x - 1, top, 3, 1, Color(hex: 0xFFE9A0))
            px(x - 1, paveTop + 6, 3, 1, pole)
        }
    }

    /// A chunky arrow painted on the road, from under the app to under Applications.
    private static func roadArrow(_ px: (Int, Int, Int, Int, Color) -> Void) {
        let paint = Color(hex: 0xF4F1E8), worn = Color(hex: 0xC9C6BE)
        let y = kerbRow + 9
        let from = Int(appIcon.x / cell) - 6, to = Int(applications.x / cell) + 2
        // The shaft, in road-marking dashes.
        var x = from
        while x < to - 14 {
            px(x, y, 6, 2, paint)
            px(x, y + 2, 6, 1, worn)
            x += 9
        }
        // The head: a stepped triangle, two columns to a step.
        for step in 0..<6 {
            let column = to - 11 + step * 2
            px(column, y - 5 + step, 2, 12 - step * 2, paint)
            px(column, y + 7 - step, 2, 1, worn)
        }
    }

    /// Him in the middle of the pavement, looking and reaching towards Applications.
    private static func crab(_ surface: PixelSurface) {
        var crab = PixelCrab(t: 0.4, mood: .idle, frozen: true)
        crab.outlined = true
        crab.facing = 1
        crab.reach = 1
        let crabCell = 5.0
        let width = Double(PixelCrab.cols) * crabCell, height = Double(PixelCrab.rows) * crabCell
        crab.draw(on: surface, cell: crabCell, origin: CGPoint(x: (size.width - width) / 2, y: Double(kerbRow) * cell - height - 6))
    }

    /// His line, in the street's speech bubble, just above him.
    private static func bubble(_ surface: PixelSurface) {
        let ink = Color(hex: 0x24252B), paper = Color(hex: 0xFFF8E7)
        let textSize: CGFloat = 12, padding = 9.0
        let text = surface.measure(line, size: textSize, maxWidth: 300)
        let w = text.width + padding * 2, h = text.height + padding * 2
        let rect = CGRect(x: ((size.width - w) / 2).rounded(), y: 120, width: w.rounded(.up), height: h.rounded(.up))
        let border = cell / 2
        surface.fill(rect.insetBy(dx: border, dy: -border), ink); surface.fill(rect.insetBy(dx: -border, dy: border), ink)
        surface.fill(rect.insetBy(dx: border, dy: 0), paper); surface.fill(rect.insetBy(dx: 0, dy: border), paper)
        // The tail, pointing down at him.
        let tailX = (size.width / 2 - cell).rounded()
        surface.fill(CGRect(x: tailX - border, y: rect.maxY, width: cell * 2 + border * 2, height: cell), ink)
        surface.fill(CGRect(x: tailX, y: rect.maxY - border, width: cell * 2, height: cell), paper)
        surface.fill(CGRect(x: tailX + cell / 2 - border, y: rect.maxY + cell, width: cell + border * 2, height: cell), ink)
        surface.fill(CGRect(x: tailX + cell / 2, y: rect.maxY + cell - border, width: cell, height: cell), paper)
        surface.text(line, size: textSize, color: ink,
                     in: CGRect(x: rect.minX + padding, y: rect.minY + padding, width: text.width + 1, height: text.height + 1))
    }

    /// For checking the layout without mounting a disk image: the background with stand-ins for
    /// Finder's icons and labels where settings.py puts them, in Finder's light and dark label colours.
    static func preview(to url: URL) {
        guard let image = render(scale: 2) else { return }
        let ns = NSImage(cgImage: image, size: size)
        func pane(dark: Bool) -> some View {
            ZStack(alignment: .topLeading) {
                Image(nsImage: ns).resizable().frame(width: size.width, height: size.height)
                ForEach([("Bin Man.app", appIcon, true), ("Applications", applications, false)], id: \.0) { name, centre, isApp in
                    VStack(spacing: 4) {
                        Group {
                            if isApp {
                                Image(nsImage: CrabIcon.dock).resizable()
                            } else {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: "/Applications")).resizable()
                            }
                        }
                        .frame(width: 128, height: 128)
                        Text(name).font(.system(size: 13)).foregroundStyle(dark ? .white : .black)
                    }
                    .position(x: centre.x, y: centre.y + 10)
                }
            }
            .frame(width: size.width, height: 400, alignment: .top)
            .clipped()
        }
        Snapshot.write(VStack(spacing: 12) { pane(dark: false); pane(dark: true) }.padding(12).background(Color.gray), to: url)
    }
}
