import Foundation

/// Lost property: things he's found on the round and can wear, hung on pegs by the shelf. Some he
/// earned (a few trophies are wearable), one turns up by itself at Christmas, and some came in a
/// box left on the kerb. Everything here is pure: what's on the pegs, what's on his head, and why.
///
/// Nothing is ever locked behind a payment. A box is in the app, drawn and wearable by anyone;
/// next to it, only when there's somewhere for the money to go (`HonestyBox.url`), an honesty box.
public enum KitSlot: String, Codable, Sendable, CaseIterable {
    case hat
    // `.vest` can follow: his hi-vis in other colours.
}

/// One thing he can wear.
public struct Kit: Identifiable, Sendable, Hashable {
    public enum Source: Sendable, Hashable {
        /// His, once the trophy's on the shelf. Free, always.
        case earned(Trophy)
        /// Turns up by itself for the occasion, and goes again after.
        case seasonal(Almanac.Occasion)
        /// Came in a box left on the kerb (`KitBox.id`). Anyone can wear it.
        case box(String)
    }

    /// Stable: it's what's saved when he's wearing it.
    public let id: String
    public let name: String
    /// His one line about it.
    public let line: String
    public let slot: KitSlot
    public let source: Source

    public init(id: String, name: String, line: String, slot: KitSlot = .hat, source: Source) {
        self.id = id
        self.name = name
        self.line = line
        self.slot = slot
        self.source = source
    }

    /// The trophy it comes with, if it's earned.
    public var trophy: Trophy? {
        if case .earned(let t) = source { t } else { nil }
    }
}

/// A small themed set left on the kerb: how the character is sold (see `HonestyBox`).
public struct KitBox: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let line: String
    public let items: [Kit]
}

/// What he's been asked to wear.
public enum Wearing: Sendable, Hashable, Codable {
    /// Up to him: the Santa hat at Christmas, nothing otherwise. Everyone starts here.
    case whateverHeLikes
    /// Bare-headed, Christmas or not.
    case nothing
    /// That, while it's his to wear (otherwise, whatever he likes).
    case kit(String)

    // Saved as one plain string: "whatever", "nothing", or the kit's id.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "whatever": self = .whateverHeLikes
        case "nothing": self = .nothing
        default: self = .kit(raw)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .whateverHeLikes: try c.encode("whatever")
        case .nothing: try c.encode("nothing")
        case .kit(let id): try c.encode(id)
        }
    }
}

public enum LostProperty {
    public static let santa = Kit(id: "santa", name: "Santa hat",
                                  line: "Turns up every year by itself. I don't ask where from.",
                                  source: .seasonal(.christmas))
    public static let cone = Kit(id: "cone", name: "Traffic cone",
                                 line: "Every crab looks taller in a cone. It's a known fact.",
                                 source: .earned(.oneGig))
    public static let hardHat = Kit(id: "hardHat", name: "Hard hat",
                                    line: "Site rules. Hard hats past this point, eye stalks included.",
                                    source: .earned(.rubble))
    public static let binLid = Kit(id: "binLid", name: "Brass bin lid",
                                   line: "Balanced on one eye. Don't make me nod.",
                                   source: .earned(.tenGigs))
    public static let duck = Kit(id: "duck", name: "Rubber duck",
                                 line: "He rides up top and keeps an eye out. Hands-off, ducks.",
                                 source: .earned(.clearOut))

    public static let seasideID = "seaside"
    public static let starfish = Kit(id: "starfish", name: "Starfish",
                                     line: "Off the beach at low tide. Seems happy enough up there.",
                                     source: .box(seasideID))
    public static let bucket = Kit(id: "bucket", name: "Castle bucket",
                                   line: "The castle kind. Upside down it's a hat. Still a bit of sand in it.",
                                   source: .box(seasideID))
    public static let tricorn = Kit(id: "tricorn", name: "Pirate hat",
                                    line: "From the shop on the pier. Arr. That's all the pirate I know.",
                                    source: .box(seasideID))

    public static let seaside = KitBox(id: seasideID, name: "A box from the seaside",
                                       line: "Left on the kerb outside a guest house in August. Smells of suncream.",
                                       items: [bucket, starfish, tricorn])

    public static let boxes: [KitBox] = [seaside]

    /// Everything, in peg order: the seasonal one, the earned ones, then each box.
    public static let all: [Kit] = [santa, cone, hardHat, binLid, duck] + boxes.flatMap(\.items)

    public static func kit(_ id: String) -> Kit? { all.first { $0.id == id } }

    /// Whether it's on its peg for him to wear today.
    public static func isAvailable(_ kit: Kit, earned: (Trophy) -> Bool, almanac: Almanac) -> Bool {
        switch kit.source {
        case .earned(let trophy): earned(trophy)
        case .seasonal(let occasion): almanac.occasion == occasion
        case .box: true
        }
    }

    /// What's on his head. A choice that isn't his to wear today (an earned thing whose trophy
    /// has gone with the history, the Santa hat after Christmas) falls back to whatever he likes,
    /// and the choice is kept for when it is.
    public static func onHead(_ wearing: Wearing, earned: (Trophy) -> Bool, almanac: Almanac) -> Kit? {
        switch wearing {
        case .nothing:
            return nil
        case .kit(let id):
            if let kit = kit(id), isAvailable(kit, earned: earned, almanac: almanac) { return kit }
            return onHead(.whateverHeLikes, earned: earned, almanac: almanac)
        case .whateverHeLikes:
            return almanac.isChristmas ? santa : nil
        }
    }

