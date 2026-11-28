import BinManCore
import SwiftUI

/// Each trophy as a little pixel object, 12 × 12, drawn block by block like the rest of the art.
/// Locked ones are drawn as a flat silhouette.
enum TrophySprite {
    static let size = 12

    static let palette: [Character: UInt32] = [
        "k": 0x1C171A, "w": 0xF4F4F0, "g": 0x9AA0A8, "G": 0x5C616B,
        "y": 0xF2C14E, "Y": 0xB8862B, "l": 0xFFE58A,
        "o": 0xF08A24, "O": 0xB85E14, "r": 0xD9483B, "R": 0x99302A,
        "b": 0x3A6FD8, "B": 0xA9DDF2, "e": 0x3BA55C, "E": 0x2E7A3F,
        "c": 0x8A5A2E, "t": 0xEFE3C2, "p": 0xF07A9A,
        "s": 0xE8B48C, "S": 0xB98560, "v": 0xCDED33,
    ]

    static func rows(_ trophy: Trophy) -> [String] {
        switch trophy {
        case .firstHaul: [
            "....rrrr....",
            "..rrRrrRrr..",
            ".rRrrrrrrRr.",
            ".rrrrwwrrrr.",
            "rRrrrwwrrrRr",
            "rrrwwwwwwrrr",
            "rRrrwwwwrrRr",
            ".rrrwrrwrrr.",
            ".rRrrrrrrRr.",
            "..rrRrrRrr..",
            "....rrrr....",
            "............"]
        case .oneGig: [
            ".....oo.....",
            ".....oo.....",
            "....owwo....",
            "....owwo....",
            "...ooooOo...",
            "...ooooOo...",
            "..owwwwwwo..",
            "..owwwwwwo..",
            ".oooooooOoo.",
            ".oooooooOoo.",
            "GGGGGGGGGGGG",
            "GGGGGGGGGGGG"]
        case .tenGigs: [
            "....yyyy....",
            "..yyllllyy..",
            ".yllyyyylly.",
            ".ylyyYYyyly.",
            "ylyyYkkYyyly",
            "ylyyYkkYyyly",
            "ylyyyYYyyyYy",
            ".ylyyyyyyYy.",
            ".yYlyyyyYYy.",
            "..yyYYYYyy..",
            "....yyyy....",
            "............"]
        case .fiftyGigs: [
            "..llllllll..",
            ".yyyyyyyyyy.",
            "yyyyyYYyyyyy",
            ".ylyyyyyyyY.",
            ".ylyyyyyyyY.",
            ".yYYYYYYYYY.",
            ".ylyyyyyyyY.",
            ".ylyyyyyyyY.",
            "..yyyyyyyY..",
            "..yyyyyyyY..",
            "..kk....kk..",
            "..kk....kk.."]
        case .hundredGigs: [
            ".y........y.",
            "yly......yly",
            ".y..l..l..y.",
            ".y..k..k..y.",
            ".yyyyyyyyyy.",
            "..yllyyyyy..",
            "..yyyyyyYy..",
            "..y.y..y.y..",
            ".gggggggggg.",
            ".gwwwwwwwwg.",
            ".gggggggggg.",
            "GGGGGGGGGGGG"]
        case .whopper: [
            "...kkkkkk...",
            ".kkGGGGGGkk.",
            ".kGkkkkkkGk.",
            "kGkk....kkGk",
            "kGk......kGk",
            "kGk......kGk",
            "kGk......kGk",
            "kGkk....kkGk",
            ".kGkkkkkkGk.",
            ".kkGGGGGGkk.",
            "...kkkkkk...",
            "............"]
        case .clearOut: [
            "............",
            "....yyy.....",
            "...yyyyy....",
            "...yykyyoo..",
            "...yyyyyoo..",
            "....yyy.....",
            ".y.yyyyyy...",
            ".yyyyyyyyy..",
            ".yyyylllyy..",
            "..yyyyyyyy..",
            "...YYYYYY...",
            "............"]
        case .rubble: [
            "............",
            "............",
            "....yyyy....",
            "...yyllyy...",
            "..yyyllyyy..",
            "..yyylyyyy..",
            ".yyyyyyyyyy.",
            ".yyyyyyyyyy.",
            "YYYYYYYYYYYY",
            ".YYYYYYYYYY.",
            "............",
            "............"]
        case .firstBinDay: [
            ".rr......rr.",
            "rrr.kkkk.rrr",
            ".rkkwwwwkkr.",
            ".kwwwkwwwwk.",
            "kwwwwkwwwwwk",
            "kwwwwkkkwwwk",
            "kwwwwwwwwwwk",
            ".kwwwwwwwwk.",
            ".kkwwwwwwkk.",
            "...kkkkkk...",
            "..k......k..",
            "............"]
        case .streak: [
            "...bbbbbb...",
            "..bBBBBBBb..",
            ".bBByyyyBBb.",
            ".bByyllyyBb.",
            ".bBylyyyyBb.",
            ".bByyyyyyBb.",
            ".bBByyyyBBb.",
            "..bBBBBBBb..",
            "...bbbbbb...",
            "...bb..bb...",
            "..bb....bb..",
            "..b......b.."]
        case .nightShift: [
            "............",
            "..........ll",
            "........llll",
            ".GGGGGGGyll.",
            "GggggggGyyl.",
            "GgGgggggyyl.",
            "GggggggGyyl.",
            ".GGGGGGGyll.",
            "........llll",
            "..........ll",
            "............",
            "............"]
        case .skipTipper: [
            "............",
            "............",
            "............",
            "oooooooooooo",
            ".oooooooooo.",
            ".oOoooooooO.",
            ".oooooooooo.",
            "..oooooooo..",
            "..OOOOOOOO..",
            "..k......k..",
            "............",
            "............"]
        case .treasure: [
            "........cc..",
            ".......BBB..",
            "......BBB...",
            ".....BtttB..",
            "....BtttB...",
            "...BtttB....",
            "..BtttB.....",
            ".BttB.......",
            ".BBB........",
            "............",
            "BBBBBBBBBBBB",
            "............"]
        case .screwdriver: [
            "..........kk",
            ".........kgk",
            "........kgk.",
            ".......kgk..",
            "......kgk...",
            ".....kgk....",
            "....kRRk....",
            "...krrRk....",
            "..krrRk.....",
            ".krrRk......",
            ".kRRk.......",
            "..kk........"]
        case .removalVan: [
            "............",
            "kkkkkkkk....",
            "kwwwwwwk....",
            "kwbbbbwkkkk.",
            "kwwwwwwkBBkk",
            "kwwwwwwkBBBk",
            "kwwwwwwkkkkk",
            "kwwwwwwkwwwk",
            "kkkkkkkkkkkk",
            "..kGk...kGk.",
            "..kgk...kgk.",
            "............"]
        case .binRunner: [
            "............",
            "............",
            "...kkk......",
            "..kbbbk.....",
            "..kbwbbk....",
            "..kbbwbbkk..",
            ".kbbbbbbbbk.",
            ".kvvvvvvvvbk",
            "kwwwwwwwwwwk",
            "kGgGgGgGgGgk",
            ".kkkkkkkkkk.",
            "............"]
        case .faceplant: [
            "........SS..",
            ".......SssS.",
            "......SsssS.",
            ".....SsssS..",
            "....StttS...",
            "...SttttS...",
            "..StttS.....",
            ".SsssS......",
            ".SsssS......",
            "..SSS.......",
            "............",
            "............"]
        }
    }

