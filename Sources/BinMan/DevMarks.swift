import SwiftUI

/// What sets the development build's icon apart from the released one (`CrabIcon.devDock`,
/// `CrabIcon.devSmall`), drawn on the same square grid as the crab so it looks like part of him.
enum DevMarks {
    static let yellow = Color(red: 1.0, green: 0.80, blue: 0.10)
    static let ink = Color(red: 0.10, green: 0.09, blue: 0.11)

    /// Five rows high, like the game's score (`PixelFont`), a little wider so the V can't be a U.
    private static let letters: [[String]] = [
        ["XXX.", "X..X", "X..X", "X..X", "XXX."],        // D
        ["XXXX", "X...", "XXX.", "X...", "XXXX"],        // E
        ["X...X", "X...X", ".X.X.", ".X.X.", "..X.."],   // V
    ]

    /// A band of diagonal yellow-and-black stripes, in steps of whole cells: roadworks.
    static func hazard(height: Double, cell: Double) -> some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ink))
            let rows = Int((size.height / cell).rounded(.up))
            let cols = Int((size.width / cell).rounded(.up))
            for row in 0..<rows {
                for col in 0..<cols where ((col + row) / 2) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: Double(col) * cell, y: Double(row) * cell, width: cell, height: cell)),
                             with: .color(yellow))
                }
            }
        }
        .frame(height: height)
    }

    /// A yellow sign with DEV on it in black pixel letters, one cell of yellow round the letters.
    static func sign(cell: Double) -> some View {
        let widths = letters.map { $0[0].count }
        let cols = widths.reduce(0, +) + (letters.count - 1) + 2
        let rows = 5 + 2
        return Canvas { ctx, _ in
            ctx.fill(Path(CGRect(x: 0, y: 0, width: Double(cols) * cell, height: Double(rows) * cell)), with: .color(yellow))
            var x = 1
            for (i, glyph) in letters.enumerated() {
                for (r, line) in glyph.enumerated() {
                    for (c, bit) in line.enumerated() where bit == "X" {
                        ctx.fill(Path(CGRect(x: Double(x + c) * cell, y: Double(1 + r) * cell, width: cell, height: cell)),
                                 with: .color(ink))
                    }
                }
                x += widths[i] + 1
            }
        }
        .frame(width: Double(cols) * cell, height: Double(rows) * cell)
        // A darker edge underneath, as the crab has his shadow.
        .background(alignment: .bottom) { Rectangle().fill(ink.opacity(0.55)).frame(height: cell * 0.5).offset(y: cell * 0.5) }
    }
}