    /// Clicking a peg: on if it isn't on him, off if it is (bare-headed, even at Christmas).
    public static func choosing(_ kit: Kit, wearing: Wearing, earned: (Trophy) -> Bool, almanac: Almanac) -> Wearing {
        onHead(wearing, earned: earned, almanac: almanac) == kit ? .nothing : .kit(kit.id)
    }

    /// The wearable thing that comes with a trophy, for "He can wear that."
    public static func kit(for trophy: Trophy) -> Kit? {
        all.first { $0.trophy == trophy }
    }
}

/// The honesty box beside a box of kit: "Put something in if you like it." It's a link that opens
/// in the browser, and nothing else: nothing is locked, checked or sent. With a nil `url` there's
/// no box, no "Paid up", no link, anywhere.
public enum HonestyBox {
    public static let url: URL? = URL(string: "https://ko-fi.com/stevemckinnon")

    public struct Offer: Sendable, Equatable {
        public let url: URL
        public let paidUp: Bool
        public let prompt: String
        public let button: String
        public let thanks: String
    }

    /// What goes beside `box`, or nil for nothing at all.
    public static func offer(for box: KitBox, url: URL? = HonestyBox.url, paidUp: Set<String>) -> Offer? {
        guard let url else { return nil }
        return Offer(url: url, paidUp: paidUp.contains(box.id),
                     prompt: "Honesty box. Put something in if you like it.",
                     button: "Put something in…",
                     thanks: "Paid up. Ta very much.")
    }
}

/// How each hat is drawn on him: a few rows of pixels sitting on top of an eye stalk, in two
/// sizes. Tall pictures of him have four rows of room above the eye (the props' rows); small ones
/// (the menu bar, 24 × 16, no headroom) have three. Every hat has both.
///
/// Characters: `.` nothing; `r`/`R` red and its shade; `w`/`W` white and grey; `~` the brim (white
/// when he's outlined, grey otherwise, so it doesn't run into the white of his eye); `p`/`P` a
/// bobble (white, grey) that flops as he moves; `o`/`O` orange and its shade; `y`/`Y` yellow and
/// its shade; `b` brass; `k` black; `u` blue; `l` a highlight.
public struct HatSprite: Sendable, Equatable {
    public enum Size: Sendable, CaseIterable { case tall, small }
    /// Top row first. The bottom row sits just above the eye.
    public let rows: [String]
    /// The first column, counted from the eye's left edge.
    public let dx: Int

    public init(_ dx: Int, _ rows: [String]) {
        self.dx = dx
        self.rows = rows
    }

    public var width: Int { rows.map(\.count).max() ?? 0 }
    public static let rowsAvailable: [Size: Int] = [.tall: 4, .small: 3]
    public static let palette = Set(".rRwW~pPoOyYbkul")
}

public enum HatArt {
    public static func sprite(_ id: String, _ size: HatSprite.Size) -> HatSprite? {
        switch (id, size) {
        case ("santa", .tall): HatSprite(-1, [
            "..rrrr..",
            ".rrrrrpp",
            "Rrrr..PP",
            "~~~~~..."])
        case ("santa", .small): HatSprite(-1, [
            ".rrrrww",
            "rrrr.WW",
            "~~~~~.."])
        case ("cone", .tall): HatSprite(-1, [
            "..o..",
            ".www.",
            ".ooO.",
            "ooooO"])
        case ("cone", .small): HatSprite(-1, [
            "..o..",
            ".www.",
            "ooooO"])
        case ("hardHat", .tall): HatSprite(-2, [
            ".......",
            "..yyy..",
            ".ylyyY.",
            "YYYYYYY"])
        case ("hardHat", .small): HatSprite(-2, [
            "..yyy..",
            ".ylyyY.",
            "YYYYYYY"])
        case ("binLid", .tall): HatSprite(-3, [
            ".........",
            "..bbbbb..",
            ".blbkkbbY",
            "..YYYYYY."])
        case ("binLid", .small): HatSprite(-3, [
            "..bbbbb..",
            ".blbkkbbY",
            "..YYYYYY."])
        case ("duck", .tall): HatSprite(-1, [
            "...yy.",
            "...yko",
            "y.yyy.",
            "yyyyY."])
        case ("duck", .small): HatSprite(-1, [
            "...yko",
            "yyyyy.",
            ".yyY.."])
        case ("bucket", .tall): HatSprite(-2, [
            ".u.u.u.",
            ".uuuuu.",
            ".uukuu.",
            "uuukuuu"])
        case ("bucket", .small): HatSprite(-2, [
            ".u.u.u.",
            ".uukuu.",
            "uuukuuu"])
        case ("starfish", .tall): HatSprite(-1, [
            "..o..",
            "ooOoo",
            ".oOo.",
            "o...o"])
        case ("starfish", .small): HatSprite(-1, [
            "..o..",
            "ooOoo",
            ".o.o."])
        case ("tricorn", .tall): HatSprite(-3, [
            "...kkk...",
            "y.kkwkk.y",
            "ykkkkkkky",
            ".yyyyyyy."])
        case ("tricorn", .small): HatSprite(-3, [
            "y.kkwkk.y",
            "ykkkkkkky",
            ".yyyyyyy."])
        default: nil
        }
    }
}