    /// Draws a trophy with its top-left at `origin`, `cell` points per pixel.
    static func draw(_ trophy: Trophy, locked: Bool, in ctx: GraphicsContext, origin: CGPoint, cell: Double) {
        let crisp = FillStyle(antialiased: false)
        let shadow = Color(red: 0.24, green: 0.22, blue: 0.24)
        for (y, row) in rows(trophy).enumerated() {
            for (x, ch) in row.enumerated() where ch != "." {
                guard let hex = palette[ch] else { continue }
                let rect = CGRect(x: origin.x + Double(x) * cell, y: origin.y + Double(y) * cell, width: cell, height: cell)
                ctx.fill(Path(rect), with: .color(locked ? shadow : Color(hex: hex)), style: crisp)
            }
        }
    }
}

/// One trophy, sized to fit.
struct TrophyView: View {
    let trophy: Trophy
    var locked = false

    var body: some View {
        Canvas { ctx, size in
            let cell = floor(min(size.width, size.height) / Double(TrophySprite.size))
            let side = cell * Double(TrophySprite.size)
            TrophySprite.draw(trophy, locked: locked, in: ctx,
                              origin: CGPoint(x: ((size.width - side) / 2).rounded(), y: ((size.height - side) / 2).rounded()), cell: cell)
        }
        .accessibilityLabel(locked ? "Locked trophy" : trophy.name)
    }
}
