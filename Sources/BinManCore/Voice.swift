import Foundation

/// The moment he's speaking in: the time, the day, the season, and what he knows about you.
/// Lines that care about context take one; the defaults are "right now, nothing special".
public struct Moment: Sendable {
    public var date: Date
    public var calendar: Calendar
    /// Never opened before.
    public var firstVisit: Bool
    /// Days since the window was last opened, when known.
    public var daysAway: Int?
    /// Bin day is today / tomorrow (only when bin day is on).
    public var binDayToday: Bool
    public var binDayTomorrow: Bool
    /// Today is the anniversary of the first launch: how many years. Nil any other day.
    public var anniversaryYears: Int?
    /// The street's almanac, when the app has one (it knows about the "Dress up" setting).
    private var known: Almanac?

    public init(date: Date = Date(), calendar: Calendar = .current, firstVisit: Bool = false, daysAway: Int? = nil,
                binDayToday: Bool = false, binDayTomorrow: Bool = false, anniversaryYears: Int? = nil,
                almanac: Almanac? = nil) {
        self.date = date
        self.calendar = calendar
        self.firstVisit = firstVisit
        self.daysAway = daysAway
        self.binDayToday = binDayToday
        self.binDayTomorrow = binDayTomorrow
        self.anniversaryYears = anniversaryYears
        known = almanac
    }

    /// Whole years since `first`, when today is its anniversary (and at least a year has passed).
    public static func anniversary(of first: Date?, on date: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let first else { return nil }
        let a = calendar.dateComponents([.month, .day], from: first)
        let b = calendar.dateComponents([.month, .day], from: date)
        guard a.month == b.month, a.day == b.day else { return nil }
        let years = calendar.dateComponents([.year], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: date)).year ?? 0
        return years >= 1 ? years : nil
    }

    public var hour: Int { calendar.component(.hour, from: date) }
    /// 1 = Sunday … 7 = Saturday.
    public var weekday: Int { calendar.component(.weekday, from: date) }
    public var almanac: Almanac { known ?? Almanac(date: date, calendar: calendar) }
    public var isFridayAfternoon: Bool { weekday == 6 && (13..<18).contains(hour) }
    public var isMondayMorning: Bool { weekday == 2 && (5..<12).contains(hour) }
    public var isWeekend: Bool { weekday == 1 || weekday == 7 }
    /// Properly late: past one in the morning, before five.
    public var isSmallHours: Bool { (1..<5).contains(hour) }
}

/// How the Bin Man talks: a hermit-crab bin man who's worked the ~/Library round for twenty
/// years. Warm, dry, proud of the job. Plain answer first, joke second, at most one pun.
/// Everything he says lives here, each with variants so he doesn't repeat himself
/// (`LineMemory` stops the same line coming up twice running).
///
/// Running gags: his twenty years on the round, his opinion of DerivedData (builder's rubble that
/// grows back), and his rivalry with the seagulls.
public enum Voice {
    /// Longest line that fits the street's speech bubble comfortably (three lines).
    public static let bubbleLimit = 112
    /// Longest notification body worth sending.
    public static let noteLimit = 170

    // MARK: Hello

    public static func greeting(_ m: Moment = Moment()) -> String {
        if m.firstVisit {
            return say(["Evening. New on my round, are you? Lovely.",
                        "Hello! Haven't done this street before. Let's have a look.",
                        "New street! I'll learn where everything is. Won't take long."])
        }
        if let years = m.anniversaryYears {
            return years == 1
                ? say(["A year today since I started on your round. Happy anniversary to us!",
                       "One year on your round today. I'd bake a cake, but I know where it'd end up.",
                       "Happy anniversary! A year of your bins. Best year of my twenty."])
                : say(["\(years) years on your round today. Happy anniversary!",
                       "Anniversary! \(years) years of your bins. Still my favourite street.",
                       "\(years) years today. I've grown attached to these bins. Don't tell them."])
        }
        if m.almanac.christmasDay == .day { return say(Christmas.day) }
        if let away = m.daysAway, away >= 90 {
            return say(["Three months, near enough! I'd started forwarding your crumbs.",
                        "There you are. I was about to put up posters.",
                        "Months! The cat's been doing my round. Badly."])
        }
        if let away = m.daysAway, away >= 30 {
            return say(["Blimey, a stranger. Thought you'd moved house.",
                        "Long time no see. The seagulls have been running the place.",
                        "You're back! Bins have missed you. Well, I have.",
                        "A month away! Let's see what grew while you were gone."])
        }
        if let away = m.daysAway, away >= 7 {
            return say(["Back again! Let's see what piled up while you were out.",
                        "Hello stranger. A week's worth of rubbish, I'd bet.",
                        "There you are. Kerb's been quiet without you.",
                        "A week off? Lovely. The caches didn't take one."])
        }
        if m.binDayToday {
            return say(["Bin day! Best day of the week. Anything going out?",
                        "It's bin day. I've had my porridge. Let's go.",
                        "Bin day, and I'm in the vest already.",
                        "Bin day. Lorry's warmed up. Anything for it?"])
        }
        if m.binDayTomorrow, m.hour >= 15 {
            return say(["Bin day tomorrow. Anything to put out tonight?",
                        "Lorry's due tomorrow. Last call for the kerb.",
                        "Bin day eve. My favourite. Anything for the lorry?"])
        }
        if let occasion = occasionGreeting(m) { return occasion }
        return everydayGreeting(m)
    }

    private static func everydayGreeting(_ m: Moment) -> String {
        if m.isSmallHours {
            return say(["Small hours. Even the seagulls have gone to bed.",
                        "Night shift. Just us and the foxes.",
                        "It's the middle of the night. I'll whisper.",
                        "Up late? Me too. Occupational hazard.",
                        "Gone one in the morning. The bins are asleep. Mostly."])
        }
        if m.isFridayAfternoon {
            return say(["Friday afternoon. Quick tidy, then the weekend?",
                        "Friday, is it? Light rummage, early finish.",
                        "Nearly the weekend. Let's not start anything big. Unless it's rubbish."])
        }
        if m.isMondayMorning {
            return say(["Monday. Right. Gloves on, let's get it over with.",
                        "Morning. Mondays are for bins, everyone knows that.",
                        "Monday morning. The weekend's rubbish is waiting. It always is.",
                        "Monday. Twice the rubbish, half the enthusiasm. Let's go."])
        }
        let weather = weatherRemark(m.almanac.weather)
        switch m.hour {
        case 5..<12:
            return say(["Morning! Bins out? Let's have a rummage.",
                        "Morning. Kettle's on, gloves are on.",
             "Morning. First bin of the day is always the best.", "Morning! Clipboard's ready. Let's see the damage.",
                        "Early start. That's how we did it in my day. Still is my day.",
                        m.isWeekend ? "Weekend shift, is it? Double time for me, then." : "Morning. Seagulls are up already. Let's beat them to it.",
                        seasonMorning(m.almanac.season)] + weather)
        case 12..<18:
            return say(["Afternoon. Kettle's on, let's see what's piled up.",
                        "Afternoon. Lovely day for a rummage.",
                        "Afternoon! Twenty years and I still like this bit.",
             "Afternoon. Lunch is done, gloves are on.", "Afternoon. Quiet street. Perfect for a rummage.",
                        seasonAfternoon(m.almanac.season)] + weather)
        case 18..<23:
            return say(["Evening shift, is it? Right then, gloves on.",
                        "Evening. Streetlights are on, so am I.",
                        "Evening. Quiet round, this time of night.",
                        "Evening. Tea's in the oven, but go on, quick look.",
             "Evening. The cat's out on the wall. Must be round time.", "Evening round. My favourite. Fewer seagulls."])
        default:
            return say(["Bit late for a round, innit? Go on then.",
                        "Burning the midnight oil? I'll get my torch.",
                        "Late one. I'll keep the lids quiet.",
             "Gone eleven. One quick look, then bed. For both of us."])
        }
    }

    /// The street's weather, said out loud (only by day; the street shows it too).
    private static func weatherRemark(_ w: Almanac.Weather) -> [String] {
        switch w {
        case .rain: ["Raining. Lids on tight, bags double-knotted. Let's crack on.",
                     "Wet one. The bins don't mind. I mind a bit."]
        case .snow: ["Snow on the lids. Lorry's on chains. We'll manage.",
                     "Snowing! Bins in little white hats. Lovely."]
        case .frost: ["Frosty. Mind the pavement, I've gone over twice already."]
        case .leaves: ["Leaves in every bin. Not my rubbish, but I'll take it."]
        case .blossom: ["Blossom everywhere. Pretty, until it's in the bins."]
        case .clear: []
        }
    }

    private static func occasionGreeting(_ m: Moment) -> String? {
        switch m.almanac.occasion {
        case .christmas?:
            // A day with lines of its own gets them about half the time; the rest of the window, a third.
            let special = Christmas.greetings(for: m.almanac.christmasDay)
            let pool = special.isEmpty ? Christmas.greetings : special
            Lines.capture?.add("greeting", pool)
            return LineMemory.shared.chance(special.isEmpty ? 1.0 / 3 : 0.5) ? LineMemory.shared.pick("greeting", pool) : nil
        case .newYear?:
            return say(["Happy new year! Fresh start. Fresh bins.",
                        "New year, same round. Twenty-one years now. Or is it twenty?"])
        case .halloween?:
            return say(["Pumpkins out. Scariest thing on this street is the Downloads folder.",
                        "Spooky season. I've seen what's in your Library. Very spooky."])
        case .bonfireNight?:
            return say(["Bonfire night. Nothing goes on the fire, mind. Everything goes in the Trash.",
                        "Remember, remember… to empty the skip now and then."])
        case .valentines?:
            return say(["Valentine's. Brought you something: a clear kerb. You're welcome.",
                        "Happy Valentine's. Roses are red, caches are crumbs."])
        case .easter?:
            return say(["Happy Easter. I found an egg behind a bin. Not touching it.",
                        "Easter round. Chocolate wrappers, mostly."])
        case .midsummer?:
            return say(["Longest day of the year. Longest round, too, if you let me.",
                        "Midsummer! Bunting's up. The seagulls nicked a bit."])
        case nil:
            return nil
        }
    }

    /// The Christmas lines (29 November to 27 December), kept together. None of them carries a
    /// number, a warning or a question that matters: those lines are the same all year.
    enum Christmas {
        static let greetings = ["Fairy lights are up. Boxing Day's my busiest day, you know.",
                                "Christmas round. Wrapping paper season. Brace yourself.",
                                "Season's greetings! Mind the tinsel, it gets everywhere.",
                                "Hat's council issue. The bobble's my own.",
                                "Tree's up, I see. I'll be back for the box.",
                                "Twenty years of sprouts in bins. Nobody's ever finished a bag.",
                                "Wrapping paper tip: scrunch it. If it stays scrunched, it recycles.",
                                "Bin day moves about at Christmas. Mine stays where you put it."]
        static let day = ["Merry Christmas! I got socks. Three pairs. Somebody counted.",
                          "Merry Christmas. Kettle's on, hat's on. The lids can wait.",
                          "Merry Christmas! Nothing here that won't keep till tomorrow."]
        static func greetings(for day: Almanac.ChristmasDay?) -> [String] {
            switch day {
            case .eve?: ["Christmas Eve. One quick look, then it's mince pies.",
                         "Christmas Eve. If you hear something on the roof, it's not me. I use the road."]
            case .day?: Christmas.day
            case .boxing?: ["Boxing Day. It's mostly boxes, in my experience.",
                            "Boxing Day. Busiest day of my year. Flatten your boxes and we'll get along."]
            case .after?: ["The 27th. Nobody knows what day it is. I only know if it's bin day.",
                           "The 27th. Turkey sandwiches again. No rush on the bins."]
            case nil: []
            }
        }
        static func lid(_ binID: String) -> [String] {
            switch binID {
            case "caches": ["Crumbs. Mince pie ones, by the look. Safe to bin."]
            case "logs": ["Logs. Not the sort for the fire. Safe to bin."]
            case "xcode": ["Builder's rubble (DerivedData). Back every year, like the jumper. Safe to bin."]
            case "packages": ["Package caches. Not that sort of package. They'll download again."]
            case "downloads": ["The porch pile. Could be somebody's present in there. Have a look."]
            default: []
            }
        }
        static let collecting = ["Lorry's coming. She's got the antlers on. Say nothing…"]
        static let putBack = ["Put back where it was. Like a jumper on the 27th, but no receipt.",
                              "All back where it was. Returns desk's open all month."]
        static let asleep = ["Zzz… lovely bit of… sprout…",
                             "Zzz… batteries not included… zzz…",
                             "Zzz… who wrapped this… zzz…"]
        static let poke = ["Careful. The hat's only balanced.",
                           "That's not a cracker, that's my claw.",
                           "Dead batteries? Not in the bins, please. They've a box of their own at the shops."]
        static let empty = ["Empty. Not so much as a sprout.",
                            "Nothing in here. Not even a bit of sticky tape."]
        static let kerb = ["Kerb's clear. Tick something and I'll carry it out. Bow optional.",
                           "Nothing out. The tree stays till you say, and so does everything else."]
    }

    /// "Dress up for the season" was switched off.
    public static var hatOff: String {
        say(["Right you are. Just the vest, then.", "Decorations down. Back to plain old bins.", "Fair enough. All packed away."])
    }

    private static func seasonal(_ occasion: Almanac.Occasion?, _ lines: [String]) -> [String] {
        occasion == .christmas ? lines : []
    }

    private static func seasonMorning(_ s: Almanac.Season) -> String {
        switch s {
        case .winter: "Morning. Nippy one. Frost on the lids."
        case .spring: "Morning. Blossom's out. Gets in the bins, but I don't mind."
        case .summer: "Morning! Lovely out. Bins'll be ripe by lunchtime."
        case .autumn: "Morning. Leaves everywhere. Not my department, thank goodness."
        }
    }

    private static func seasonAfternoon(_ s: Almanac.Season) -> String {
        switch s {
        case .winter: "Afternoon. Dark by four. Let's be quick."
        case .spring: "Afternoon. Spring clean, is it? I'm in."
        case .summer: "Afternoon. Hot one. Even the bins are sweating."
        case .autumn: "Afternoon. Conkers on the pavement. Not mine, I swear."
        }
    }

    // MARK: Scanning

    public static var scanStart: String {
        say(["Right, gloves on. Lifting lids…",
             "Doing the rounds. Back in a tick.",
             "Scuttling sideways through your Library, as is tradition.",
             "Having a rummage. Mind the smell.",
             "Off I go. Twenty years and I still check every bin.",
             "Lifting lids. If a seagull asks, I was never here.",
             "Torch, gloves, clipboard. Off we go.",
             "Having a look round. Back before the kettle boils.",
             "Lids up. Let's see what you've been hoarding.",
             "Checking every bin. Won't be long.",
             "Right then. Round's started.", "Gloves on, torch on. Here we go.", "Lifting lids. Mind your feet."])
    }

    public static func scanDone(total: Int64, safe: Int64, firstScan: Bool = false, quietStreak: Int = 0) -> String {
        if firstScan {
            if total == 0 { return say(["First look round done. Spotless. Who did you have before me?",
                                        "First round: nothing to report. Suspiciously tidy."]) }
            return say(["First look round done: \(total.bytesString) about. Tick what you want gone.",
                        "First round done. \(total.bytesString) piled up. I've seen worse. Not often.",
                        "First round done: \(total.bytesString) about. Not bad for a first look."])
        }
        if total == 0 || safe == 0 && total < 50_000_000 {
            if quietStreak >= 3 {
                return say(["Spotless again. I'm thinking of taking up knitting.",
                            "Nothing, again. Starting to think you don't need me.",
                            "Clean for weeks now. I'll just polish the bins, then.",
                            "Tidy again. You're making the rest of the street look bad.",
             "Another empty round. The lorry's started sulking."])
            }
            return say(["Spotless. I'm almost out of a job.",
             "Tidy as a new skip. Lovely.", "Nothing to haul. I'll take my tea break early.",
                        "Cleaner than my shell. Nothing worth binning.",
                        "Nothing doing. Lovely and tidy.",
                        "Not a crumb. Have you been doing my job behind my back?"])
        }
        if safe >= 20_000_000_000 {
            return say(["Blimey. \(total.bytesString) about, \(safe.bytesString) of it proper rubbish. Gloves on.",
                        "That's a big one. \(safe.bytesString) safe to bin. I'll need the bigger lorry.",
                        "\(total.bytesString)! Twenty years and that's a personal best. Yours, not mine.",
                        "Payday! \(safe.bytesString) safe to bin, out of \(total.bytesString). The lorry'll need a lie-down."])
        }
        if safe > 5_000_000_000 {
            return say(["Blimey. \(total.bytesString) piled up, and \(safe.bytesString) of it is proper rubbish.",
                        "Found \(total.bytesString). \(safe.bytesString) of it can go without a second look.",
                        "Proper haul, this. \(safe.bytesString) safe to bin, out of \(total.bytesString).",
             "\(total.bytesString) on the street. \(safe.bytesString) of that's crumbs and rubble. Lovely."])
        }
        if safe == 0 {
            return say(["Found \(total.bytesString), but it's all stuff you should eyeball first.",
                        "\(total.bytesString) about, all of it your call. Have a look.",
                        "\(total.bytesString) about, but nothing I'd bin unseen. Have a look first.",
             "\(total.bytesString) about. Personal stuff, mostly. Your call on all of it."])
        }
        if total < 200_000_000 {
            return say(["Light week. \(total.bytesString), mostly crumbs.",
                        "Just \(total.bytesString). Barely worth starting the lorry. I will, mind.",
                        "Only \(total.bytesString). A tidy week. Lovely.",
             "Light one: \(total.bytesString). Mostly crumbs and the odd diary."])
        }
        return say(["\(total.bytesString) on the street. \(safe.bytesString) of it is safe as houses to bin.",
                    "Found \(total.bytesString). \(safe.bytesString) of that I'd bin without a second thought.",
                    "Round done: \(total.bytesString) about, \(safe.bytesString) safe to bin.",
                    "Round done. \(safe.bytesString) of \(total.bytesString) is proper rubbish.",
             "\(total.bytesString) about. \(safe.bytesString) of it I'd happily bin today.", "That's the round: \(safe.bytesString) safe to bin, \(total.bytesString) all told."])
    }

    /// A bin over 5 GB, the first time he sees it this session.
    public static func wince(bin: String, bytes: Int64, isXcode: Bool = false) -> String {
        if isXcode {
            return say(["\(bytes.bytesString) of builder's rubble (DerivedData). It grows back, you know. Like weeds.",
                        "Ooh. \(bytes.bytesString) in Xcode. DerivedData again. Never learns.",
                        "\(bytes.bytesString) of Xcode leftovers. I've had words with DerivedData before.",
                        "\(bytes.bytesString) of DerivedData. Grown back again. Told you it would."])
        }
        return say(["Ooh. \(bytes.bytesString) in \(bin). That's not a bin, that's a skip.",
                    "\(bin): \(bytes.bytesString). I felt that in my claws.",
                    "Crikey. \(bytes.bytesString) in \(bin). Mind your back.",
                    "\(bytes.bytesString) in \(bin). Heaviest lid on the street, that."])
    }

    /// Lifting a lid for the first time this session: his opinion of the bin.
    public static func binOpinion(_ binID: String, _ occasion: Almanac.Occasion? = nil) -> String {
        let festive: [String] = seasonal(occasion, Christmas.lid(binID))
        return switch binID {
        case "caches": say(["Crumbs. Apps drop them, apps make more. Safe to bin.",
                            "Caches. I could do these in my sleep. Have done, once.",
             "Crumbs. Safe as houses. Apps bake fresh ones."], seasonal: festive)
        case "logs": say(["Old diaries. Nobody reads them unless something's broken.",
             "Logs. Every app's diary. Mostly 'all fine, all fine, all fine'.",
                          "Logs. Pages and pages of everything being fine. Bin away."], seasonal: festive)
        case "xcode": say(["Builder's rubble (DerivedData). It'll be back. It's always back.",
                           "Xcode's lot. Rebuilds itself if you bin it. Like weeds, but duller.",
             "Builder's rubble. Safe to bin; Xcode builds it again."], seasonal: festive)
        case "packages": say(["Package caches. They'll download again if anyone needs them.",
                              "Package caches: npm, pip, Homebrew. Spare parts for the spare parts.",
             "Package caches. Copies of copies. They'll fetch them again."], seasonal: festive)
        case AITools.binID: say(["Head office's old radios: Claude Code builds it's done with. Editor crumbs too. Safe to bin.",
                                 "The AI lot. Old Claude Code builds and editor caches. They fetch fresh ones.",
                                 "Old radios and editor crumbs. Never the one in use. Safe to bin."], seasonal: festive)
        case "downloads": say(["The porch pile. Installers, zips and that PDF. Have a look.",
             "The porch pile. Some treasure, mostly boxes. Have a rummage.",
                               "Downloads nobody's opened in months. Your call, these."], seasonal: festive)
        case "bigfiles": say(["Big lumps nobody's touched in ages. Could be treasure. Check first.",
                              "The heavy stuff. Lift with your knees, and look before you bin.",
             "Big old lumps. Treasure or rubbish, only you know."])
        case "backups": say(["The attic. Might be the only copy, so look properly.",
                             "Old backups. Handle with care. I always do.",
             "Backups. Check there's a newer copy before anything goes."])
        case CleanupCategory.movedOutID:
            say(["Apps that moved out and left a cupboard full. Crumbs can go; check their papers first.",
                 "No forwarding address, this lot. Caches are safe enough; settings are your call.",
                 "Moved out. If you're ever having one of these apps back, keep its data."])
        case "trash": say(["The skip. It's in your Trash already. Emptying it is for good.",
                           "Skip's here. Nothing comes back out once it's emptied.",
             "Your Trash. Empty it and the space is properly yours."])
        default: say(["Things you handed me. Your call, all of it.",
                      "Your drop-offs. I'll mind them till collection."])
        }
    }

    /// Something in a bin hasn't been touched for years.
    public static func ancientFile(_ name: String, year: Int) -> String {
        let name = short(name)
        return say(["From \(year): \(name). That's not rubbish, that's archaeology.",
                    "Last touched in \(year): \(name). Vintage. Still need it?",
                    "Oldest in here: \(name), from \(year). Older than some of my lids.",
             "Untouched since \(year): \(name). Still need it?"])
    }

    /// One enormous file in a bin.
    public static func enormousFile(_ name: String, bytes: Int64) -> String {
        let name = short(name)
        return say(["One file, \(bytes.bytesString): \(name). Nearly put my back out.",
                    "\(bytes.bytesString) in one go: \(name). That's a whopper.",
                    "Biggest single thing here: \(name), \(bytes.bytesString). Have a look first.",
             "Whopper alert: \(name), \(bytes.bytesString). One file. Your call."])
    }

    public static var binning: String {
        say(["Snip snip…", "Into the lorry it goes…", "Heave… ho…"])
    }

    public static func binDone(_ freed: Int64) -> String {
        say(["Lovely. \(freed.bytesString) hauled off. Empty the Trash to get the space back.",
             "That's \(freed.bytesString) on the lorry. Empty the Trash, mind, or it's just moved house."])
    }

    // MARK: Head office (street lines)

    public static var thinking: String {
        say(["Checking with head office…", "Having a proper think…", "Radioing the depot…",
             "On the blower to head office…", "Head office, come in, over…",
             "Radioing in. Hang on…"])
    }

    public static var answered: String {
        say(["Head office has spoken.", "There you go.", "Straight from the depot.",
             "Over and out. Answer's in the chat.", "Depot's come back. Have a read.",
             "Answer's in. It's in the chat."])
    }

    public static var noSignal: String {
        say(["Radio's gone quiet. Can't reach head office.", "Depot's not answering. Try again in a bit?",
             "Nothing but crackle. Head office must be on their tea break."])
    }

    /// A proposal card arrived: he holds up the clipboard.
    public static func proposalArrived(count: Int) -> String {
        say(["Head office sent a list. \(things(count).capitalizedFirst) to look at.",
             "Clipboard's in. \(things(count).capitalizedFirst) head office reckons can go. Your call.",
             "List from the depot: \(things(count)). Untick what you'd rather keep.",
             "Head office has suggestions: \(things(count)). Nothing goes out till you say."])
    }

    // MARK: Personality

    public static func poke(_ m: Moment = Moment()) -> String {
        let late = m.hour >= 23 || m.hour < 5
        return say([
            "Oi! Watch the shell.",
            "Yes? I'm working.",
            "Ticklish, that.",
            "Careful. These claws are for rubbish.",
            "*snip snip* Just checking they still work.",
            "Need something binned?",
            "Mind the vest, it's freshly hi-vis'd.",
            "If you're a seagull, I'm not falling for it.",
            "Twenty years, never lost a bin. Lost a lid once. Don't ask.",
            "Mind the eye stalks.",
            "That tickles. Do it again and I'll bill you.",
            "Ow. That's my good claw.",
            "Easy. Hermit crabs bruise. Inside the shell, where you can't see.",
            "Yes, I'm real. As real as a crab in a vest gets.",
            "Poke the bins, not me.",
             "I'm not a button. Well. I suppose I am.", "Hello! Still on the clock. Still in the vest.", "That's my shell you're knocking on. Nobody's in. Well, I am.",
            "Hello. Yes, still here. Where else would I be?",
            late ? "It's gone midnight. Even I'm off the clock, nearly." : "Have you tried ticking something?",
        ], seasonal: seasonal(m.almanac.occasion, Christmas.poke))
    }

    public static var pokedTooMuch: String {
        say(["Right, that's it. One more and YOU'RE going in the recycling.",
             "Poke me again and I'm filing a complaint with the council.",
             "I've got a union, you know.",
             "That's it. I'm telling head office.",
             "I'll be putting this in my report."])
    }

    /// Poked so often in one session that the seagull turns up.
    public static var seagullEasterEgg: String {
        say(["Now look what you've done. He'll be up there all day.",
             "Brilliant. A seagull. On my head. Twenty years I've kept them off.",
             "Don't. Move. They can smell fear. And chips."])
    }

    public static var seagullLeaves: String {
        say(["And stay off.", "Good riddance. Nicked a crumb, probably.", "He'll be back. They always are."])
    }

    public static func asleep(_ occasion: Almanac.Occasion? = nil) -> String {
        say(["Zzz… (poke me if you need something)",
             "Zzz… just resting me eyes…",
             "Zzz… lovely bit of… bin…",
             "Zzz… twenty years… never missed a Thursday…",
             "Zzz… mind the lid… zzz…",
             "Zzz… not the seagulls… zzz…"], seasonal: seasonal(occasion, Christmas.asleep))
    }

    public static var wake: String {
        say(["Wha—! I'm up. Just resting me eyes.", "Not asleep. Inspecting the floor.", "Mm? Yes. Rubbish. Where?",
             "I was listening. Something about seagulls?", "Up! Up. Where were we?",
             "Eh? Awake. Was checking the lids from the inside.",
             "Hm? Just counting bins. Got to ten."])
    }

    // MARK: Bins

    /// His take on each bin, shown under the bin's name.
    public enum Quip {
        public static let caches = "Crumbs, basically. Apps drop 'em, apps make more. Bin away."
        public static let logs = "Old diaries. Nobody reads 'em unless something's gone wrong."
        public static let xcode = "Builder's rubble (DerivedData) and spare phone parts. Grows back faster than weeds."
        public static let packages = "A warehouse of packages you've already downloaded once. They'll fetch 'em again."
        public static let aiTools = "Head office's old radios (Claude Code builds it's done with) and the crumbs your code editors drop. Never the one in use."
        public static let downloads = "The porch pile. Installers, zips, that PDF you swore you'd read."
        public static let bigFiles = "Big lumps nobody's touched in a year. Could be treasure, could be an hour of screen recording. Your call."
        public static let backups = "The attic. Old app builds and phone backups. Might be the only copy, so have a proper look."
        public static let trash = "Already in the skip. Empty it and it's gone for good. No take-backs."
        public static let dropped = "Things you handed me yourself. I'll take 'em, but they're your call."
        public static let projects = "The skip round the back of the workshop. Old projects' rubble: all of it comes back with one command."
        public static let movedOut = "What apps left in the cupboards when they moved out. Crumbs I'll sweep up; their papers are your call."
    }

    /// Why a bin came back empty: nothing there at all.
    public static let binEmpty = "Nothing here. Nice and tidy."

    /// Why a bin came back empty: macOS wouldn't let him look.
    public static let binNoAccess = "Couldn't look inside. Give Bin Man Full Disk Access in System Settings → Privacy & Security."

    /// Why a bin came back empty: everything it looks in is on the keep list.
    public static let binKept = "You asked me to leave all of this alone, so I have."

    /// The detail pane before a bin is picked.
    public static let pickABinTitle = "Pick a bin"
    public static var pickABinBody: String {
        say(["Click a bin on the street and I'll lift the lid.",
             "Click a bin on the street to see what's inside. I'll hold my nose.",
             "Pick a bin and I'll have a look. Gloves are on.",
             "Choose a bin. I'll lift the lid and tell you what's what."])
    }

    /// A bin picked before its first measuring is done.
    public static var measuringBin: String {
        say(["Still lifting this lid. Won't be a tick.", "Having a look in here now. Hang on.", "Measuring this one. Back in a moment."])
    }

    /// A bin with nothing worth listing.
    public static func nothingToBin(_ occasion: Almanac.Occasion? = nil) -> String {
        say(["Nothing worth binning here.", "Empty. I checked twice.", "Not a crumb. Lovely.",
             "Clean as a whistle.", "Nothing in here but fresh air.",
             "Bare as a bone. Lovely."], seasonal: seasonal(occasion, Christmas.empty))
    }

    // MARK: The kerb

    static func things(_ count: Int) -> String { count == 1 ? "1 thing" : "\(count.formatted()) things" }

    /// Something (or a batch) went out on the kerb.
    public static func putOut(count: Int, kerbBytes: Int64) -> String {
        if count == 1 {
            return say(["On the kerb. Nothing's moved yet, mind.",
                        "Out it goes. Well, out to the kerb. Still all there.",
                        "Bagged and on the kerb. \(kerbBytes.bytesString) out so far.",
                        "Right, that's out. Change your mind and just untick it.",
                        "*snip* On the kerb.",
                        "On the kerb. Safe as houses till collection.",
                        "Out by the bin. It's not going anywhere yet.",
             "Bagged up. Untick it and it comes back in.", "There. On the kerb, safe till the lorry comes."])
        }
        return say(["\(things(count).capitalizedFirst) out on the kerb. \(kerbBytes.bytesString) waiting for the lorry.",
                    "Lugged \(things(count)) out. Nothing's binned till you say \"Collect\".",
                    "That's \(things(count)) on the kerb. Lovely bit of tidying.",
                    "\(things(count).capitalizedFirst) bagged up. \(kerbBytes.bytesString) waiting by the kerb.",
                    "Out they go: \(things(count)) on the kerb, nothing moved yet.",
             "\(things(count).capitalizedFirst) on the kerb. The lorry'll be pleased."])
    }

    /// A lot went out at once: he whistles while he works.
    public static func bigPutOut(count: Int, kerbBytes: Int64) -> String {
        say(["♪ That's \(things(count)) on the kerb. \(kerbBytes.bytesString). Lovely pile, that. ♪",
             "♪ Whistle while you bin… \(things(count)) out, nothing moved yet. ♪",
             "Now we're talking. \(kerbBytes.bytesString) on the kerb. The lorry'll need a run-up.",
             "Big armful. \(kerbBytes.bytesString) on the kerb, still all there till collection."])
    }

    /// Something came back in off the kerb.
    public static var takenBackIn: String {
        say(["Back indoors it goes. No harm done.",
             "Taken back in. Nothing happened to it, it just had a bit of fresh air.",
             "Fair enough, back in the house.",
             "Off the kerb. Your call, always.",
             "Changed your mind? Fair. It's back in.",
             "Back inside. It never left the house, really.", "In it comes. No harm, no foul."])
    }

    /// The kerb bar, when nothing's out. One line in a toolbar, so short.
    public static func kerbEmpty(_ occasion: Almanac.Occasion? = nil) -> String {
        say(["Kerb's empty. Tick something and I'll carry it out.",
             "Nothing on the kerb. Tick what you want gone; nothing moves till you say.",
             "Clear kerb. Tick things to put them out for collection.",
             "Kerb's bare. The seagulls are very disappointed.",
             "Nothing out. Tick what can go and I'll do the lugging.",
             "Empty kerb. Tick something and I'll bag it up."], seasonal: seasonal(occasion, Christmas.kerb))
    }

    /// Things came off the kerb by themselves: gone, kept, or no longer allowed.
    public static func kerbTidied(_ count: Int) -> String {
        say(["Took \(things(count)) back off the kerb. They'd gone already, or you asked me to keep them.",
             "\(things(count).capitalizedFirst) weren't where I left them, so they're off the kerb."])
    }

    public static func collecting(_ occasion: Almanac.Occasion? = nil) -> String {
        say(["Lorry's coming. Stand back…", "Heave… ho…", "Into the lorry it goes…", "Mind your toes, lorry reversing…",
             "Here she comes. Mind the kerb…", "Beep, beep, beep. That's the lorry reversing…",
             "Lorry's here. Mind the bags…"], seasonal: seasonal(occasion, Christmas.collecting))
    }

    /// Everything on the kerb went.
    public static func collected(_ bytes: Int64, count: Int) -> String {
        if bytes >= 10_000_000_000 {
            return say(["Payday! \(bytes.bytesString) on the lorry. It's in the Trash, so nothing's gone for good yet.",
                        "Proper haul: \(bytes.bytesString). Lorry's groaning. Empty the Trash to get the space back.",
                        "\(bytes.bytesString) in one go! I'll tell the depot. All in the Trash for now.",
             "Payday! \(bytes.bytesString) hauled. Empty the Trash and the space is yours."])
        }
        return say(["Lovely. \(things(count)), \(bytes.bytesString), off to the Trash. Changed your mind? Put it back.",
                    "That's \(bytes.bytesString) on the lorry. It's in the Trash, so you can still put it back.",
                    "Collected! \(bytes.bytesString) gone to the skip (your Trash). Empty it to get the space back.",
                    "Job done. \(things(count).capitalizedFirst) hauled to the Trash. Nothing's gone for good yet.",
                    "Off it goes. \(bytes.bytesString) in the Trash. Put it back if you need to.",
             "Done. \(things(count).capitalizedFirst) in the Trash. Changed your mind? Put it back."])
    }

    /// Nothing would go (and no reason was recorded; see `collectionOutcome`).
    public static var collectionFailed: String {
        say(["Nothing would budge. It's all still on the kerb. Have a look in Review for why.",
             "Lorry came back empty. Things are still on the kerb; Review says why.",
             "Nothing went. It's all on the kerb still. Review has the reasons."])
    }

    /// Put back after a collection: he looks sheepish.
    public static func putBack(count: Int, _ occasion: Almanac.Occasion? = nil) -> String {
        say(["Put back where it was. \(things(count).capitalizedFirst), safe and sound.",
             "Fished \(things(count)) out of the skip and put them back. No questions asked.",
             "Back on the shelf. Like it never happened.",
             "Ah. Sorry about that. All back where it was.",
             "All back where it was. My fault, probably.",
             "Put back. Every bit where you left it."], seasonal: seasonal(occasion, Christmas.putBack))
    }

    public static func putBackPartly(restored: Int, skipped: Int) -> String {
        "Put \(things(restored)) back. \(things(skipped).capitalizedFirst) I couldn't: something's in the way, or it's gone."
    }

    public static var putBackNothing: String {
        say(["Couldn't put any of it back. Something's in the way, or it's gone from the Trash.",
             "No luck. It's either out of the Trash or something new is sitting where it was."])
    }

    // MARK: The keep list

    public static func kept(_ name: String) -> String {
        let name = short(name)
        return say(["Right you are. I'll leave \(name) alone from now on.",
                    "Noted: \(name). Won't mention it again.",
                    "Keeping \(name). I've written it on my clipboard.",
                    "Fair enough, \(name) stays. I won't nag.",
             "Leaving \(name) be. Written down and everything."])
    }

    public static var keepUndone: String {
        say(["Rubbed it off the clipboard. It's back on the list.",
             "Undone. Back where it was.",
             "Rubbed out. I'll suggest it again if it comes up."])
    }

    // MARK: The skip

    public static var emptyingSkip: String {
        say(["Tipping the skip…", "Emptying the skip. No take-backs after this…",
             "Tipping it out. Gone for good in a tick…"])
    }

    /// The Trash was emptied.
    public static func skipEmptied(_ bytes: Int64) -> String {
        say(["Skip's empty. \(bytes.bytesString) gone for good, and the space is yours again.",
             "Done. \(bytes.bytesString) properly gone. Lovely bit of breathing room.",
             "Skip tipped. That's \(bytes.bytesString) of space back.",
             "Skip's emptied. \(bytes.bytesString) gone for good. Lovely and roomy."])
    }

    public static func skipPartly(_ bytes: Int64, failures: Int) -> String {
        "Freed \(bytes.bytesString), but \(things(failures)) wouldn't leave the skip. Something's still using them."
    }

    // MARK: Hauls

    /// The hauls list with nothing in it.
    public static var haulsEmpty: String {
        say(["Nothing collected yet. The lorry's itching to go.",
             "No hauls yet. The lorry's been polished and everything.",
             "Empty logbook. Let's fix that.",
             "No hauls yet. Very clean logbook. Suspiciously clean.",
             "Nothing hauled yet. The logbook's waiting for its first entry."])
    }

    public static func milestone(crossing bytes: Int64) -> String? {
        let gb: Int64 = 1_000_000_000
        switch bytes {
        case 100 * gb: return "A HUNDRED gigs hauled. They're putting up a statue. Small one. Crab-sized."
        case 50 * gb: return "Fifty gigs hauled together. Proper legend status."
        case 10 * gb: return "Ten gigs hauled! They'll name a lorry after me."
        case gb: return "That's our first gigabyte! I'm framing that."
        default: return nil
        }
    }

    // MARK: Trophies

    /// A new trophy for the shelf.
    public static func trophyEarned(_ trophy: Trophy) -> String {
        let name = trophy.name.lowercased().hasPrefix("the ") ? trophy.name : "a " + trophy.name.lowercased()
        return say(["New on the shelf: \(name). Hermit crabs hoard, it's the law.",
                    "That's earned \(name). Going straight on the shelf.",
                    "Ooh, \(name). I'll dust a spot on the shelf."])
    }

    /// Under a new trophy he can wear (see `LostProperty`).
    public static let canWearIt = "He can wear that."

    /// Over the lost-property pegs.
    public static let pegsTitle = "Lost property"
    public static let pegsHint = "Click something to put it on him. Click it again to take it off."
    public static let whateverHeLikes = "Whatever he likes"
    public static let whateverHeLikesHelp = "Leave it to him: the Santa hat at Christmas, nothing the rest of the year."
    public static let onHisHead = "On his head"

    public static var shelfEmpty: String {
        say(["Nothing on the shelf yet. Collect something and we'll make a start.",
             "Bare shelf. Hermit crabs can't abide a bare shelf. Let's get hauling.",
             "No trophies yet. First haul's the hardest. And the best."])
    }

    public static func shelfSummary(won: Int, of total: Int) -> String {
        if won == 0 { return shelfEmpty }
        if won == total { return say(["Full shelf. Every last one. Twenty years and I've never seen it."]) }
        return say(["\(won) of \(total) on the shelf. Plenty of room for more.",
                    "\(won) of \(total). Dusted every one of them this morning."])
    }

    // MARK: Rummage finds

    /// Holding up something he found. `year` is when it last changed.
    public static func rummage(_ find: RummageFind, binName: String, now: Date = Date()) -> String {
        let name = short(find.item.name, 34)
        let size = find.item.bytes.bytesString
        let year = find.item.modified.map { String(Calendar.current.component(.year, from: $0)) }
        let place = find.binID == "downloads" ? "the porch pile" : binName.lowercased()
        switch find.reason {
        case .installerForInstalledApp(let app):
            let app = short(app, 24)
            return say(["Found the installer for \(app). You've got \(app) already. Keep it?",
                        "That's an installer, and \(app)'s installed already. Still need the box?",
                        "This one's the packaging for \(app). App's unpacked. Bin the box?"])
        case .funnyName:
            return say(["Found \"\(name)\". I've got questions. Keep it?",
                        "\"\(name)\". Bold name. Is it, though? Keep it?",
                        "Look at this: \"\(name)\". Somebody had a day. Keep it?"])
        case .oldest:
            let when = year.map { "from \($0)" } ?? "from ages ago"
            return say(["Found this in \(place) \(when). Keep it?",
                        "Oldest thing in \(place): \(name), \(when). Keep it?",
                        "Right at the bottom of \(place), \(when). Still need it?"])
        case .biggest:
            return say(["Biggest thing on the street: \(name), \(size). Keep it?",
                        "This one's a whopper. \(size), all in one go. Keep it?",
                        "Nearly put my back out. \(name), \(size). Still want it?"])
        }
    }

    public static func rummageKept(_ name: String) -> String {
        say(["Fair enough. It stays put, and I won't ask again.",
             "Keeping \(short(name)). Treasure, I knew it.",
             "Right you are. I'll leave that one be."])
    }

    public static var rummagePutOut: String {
        say(["On the kerb. Good find, that. Nothing moves till collection.",
             "Out it goes. To the kerb, I mean. Still all there for now.",
             "Lovely. Best find of the round.",
             "Good shout. On the kerb, and nothing's moved yet."])
    }

    public static var rummageNotNow: String {
        say(["No bother. I'll stop waving it about.", "Fair enough. Another time.", "No bother. It's not going anywhere.",
             "Righto. I'll leave it where it is."])
    }

    // MARK: Replies

    /// The idle offer of a chat. Rare.
    public static var fancyAChat: String {
        say(["Quiet, isn't it? Fancy a chat?",
             "Kettle's on. Fancy a natter?",
             "Nothing doing. Fancy a chat while we wait?",
             "Bins are behaving. Got a minute for a chat?"])
    }

    /// "Not now", "Never mind" and friends.
    public static var replyDismissed: String {
        say(["Righto.",
             "Right you are.", "Fair enough.", "As you were.", "No bother."])
    }

    /// He stops offering replies for the session.
    public static var replySnoozed: String {
        say(["Right you are. I'll keep my questions to myself.",
             "Understood. Mouth shut, claws busy.",
             "No more questions till next time. Promise."])
    }

    /// A reply clicked after things had moved on.
    public static var replyStale: String {
        say(["That's moved on since. Never mind.",
             "Too late for that one, things have changed.",
             "Ah, that's out of date now. Ask me again in a bit."])
    }

    // MARK: Small talk

    /// Everything he says in a chat (`Dialogue` decides the order and what you can say back).
    public enum Talk {
        public static var menu: String {
            say(["Go on then. What about?", "Always got a minute. What's on your mind?", "Lovely. Pull up a bin. What about?",
             "Go on, I've got a minute. What's it to be?"])
        }

        public static var talkedOut: String {
            say(["I'm all talked out. Back to the bins.", "That's me out of stories. Back to work.",
             "Talked myself hoarse. Back to the lids."])
        }

        public static var keepTip: String {
            say(["Press Keep this on its row and I'll never suggest it again.",
                 "Use Keep this on the row, or the keep list in Settings. Then I'll leave it be."])
        }

        public static func explain(binID: String) -> String {
            switch binID {
            case "caches": say(["App caches: crumbs apps keep to load faster. They make more. Safe to bin.",
                                "Crumbs, all of it. Apps rebuild their caches as they go. Safe to bin."])
            case "logs": say(["Logs: diaries apps keep in case something breaks. Nobody reads them. Safe.",
                              "Old diaries. Useful only when something's broken. Safe to bin."])
            case "xcode": say(["Builder's rubble (DerivedData) and simulator bits. Xcode rebuilds what it needs.",
                               "Build leftovers and phone support files. Xcode makes them again when needed."])
            case "packages": say(["Package caches: npm, Homebrew, pip. They'll download it all again if needed.",
                                  "Copies of packages you've already installed. Safe; next install's a bit slower."])
            case AITools.binID: say(["AI tools: Claude Code builds it's stopped using, and editor caches. Never the one in use. Safe to bin.",
                                     "Old Claude Code builds, and the caches VS Code and Cursor keep. They fetch or rebuild what they need."])
            case "downloads": say(["Downloads you haven't opened in months. Installers, zips. Your call, mind.",
                                   "The porch pile: old downloads. Some treasure, mostly packaging. Have a look."])
            case "bigfiles": say(["Big files nobody's touched in ages. Could be treasure. Look before binning.",
                                  "Large, old and untouched. Often screen recordings or disk images. Your call."])
            case "backups": say(["Old backups and archives. Might be the only copy. Have a proper look first.",
                                 "Phone backups and old builds. Check you've a newer copy before binning."])
            case CleanupCategory.movedOutID:
                say(["What removed apps left behind. Caches can go. Their data, only if you're sure.",
                     "Apps you've got rid of, and what they left in your Library. Have a look first."])
            case "trash": say(["Already in your Trash. Emptying it frees the space, for good.",
                               "The skip. Things you've binned already. Empty it and they're gone."])
            default: say(["Things you dropped on me. Your call, all of it.",
                          "Your drop-offs. I'll bin them on collection, but only because you said."])
            }
        }

        static func ago(_ date: Date, now: Date) -> String {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                       to: Calendar.current.startOfDay(for: now)).day ?? 0
            switch days {
            case ..<1: return "today"
            case 1: return "yesterday"
            case ..<14: return "\(days) days ago"
            case ..<60: return "a few weeks back"
            default: return "a while back"
            }
        }

        public static func round(lifetime: Int64, hauls: Int, last: Date?, now: Date = Date()) -> String {
            guard hauls > 0, lifetime > 0 else {
                return say(["Quiet so far. Nothing hauled yet, but the lorry's fuelled up.",
                            "Not started yet, have we? Lorry's polished and waiting.",
             "No hauls yet. Every round starts with a first bag."])
            }
            let loads = hauls == 1 ? "1 load" : "\(hauls.formatted()) loads"
            let when = last.map { ago($0, now: now) }
            return say(["Not bad. \(lifetime.bytesString) hauled together, in \(loads).",
                        when.map { "\(lifetime.bytesString) hauled so far. Last load went \($0)." } ?? "\(lifetime.bytesString) hauled so far. Lovely work.",
                        "Steady. \(loads), \(lifetime.bytesString) all told. The lorry's proud of us."])
        }

        public static func roundBiggest(name: String?, bytes: Int64) -> String {
            guard let raw = name else {
                return say(["Nothing heavy this week. Lovely.", "No heavy lifting this week. My back thanks you."])
            }
            let name = short(raw, 24)
            return say(["Heaviest bin's \(name): \(bytes.bytesString). Usually is.",
                        "That's \(name), at \(bytes.bytesString). I lift that one with my knees."])
        }

        public static var roundThanks: String {
            say(["Ta. Twenty years, and a kind word still goes a long way.", "Cheers. I'll tell the lorry. It gets lonely.",
             "Ta. I'll pass that on to the lorry. It's sensitive."])
        }

        public static var seagulls: String {
            say(["Don't. They think the kerb's a buffet and I'm the waiter.",
                 "Seagulls. Feathered bin-raiders. Twenty years we've been at war."])
        }

        public static var seagullsBad: String {
            say(["One had a whole bag of crumbs off me in 2009. Caches, mind. Still bitter.",
                 "They can open a lid faster than I can. And I've got claws.",
                 "Worse. They work in pairs. One distracts, one nicks.",
             "One followed the lorry for three streets once. Just for a crust."])
        }

        public static var seagullsLike: String {
            say(["You would. You've never had one take your sandwich mid-round.",
                 "Then you can have them. Mind your chips.",
                 "Everyone does, till one's sat on their head.",
             "Fine. But don't feed them. It only encourages them."])
        }

        public static var derivedData: String {
            say(["Builder's rubble (DerivedData). Xcode makes it, forgets it, and I carry it.",
                 "DerivedData. My nemesis. I bin it, it grows back. Every week."])
        }

        public static var derivedDataSafe: String {
            say(["Safe as houses. Xcode rebuilds it on the next build. Close Xcode first, mind.",
                 "Yes. Worst case, your next build's a bit slower while it rebuilds."])
        }

        public static var derivedDataBig: String {
            say(["Every project you've ever built leaves a pile, and old ones never get swept.",
                 "Indexes and build products, per project. Adds up fast.",
             "Xcode keeps a copy of every build, just in case. Just in case of what, I ask."])
        }

        public static var vest: String {
            say(["Ta. Hi-vis. You can see it from space. Well, from the Dock.",
                 "Thank you. Washed it Sunday. Still glowing.",
                 "Council issue. Fitting it on a crab took some arguing."])
        }

        public static var shell: String {
            say(["Same one twenty years. Hermit crabs move house, but this one fits.",
                 "Had a bigger one once. Too roomy. It echoed.",
             "It's a rental. Hermit crab, see. Twenty years, no rent rise."])
        }

        public static var vestSafety: String {
            say(["Safety first. Can't have the lorry backing over me.",
                 "Smart and safe. Like a lollipop lady, but sideways.",
             "Ta. Hi-vis is a way of life."])
        }

        public static var twentyYears: String {
            say(["Twenty years on the ~/Library round. Seen caches come and go. Mostly come.",
                 "Twenty years. Started when a gig was a lot. Now it's a crumb."])
        }

        public static var twentyYearsChanged: String {
            say(["Bins got bigger. Rubbish got bigger faster.",
                 "Apps cache everything now. Back in my day they asked first.",
             "Downloads used to be the size of a postcard. Now they're the size of a removal van."])
        }

        public static var twentyYearsBored: String {
            say(["Never. Every bin's a little mystery. Usually crumbs, but still.",
                 "Bored? I once found a forty gig screen recording. Never a dull day.",
             "Not once. The rubbish changes. The seagulls don't."])
        }

        public static var headOffice: String {
            say(["Head office is Claude. I radio in when a pile needs a proper think.",
                 "Claude, at the depot. I do the lifting, they do the thinking.",
             "Head office: Claude. Very clever, never lifts a thing."])
        }

        public static var headOfficeSees: String {
            say(["Names, sizes and dates. Never what's inside. And it can't bin a thing.",
                 "Only labels, never contents. It suggests; you decide; I lift.",
             "Just the label on the box. Never what's inside it."])
        }

        public static var headOfficeSetup: String {
            say(["Install Claude Code, run claude once in Terminal to sign in, and I'm on air.",
                 "Head office needs Claude Code on this Mac, signed in. Then I can radio in."])
        }

        /// A tidy tip, about the bin that's fullest when there is one.
        public static func tip(forBin binID: String?) -> String {
            switch binID {
            case "xcode": say(["Close Xcode, then bin DerivedData. It rebuilds what it needs on the next build."])
            case "downloads": say(["Once an app's in Applications, its installer is just packaging. Bin the disk image."])
            case "caches": say(["Caches come back, and that's fine. Binning them is for space, not speed."])
            case "packages": say(["Package caches refill on the next install. Bin them when you're short of space."])
            case AITools.binID: say(["Claude Code keeps its old builds after an update. Once the new one works, they're just weight."])
            case CleanupCategory.movedOutID: say(["Never having an app back? Then its data can go too. If you might, press Keep these."])
            case "bigfiles": say(["Screen recordings are the usual whoppers. Check Movies and the Desktop."])
            case "backups": say(["Old iPhone backups can be huge. Keep the newest; check before binning the rest."])
            case "logs": say(["Logs only matter when something's broken. If nothing is, bin away."])
            case "trash": say(["Things in the Trash still take up space. Empty it now and then."])
            default: say(["Sort Downloads by date added. Anything you've not opened in months can go."])
            }
        }

        public static func generalTip(binDayOn: Bool) -> String {
            binDayOn
                ? say(["Collecting only moves things to the Trash. Empty it to get the space back.",
                       "Press Keep this on anything precious, and I'll never suggest it again."])
                : say(["A bin day each week stops it piling up. Settings, Bin day.",
                       "Press Keep this on anything precious, and I'll never suggest it again."])
        }

        public static func weekBiggest(name: String, bytes: Int64) -> String {
            let name = short(name)
            return say(["Biggest thing I lifted: \(name), \(bytes.bytesString). Nearly did my back.",
                        "\(bytes.bytesString) in one lump: \(name). Proper whopper."])
        }

        public static func weekOldest(name: String, modified: Date?, now: Date = Date()) -> String {
            let name = short(name)
            let when = modified.map { "from \(Calendar.current.component(.year, from: $0))" } ?? "from ages ago"
            return say(["Oldest thing on the street: \(name), \(when). Vintage.",
                        "Found \(name), \(when). Older than some of my lids."])
        }

        public static var weekQuiet: String {
            say(["Not much, honestly. A quiet week's a good week.", "Nothing to report. Just crumbs and the odd diary.",
             "Quiet week. Which is how I like them."])
        }

        public static func todoBinDay(count: Int, bytes: Int64) -> String {
            say(["It's bin day. \(things(count).capitalizedFirst), \(bytes.bytesString), on the kerb. Collect when ready.",
                 "Bin day: \(things(count)) on the kerb. Say the word and the lorry takes them."])
        }

        public static func todoKerb(count: Int, bytes: Int64) -> String {
            say(["\(things(count).capitalizedFirst) on the kerb, \(bytes.bytesString). Collect, or have a look first.",
                 "Kerb's got \(bytes.bytesString) on it. Nothing's moved yet. Collect when you like."])
        }

        public static func todoSafe(_ bytes: Int64) -> String {
            say(["\(bytes.bytesString) of safe stuff still about. I can put it on the kerb.",
                 "There's \(bytes.bytesString) of crumbs I'd happily put out. Want me to?"])
        }

        public static var todoNoBinDay: String {
            say(["No bin day set. Want one? I'll give you a knock the night before.",
                 "Nothing pressing. A weekly bin day would keep it that way."])
        }

        public static var todoNothing: String {
            say(["Nothing, honestly. Lovely and tidy.", "All quiet. Put the kettle on.",
             "Nothing to do. I'll polish a lid."])
        }
    }

    // MARK: Bin Run (the street as a game)

    /// Everything he says about the game. Kept out of menus and notes on purpose: it's his secret.
    public enum Game {
        /// Starting a run.
        public static var start: String {
            say(["Right. Twenty years of dodging bins. Watch this.",
                 "Hold my clipboard. I've been practising.",
                 "Stand back. Bin day reflexes, these.",
                 "Gloves on, laces tied. Well, I've no laces. Let's go.",
                 "Bins in the road? Leave it to me.",
                 "One lap of the street. How hard can it be?"])
        }

        /// A scan found nothing: once a session, a nudge towards the game.
        public static var hint: String {
            say(["Nothing to bin. Press space if you're bored.",
                 "Spotless. Press space if you fancy a run.",
                 "Not a crumb. Bored? Press space."])
        }

        /// Not now: the lorry's out (a collection, a put-back or the skip being emptied).
        public static var refusedBusy: String {
            say(["Not while the lorry's out. Work first, games after.",
                 "Busy, sorry. Real bins first.",
                 "Hang on, I'm on the clock. After this."])
        }

        /// Not now: he's still introducing himself.
        public static var refusedWelcome: String {
            say(["Let's get introduced first. Games after."])
        }

        /// Not now: a question's waiting for an answer.
        public static var refusedQuestion: String {
            say(["Answer the question first. Then we'll play.",
                 "One thing at a time. That question's waiting."])
        }

        /// The end of a run, depending how it went. `score` is already worded ("1.24 GB").
        public static func over(_ verdict: BinRunRecord.Verdict, score: String) -> String {
            switch verdict {
            case .faceplant:
                return say(["The very first bin. Twenty years, and the very first bin.",
                            "Straight into it. Don't tell head office.",
                            "That bin wasn't there yesterday. I'm sure of it.",
                            "Ow. Right on the lid. Again?"])
            case .dreadful:
                return say(["\(score). The bins are winning.",
                            "Ow. \(score). That one came out of nowhere.",
                            "\(score). My shell's had worse. Not much worse.",
                            "\(score). Warm-up lap, that. Doesn't count."])
            case .decent:
                return say(["\(score). Not bad for a crab with a bad back.",
                            "\(score) hauled. The seagulls are taking notes.",
                            "\(score). Proper effort, that.",
                            "\(score). I'll feel that in my legs tomorrow. All ten of them."])
            case .newBest:
                return say(["\(score)! New best. I'm framing that.",
                            "\(score). Best I've ever done. Don't tell the lorry.",
                            "\(score)! Personal best. Twenty years in the making.",
                            "New record: \(score). Somebody fetch a rosette."])
            }
        }
    }

    // MARK: Bin day

    /// A notification: a short plain title and his line underneath.
    public struct Note: Sendable, Equatable {
        public let title: String
        public let body: String
        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    private static func kerbSummary(count: Int, bytes: Int64) -> String {
        "\(things(count)), \(bytes.bytesString)"
    }

    /// The evening before (or later, if the Mac was asleep). `when` is "tomorrow at 9:00" or similar.
    public static func binDayReminder(when: String, count: Int, bytes: Int64) -> Note {
        let title = "Bin day \(when)"
        if count == 0 {
            return Note(title: title, body: say([
                "Anything to put out? Kerb's empty so far.",
                "Lorry's due. Kerb's bare at the moment; tick anything you want gone.",
                "Nothing out yet. Have a quick rummage if you fancy it.",
            ]))
        }
        return Note(title: title, body: say([
            "Anything else to put out? \(kerbSummary(count: count, bytes: bytes)) on the kerb already.",
            "\(kerbSummary(count: count, bytes: bytes).capitalizedFirst) waiting on the kerb. Add anything else tonight.",
            "Kerb's got \(kerbSummary(count: count, bytes: bytes)) on it. Last call for anything else.",
        ]))
    }

    /// On the day, when he's asking rather than collecting.
    public static func binDayAsk(count: Int, bytes: Int64) -> Note {
        Note(title: "It's bin day", body: say([
            "\(kerbSummary(count: count, bytes: bytes).capitalizedFirst) on the kerb. Shall I take it? It goes to the Trash.",
            "Lorry's here. \(kerbSummary(count: count, bytes: bytes).capitalizedFirst) out. Say the word and it's off to the Trash.",
            "Right then: \(kerbSummary(count: count, bytes: bytes)) on the kerb. Collect now, or leave it till next week?",
        ]))
    }

    /// He collected on his own.
    public static func binDayCollected(_ bytes: Int64, count: Int) -> Note {
        Note(title: "Collected \(bytes.bytesString)", body: say([
            "Bin day done. \(things(count).capitalizedFirst) off to the Trash. Changed your mind? Put it back.",
            "Took \(things(count)) away, \(bytes.bytesString). It's all in the Trash if you want any of it back.",
            "Round done. \(bytes.bytesString) on the lorry. Nothing's gone for good yet.",
        ]))
    }


    public static var binDayCollectionFailed: Note {
        Note(title: "Bin day", body: say(["Nothing would budge. It's all still on the kerb; have a look when you can.",
                                          "Lorry came back empty. Things are still on the kerb. Open Bin Man to see why."]))
    }

    /// Bin day with nothing out. One gentle line, at most.
    public static var binDayNothingOut: Note {
        Note(title: "Bin day", body: say(["Kerb's empty, so the lorry's moving on. Lovely and tidy.",
                                          "Nothing out this week. Easiest round I've had.",
                                          "Nothing to collect. I'll see you next week.",
                                          "Empty kerb. The seagulls will be furious."]))
    }

    /// "Not today" on the bin-day notification.
    public static var binDaySkipped: String {
        say(["Right you are, it'll keep till next week.", "No bother. It stays on the kerb.",
             "Fair enough. It'll wait for next week's lorry.", "Fair enough. Lorry'll come back next week.",
             "Next week, then. It's not going anywhere."])
    }

    /// The street's line when bin day arrives and he's waiting to be asked.
    public static func binDayWaiting(count: Int, bytes: Int64) -> String {
        say(["Bin day! \(kerbSummary(count: count, bytes: bytes).capitalizedFirst) on the kerb. Collect when you're ready.",
             "It's bin day. \(kerbSummary(count: count, bytes: bytes).capitalizedFirst) out; press Collect and it's gone."])
    }

    /// Before macOS asks about notifications.
    public static var notificationPrePrompt: String {
        say(["I'll give you a knock the night before and on the day. For that I need to send notifications. macOS will ask you next.",
             "Bin men knock on doors. I send notifications: the evening before, and on the day. Say yes when macOS asks.",
             "Want a shout before the lorry comes? macOS will ask if I can send notifications. Nothing spammy, promise."])
    }

    /// The window was closed but he's still running in the menu bar. Said once.
    public static func stillHere(binDay: String) -> Note {
        Note(title: "Still on the round", body: say([
            "Closed the window, but I'm still about in the menu bar, so I'm here for bin day (\(binDay)). Quit from there.",
            "I'll stay in the menu bar so I don't miss bin day (\(binDay)). Click the crab up top to find me.",
        ]))
    }

    // MARK: Dropped on him

    /// Things dragged onto Bin Man went out on the kerb.
    public static func droppedOn(count: Int, kerbBytes: Int64) -> String {
        if count == 1 {
            return say(["Caught it. On the kerb, nothing's moved yet.",
                        "Ta. That's on the kerb now. Change your mind and take it back in.",
                        "Lovely, straight on the kerb. \(kerbBytes.bytesString) out in all."])
        }
        return say(["Caught \(things(count)). All on the kerb; nothing moves till collection.",
                    "\(things(count).capitalizedFirst) dropped and bagged. \(kerbBytes.bytesString) on the kerb now."])
    }

    /// A drop he wouldn't take, and why.
    public static func dropRefused(_ name: String, why: String) -> String {
        let name = short(name)
        return say(["Can't take \(name). \(why)",
                    "Not \(name), sorry. \(why)",
                    "I'll leave \(name) be. \(why)"])
    }

    /// Some went out, some didn't.
    public static func droppedSome(added: Int, refused: Int, firstReason: String) -> String {
        "Took \(things(added)), left \(things(refused)). \(firstReason)"
    }

    // MARK: Head office

    /// The activity line while one of head office's tools is running, from the tool and its input.
    /// The finished line comes from the tool itself (its `headline`).
    public static func toolRunning(_ name: String, input: JSONValue) -> String {
        let path = input["path"]?.string ?? input["root"]?.string
        let place = path.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        switch name {
        case "disk_overview": return "Checking the disk…"
        case "list_folder": return "Having a look in \(place ?? "a folder")…"
        case "measure": return "Measuring \(place ?? "it")…"
        case "largest_items": return "Sizing up \(place ?? "~")…"
        case "find_dev_leftovers": return "Looking for builder's rubble in \(place ?? "~")…"
        case "find_app_leftovers": return "Looking for what removed apps left behind…"
        case "propose_cleanup": return "Writing up a proposal…"
        case "memory_overview": return "Checking how the memory's doing…"
        case "what_changed":
            let days = input["since_days"].map { Args(.object(["d": $0])).int("d", default: 7, in: 1...180) } ?? 7
            return "Looking back over the last \(days == 1 ? "day" : "\(days) days")…"
        case "offer_choices": return "Working out how to put it to you…"
        default: return "Using \(name.replacingOccurrences(of: "_", with: " "))…"
        }
    }

    /// The friendly line for a head-office failure. The raw reason goes alongside, for "details".
    public static func headOfficeFailure(_ failure: ChatFailure) -> String {
        switch failure {
        case .notInstalled:
            return "I can't raise head office: Claude Code isn't installed. Install it, run `claude` once in Terminal to sign in, then ask me again."
        case .notTrusted:
            return "There's a `claude` here, but it isn't signed by Anthropic, so I won't start it. Install Claude Code from claude.com/claude-code, then ask me again."
        case .notSignedIn:
            return say(["Head office doesn't know who I am. Run `claude` in Terminal and sign in, then ask me again.",
                        "Depot won't let me in without a pass. Run `claude` in Terminal to sign in, then ask again."])
        case .rateLimited(let resetsAt):
            if let resetsAt {
                let time = DateFormatter.localizedString(from: resetsAt, dateStyle: .none, timeStyle: .short)
                return "Head office says I've been on the radio too much. They'll take calls again after \(time)."
            }
            return "Head office says I've been on the radio too much. Give it a while and ask again."
        case .cancelled:
            return say(["Right, I'll stop there.", "Stopped. Ask again whenever.", "Fair enough, radio's off."])
        case .cliTooOld:
            return "My radio's newer than your Claude Code. Update it (`claude update` in Terminal) and ask again."
        case .busy:
            return say(["Hang on, I'm still on the radio to head office.", "One call at a time. I'm still on the radio."])
        case .toolsUnavailable:
            return "My end of the radio won't set up, so head office can't look at anything. Everything else works. Try again, and if it keeps happening, restart me."
        case .capped:
            return "That one ran past my limit, so I stopped part-way. Try a narrower question."
        case .cliError:
            return say(["Lost the signal to head office. Try again in a bit?",
                        "Head office went quiet on me. Give it another go?",
                        "Radio's crackling. Probably a seagull on the aerial. Try again?"])
        }
    }

    // MARK: Chat

    /// The live row while a run is under way and nothing is showing yet (or between tools).
    public static let chatWorking = ["Radioing head office…", "Having a proper think…", "On the radio to the depot…",
                                     "Asking head office…", "Waiting on the depot…", "Head office is looking it up…"]

    /// The header's quiet status line.
    public static func chatStatus(running: Bool, available: Bool) -> String {
        if !available { return "Radio's not set up" }
        return running ? "Radioing head office…" : "Head office on the radio"
    }

    /// The composer's placeholder.
    public static func composerPlaceholder(running: Bool, emptyConversation: Bool) -> String {
        if running { return "Hang on, I'm on the radio…" }
        return emptyConversation ? "Ask me about anything on your Mac. @ for a bin…" : "Anything else?"
    }

    public static let chatEmptyTitle = "Right then. What are we looking at?"
    public static let chatEmptyBody = "I'll radio head office and have a proper look round. What you type, a short summary, and names, sizes and dates go to Claude. Never what's inside your files."

    public static let chatUnavailableTitle = "My radio's not set up"
    public static let chatUnavailableBody = "Head office is Claude, through the Claude Code app on your Mac. I can't find it yet. Three steps and we're talking:"

    /// One line for a run's tool activity once it's done: "Looked in 4 places".
    public static func activitySummary(count: Int, failed: Int, allPlaces: Bool) -> String {
        let n = count == 1 ? "1 place" : "\(count) places"
        let checks = count == 1 ? "1 check" : "\(count) checks"
        let base = allPlaces ? "Looked in \(n)" : "Had a look round · \(checks)"
        return failed == 0 ? base : base + " · \(failed) didn't work"
    }

    /// The settled proposal card: "12 items out on the kerb · 4.2 GB".
    public static func proposalSettled(count: Int, bytes: Int64) -> String {
        count == 0 ? "Nothing new went out" : "\(things(count).capitalizedFirst) out on the kerb · \(bytes.bytesString)"
    }

    /// The card after collection.
    public static func proposalCollected(count: Int, bytes: Int64) -> String {
        "\(things(count).capitalizedFirst) collected · \(bytes.sizeLabel)"
    }

    /// Part of the card's lot has been collected, the rest is still out.
    public static func proposalPartCollected(_ count: Int) -> String {
        "\(count) already collected and in Hauls."
    }

    /// The card when what it put out is neither on the kerb nor in the Trash.
    public static let proposalOffKerb = "Off the kerb again"

    /// Beside something on the card that an earlier collection took.
    public static let proposalItemCollected = "Collected. It went to the Trash."

    /// Beside a row put off with "Not now, ask me again later": roughly when he'll bring it up again.
    public static func askAgainLater(until: Date) -> String {
        let month = DateFormatter()
        month.locale = Locale(identifier: "en_GB")
        month.setLocalizedDateFormatFromTemplate("MMMM")
        let when = month.string(from: until)
        return say(["Right you are. I'll ask again come \(when).",
                    "Fair enough. I'll leave it till \(when), then ask again.",
                    "Not now it is. I'll bring it up again in \(when).",
                    "No bother. It can wait till \(when)."])
    }

    /// Settings, when nothing he suggested has been turned down (or it's all been forgotten).
    public static var turnedDownEmpty: String {
        say(["Nothing turned down. Say no to one of my suggestions and I'll remember it here for a while.",
             "Clean clipboard. Anything you turn down shows up here, and I'll not bring it up for a bit.",
             "No noes yet. Turn a suggestion down and I'll leave it be for a few months."])
    }

    public static func proposalOnKerb(count: Int, bytes: Int64) -> String {
        count == 0 ? "Nothing new went out. It was all on the kerb already, or turned down."
            : say(["Lovely. \(things(count)) on the kerb, \(bytes.bytesString). Nothing moves till collection.",
                   "\(things(count).capitalizedFirst) out on the kerb (\(bytes.bytesString)). Safe as houses till bin day."])
    }

    // MARK: Meeting him (first run)

    /// The welcome, a beat at a time. Each is short; the buttons and details sit underneath.
    public enum Welcome {
        public static func hello(hour: Int = Calendar.current.component(.hour, from: Date())) -> String {
            let hi = switch hour { case 5..<12: "Morning."; case 12..<18: "Afternoon."; case 18..<23: "Evening."; default: "Hello." }
            return "\(hi) I'm the Bin Man. Twenty years on the ~/Library round, and I'll be doing yours."
        }
        public static let deal = "Here's how it works. Three things, and I never break them."
        public static let dealBeats = [
            ("I look", "I lift the lids on caches, logs, old downloads and the like, and say what's in them."),
            ("You tick", "Anything you tick goes out on the kerb. Nothing moves yet. Untick it and it's back."),
            ("Then collection", "On collection, it all goes to the Trash. Only ever the Trash, so you can put it back."),
        ]
        public static let folders = "When I start looking, macOS will ask about Downloads, Documents and Desktop. That's me knocking. Say yes and I can check them."
        public static let fullDiskAccess = "Full Disk Access lets me see the Trash and old iPhone backups, and clear an app's container when you uninstall it. Optional."
        public static let fullDiskOn = "Full Disk Access is on. Lovely, I can see everything I need."
        public static let fullDiskOff = "Not yet. Switch on Bin Man in that list, then come back here."
        public static let headOfficeFound = "Head office is Claude, through Claude Code on this Mac. Found it, so you can ask me anything."
        public static let headOfficeMissing = "Head office is Claude, through Claude Code. It's not installed, which is fine: everything else works without it."
        public static let binDay = "Last thing. Want a bin day? Once a week I'll remind you, and collect if you say so."
        public static let done = "That's the lot. Let's have a look round."
    }

    // MARK: About

    // MARK: Updates

    /// Sparkle has found a new version and is about to show it. `version` is like "0.11.0".
    public static func updateAvailable(_ version: String) -> String {
        let v = short(version, 16)
        return say(["New version of me's out: \(v). Have a look at what's changed, then it's your call.",
                    "Fresh vest from the depot: version \(v). Say the word and I'll show you.",
                    "Version \(v)'s turned up. Same crab, a few new tricks.",
                    "Depot says there's a newer me (\(v)). Install it whenever suits."])
    }

    /// The first launch after an update. `headline` is the release notes' first line ("A bin for
    /// the AI tools."), left out when it won't fit.
    public static func updated(_ version: String, headline: String?) -> String {
        let v = short(version, 16)
        let lead = say(["Back from the depot as \(v).", "New vest on: I'm \(v) now.", "Updated to \(v), and none the worse for it."])
        if let headline = headline?.trimmingCharacters(in: .whitespaces), !headline.isEmpty {
            let line = lead + " " + headline
            if line.count <= bubbleLimit { return line }
        }
        return lead + " Want to see what's changed?"
    }

    /// The parcel on the wall (a new version waiting) has been opened: Sparkle's window follows.
    public static func parcelOpened(_ version: String) -> String {
        let v = short(version, 16)
        return say(["Parcel from the depot! Version \(v). Let's see what's inside.",
                    "Ooh, that's for me. Version \(v), with the notes on top.",
                    "Signed for: version \(v). Have a look before we install it.",
                    "Version \(v), well wrapped. Here's what's changed."])
    }

    /// Asked to quit for an update while the lorry's out: it waits.
    public static var updateWaitsForLorry: String {
        say(["Hang on, the lorry's mid-round. I'll update the minute it's back.",
             "Finishing this collection first, then I'll pop off and update."])
    }

    public static func aboutLine(lifetime: Int64) -> String {
        lifetime > 0 ? "\(lifetime.bytesString) hauled together so far. Not bad for a crab."
            : "Nothing hauled yet. The lorry's ready when you are."
    }

    // MARK: Memory

    /// Memory, honestly. He talks about pressure (how hard macOS is working to find room), never a
    /// percentage; cache isn't waste; the only fix is quitting something, and the user does that.
    /// He never says he freed, cleaned or sped up anything (`MemoryVoiceTests` scans every line).
    public enum Memory {
        /// His headline at the top of the Memory panel.
        public static func headline(_ level: MemoryPressureLevel) -> String {
            switch level {
            case .normal:
                return say(["Memory's fine. Nothing to do here.",
                            "All normal. Nothing worth quitting.",
                            "Plenty of room. macOS keeps spare memory busy as cache; that's what it's for.",
                            "Memory's doing its job. Leave it be.",
                            "No pressure. Lovely. Nothing for you to do."])
            case .warning:
                return say(["Memory's getting tight. Quitting something you've finished with would help.",
                            "Bit snug in here. One app you're done with would sort it.",
                            "Memory's tight. Worth closing something you're not using."])
            case .critical:
                return say(["Memory's very tight. Your Mac's working hard to cope. Quit something you're not using.",
                            "Proper squeeze on memory. Quit an app you can spare and it'll ease off.",
                            "Memory's at full stretch. Close something you can do without."])
            }
        }

        /// One plain sentence under his headline: what the state means. UI text, so no variants.
        public static func explanation(_ level: MemoryPressureLevel) -> String {
            switch level {
            case .normal:
                "Memory pressure is how hard macOS is working to find room. Normal means there's plenty, even if memory looks full: spare memory holds cached files, which macOS hands back the moment it's needed."
            case .warning:
                "macOS is compressing memory to make room. Quitting an app you're not using gives it room back."
            case .critical:
                "macOS is short of room and using the disk as memory, which slows things down. Quitting an app you can spare is the fix."
            }
        }

        /// Pressure turned tight while the window's open: one line on the street per episode.
        public static func streetLine(_ level: MemoryPressureLevel) -> String {
            switch level {
            case .normal:
                return nothingToDo
            case .warning:
                return say(["Memory's getting tight. Want to see what's using it?",
                            "Bit of a squeeze on memory. Shall I show you who's hogging it?",
                            "Memory's tight. I can show you what's open, if you like."])
            case .critical:
                return say(["Memory's very tight now. Want to see what you could quit?",
                            "Your Mac's short of memory. Shall I show you the big ones?",
                            "Proper squeeze on memory. Let's see what you can spare?"])
            }
        }

        /// Asked about memory when there's nothing to do.
        public static var nothingToDo: String {
            say(["Memory's fine. Nothing needs quitting.",
                 "Nothing to do. Big apps are fine when there's room.",
                 "All normal. Leave the apps be.",
                 "No pressure on memory. Nothing for me to point at.",
                 "Memory's ticking over nicely. Carry on."])
        }

        /// Why an app is worth a look, in his words. Picked by `seed` (the app's id) rather than
        /// at random, so a row that redraws every few seconds keeps saying the same thing.
        public static func reason(_ reason: MemoryAdvice.Reason, seed: Int) -> String {
            switch reason {
            case .grown(let bytes):
                return fixed(["Grown by \(bytes.memoryString) since I first saw it. Might be a leak.",
                              "Up \(bytes.memoryString) since I started watching. Could be leaking."], seed, "Memory.reason.grown")
            case .openForDays(let days):
                return fixed(["Open \(days) days and holding a lot. A restart might do it good.",
                              "Been open \(days) days. Quitting and reopening often shrinks it."], seed, "Memory.reason.days")
            case .unlookedForHours(let hours):
                return fixed(["Not looked at in \(hours) hours, and holding a lot.",
                              "Sat in the background \(hours) hours, holding a lot."], seed, "Memory.reason.hours")
            case .biggest:
                return fixed(["The biggest one going, and memory's tight.",
                              "Holding the most memory right now."], seed, "Memory.reason.biggest")
            }
        }

        /// The user's quit worked.
        public static func quitWorked(_ name: String, bytes: Int64) -> String {
            let n = short(name, 24), b = bytes.memoryString
            return say(["\(n)'s gone home. \(b) back in the pot.",
                        "\(n) has knocked off for the day. That's \(b) back for everyone else.",
                        "Off it goes. \(n) was holding \(b).",
                        "\(n) quit nicely. \(b) back to the rest of the Mac."])
        }

        /// Still running after a polite quit: probably asking about unsaved work.
        public static func askingToSave(_ name: String) -> String {
            let n = short(name, 24)
            return say(["\(n)'s still open. It might be asking about saving; have a look at its window.",
                        "\(n) hasn't gone yet. Probably wants to know about unsaved work.",
                        "\(n)'s hanging on. Check its window: it may be asking you something."])
        }

        /// The quit request couldn't be sent.
        public static func refused(_ name: String) -> String {
            let n = short(name, 24)
            return say(["\(n) wouldn't take the message. Try quitting it from its own menu.",
                        "Couldn't get through to \(n). Its own Quit menu might work."])
        }

        /// It had already gone by the time he asked.
        public static func alreadyGone(_ name: String) -> String {
            "\(short(name, 24))'s already gone. Nothing to do."
        }

        /// On the exclusion list: he won't touch it.
        public static func notAllowed(_ name: String, why: String) -> String {
            "Not \(short(name, 24)). \(why)"
        }

        /// Force quit, after the user confirmed it.
        public static func forceQuitDone(_ name: String) -> String {
            let n = short(name, 24)
            return say(["\(n)'s been stopped. Anything unsaved in it is gone, I'm afraid.",
                        "Done. \(n) is closed. Open it again when you need it."])
        }

        public static func forceQuitFailed(_ name: String) -> String {
            "\(short(name, 24)) still won't budge. A restart of the Mac will sort it."
        }

        /// The one notification, at critical pressure (off unless the user turns it on).
        public static var criticalNote: Note {
            Note(title: "Memory's very tight", body: say([
                "Your Mac's short of memory. Quit an app you're not using; open Bin Man to see the big ones.",
                "Memory's at full stretch. Quitting something you can spare will ease it. Bin Man can show you what's open.",
            ]))
        }

        /// The quiet last line: everything that isn't a listed app.
        public static let backgroundExplained = "Helpers, menu bar extras and macOS's own services running as you, plus Bin Man. Nothing here to quit."

        /// A fixed pick among variants (still captured, so tests check every one).
        static func fixed(_ options: [String], _ seed: Int, _ key: String) -> String {
            Lines.capture?.add(key, options)
            guard !options.isEmpty else { return "" }
            return options[Int(UInt(bitPattern: seed) % UInt(options.count))]
        }
    }

    // MARK: Helpers

    /// Long names are trimmed in the middle so the bubble keeps its shape.
    static func short(_ name: String, _ limit: Int = 30) -> String {
        guard name.count > limit else { return name }
        let head = name.prefix(limit * 2 / 3).trimmingCharacters(in: .whitespaces)
        let tail = name.suffix(limit / 3 - 1).trimmingCharacters(in: .whitespaces)
        return head + "…" + tail
    }
}

extension String {
    /// "3 things" → "3 things", "one" → "One". Only the first letter changes.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}


// MARK: - Old projects (0.13)

extension Voice {
    public enum Projects {
        /// The bin's empty state when he's got nowhere to look.
        public static var noFolders: String {
            say(["I don't know where you keep your projects. Show me a folder and I'll have a look.",
                 "No project folders I can find. Point me at one and I'll check it for rubble.",
                 "Where do you keep your code? Add a folder and I'll go round the back."])
        }

        public static var nothingOld: String {
            say(["Every project's been worked on lately. No rubble round the back.",
                 "Nothing gone stale. Your projects are all in use, by the look of it.",
                 "Workshop's tidy. No old projects with rubble to clear."])
        }

        /// His opinion when the bin's opened.
        public static func opinion(projects: Int, bytes: Int64) -> String {
            say(["\(projects) old project\(projects == 1 ? "" : "s"), \(bytes.bytesString) of rubble. All of it comes back with one command.",
                 "\(bytes.bytesString) in projects nobody's touched. The files that rebuild it are right beside it.",
                 "Old projects, \(bytes.bytesString). Have a look: you'll need the internet to get any of it back."])
        }

        /// "Keep this project".
        public static func keptProject(_ name: String) -> String {
            say(["Right, \(name) stays as it is. I won't suggest anything in it again.",
                 "\(name)'s off my list. Won't go round the back of that one.",
                 "Leaving \(name) alone. Safe as houses."])
        }

        public static func addedFolder(_ name: String) -> String {
            say(["Right, I'll check \(name) for old projects on every round.",
                 "\(name), noted. I'll have a look in there.",
                 "Lovely, \(name)'s on my round now."])
        }
    }
}

// MARK: - Moved out (0.14)

extension Voice {
    public enum MovedOut {
        /// The bin's empty state when he looked and found nothing.
        public static var nothing: String {
            say(["Nobody's moved out and left a mess. Or I'm not sure enough to say so.",
                 "Nothing left behind that I'd swear to. If I'm not certain, it stays.",
                 "Cupboards are clear. Anything that might still be in use, I leave alone."])
        }

        /// …and when he couldn't tell what's installed, so he lists nothing. The reason is said plainly.
        public static func cantTell(_ problem: MovedOutSearch.Problem?) -> String {
            switch problem {
            case .unreadable(let what):
                return "I can't tell what's installed (\(what)), so I'm not calling anything moved out."
            case .tooFewApps(let n):
                return "I can only find \(n) app\(n == 1 ? "" : "s") installed, which can't be right. So I'm not calling anything moved out."
            case nil:
                return "I haven't checked what's installed yet, so I'm not calling anything moved out."
            }
        }

        /// The one thing he can't see, said quietly under the list.
        public static let unplugged = "An app on a disk that isn't plugged in can look like it's gone."

        /// "Keep these": that app's leftovers are never suggested again.
        public static func kept(_ name: String) -> String {
            say(["Right, \(name)'s things stay put. Won't mention them again.",
                 "Keeping \(name)'s cupboard as it is. Safe as houses.",
                 "\(name) might be back, eh? I'll leave it all alone."])
        }
    }
}

// MARK: - Uninstalling (0.13)

extension Voice {
    public enum Uninstall {
        /// Found a fair bit to go with it.
        public static func foundLot(_ app: String, count: Int, bytes: Int64) -> String {
            say(["\(app) and \(count) bits of it round the house. \(bytes.bytesString) in all.",
                 "Found \(count) things that belong to \(app). Have a look before it goes.",
                 "\(app)'s left its stuff about: \(count) things. Tick what goes with it."])
        }

        /// Nothing beyond the app itself.
        public static func appOnly(_ app: String) -> String {
            say(["Just \(app) itself. It's not left anything lying about.",
                 "Tidy one, \(app). Nothing of it anywhere else.",
                 "Only the app. \(app) kept itself to itself."])
        }

        public static func running(_ app: String) -> String {
            say(["\(app)'s still open. It has to quit before it goes on the kerb.",
                 "Can't put \(app) out while it's running. Ask it to quit first.",
                 "\(app)'s in use. Quit it and I'll take it."])
        }

        public static func quitAsked(_ app: String) -> String {
            say(["Asked \(app) to quit. It might want to save something first.",
                 "Knocked on \(app)'s door. Give it a moment.",
                 "Asked nicely. \(app) should close in a tick."])
        }

        public static func stillRunning(_ app: String) -> String {
            say(["\(app)'s still open. It may be asking about unsaved work.",
                 "\(app) hasn't gone yet. Check it for a save dialog.",
                 "Still running, \(app). Have a look at it."])
        }

        public static func quit(_ app: String) -> String {
            say(["\(app)'s closed. Ready when you are.",
                 "That's \(app) shut. Lovely.",
                 "\(app) quit. Nothing's holding it now."])
        }

        public static func sharedLeftAlone(_ count: Int) -> String {
            say(["\(count) thing\(count == 1 ? "" : "s") shared with other apps. Leaving those be.",
                 "Some of it's shared with other apps, so that stays.",
                 "Shared stuff stays put. Other apps still use it."])
        }

        public static func putOut(_ app: String, count: Int) -> String {
            say(["\(app)'s on the kerb with \(count) of its bits. Goes when the lorry comes.",
                 "Out it goes: \(app), boxed up in its crate. Nothing's moved yet.",
                 "\(app)'s waiting in the crate. Change your mind any time before bin day."])
        }

        public static func uninstalled(_ app: String) -> String {
            say(["\(app)'s gone to the skip. Put it back from Hauls if you miss it.",
                 "That's \(app) uninstalled. It's in the Trash, all in one place.",
                 "\(app), off the round. The Trash has it if you want it back."])
        }

        public static func putBack(_ app: String) -> String {
            say(["\(app)'s back where it was, settings and all.",
                 "Put \(app) back. Every bit where I found it.",
                 "\(app) restored. As if it never left."])
        }

        public static var notNow: String {
            say(["Righto, it stays.", "Fair enough. Another day.", "No bother. It's going nowhere."])
        }

        /// What's ticked, honestly: the app and its crumbs, and its data only if it's ticked too.
        /// `data`: its data that stays (unticked). `dataTicked`: some of its data is ticked.
        public static func summary(_ app: String, ticked: Int64, data: Int64, dataTicked: Bool) -> String {
            if data > 0, dataTicked {
                return say(["\(ticked.bytesString) of \(app), some of its data too. The rest, \(data.bytesString), stays.",
                            "\(app), its crumbs and part of its data: \(ticked.bytesString). \(data.bytesString) of it stays."])
            }
            if dataTicked {
                return say(["\(app) and all of it, its data too: \(ticked.bytesString).",
                            "Everything of \(app), data and all. \(ticked.bytesString).",
                            "The lot: \(app), its crumbs and its data. \(ticked.bytesString)."])
            }
            if data > 0 {
                return say(["That's \(app) and its crumbs, \(ticked.bytesString). Its data, \(data.bytesString), stays unless you say.",
                            "\(app) and its crumbs: \(ticked.bytesString). Its data (\(data.bytesString)) stays put unless you tick it.",
                            "\(ticked.bytesString) of \(app) and its crumbs. What you made in it, \(data.bytesString), stays."])
            }
            return say(["That's \(app) and its crumbs, \(ticked.bytesString).",
                        "\(app) and its bits: \(ticked.bytesString).",
                        "\(ticked.bytesString), \(app) and what it left lying about."])
        }

        /// The leftovers-only tidy: an app he can't move himself.
        public static func cantMove(_ app: String) -> String {
            say(["I can't move \(app) myself: macOS wants an admin. I can clear what it's left in your Library.",
                 "\(app) needs an admin to move, so that's Finder's job. I can tidy what it's left about.",
                 "Can't shift \(app) myself. Its crumbs in your Library, though, I can do."])
        }

        public static func leftoversOut(_ app: String, count: Int) -> String {
            say(["\(count) bit\(count == 1 ? "" : "s") of \(app) on the kerb. The app stays; Finder can bin that.",
                 "\(app)'s crumbs are out. The app itself stays installed.",
                 "Out they go: \(app)'s leftovers. The app's not going anywhere."])
        }

        public static func leftoversCleared(_ app: String) -> String {
            say(["Cleared what \(app) left lying about. The app's still installed.",
                 "\(app)'s crumbs, gone to the skip. The app's where it was.",
                 "Tidied up after \(app). It'll start fresh next time."])
        }

        public static func uninstalled(_ app: String, leftBehind: Int64) -> String {
            guard leftBehind > 0 else { return uninstalled(app) }
            return say(["\(app)'s gone to the skip. Its data, \(leftBehind.bytesString), is still in your Library.",
                        "That's \(app) uninstalled. You kept its data (\(leftBehind.bytesString)); it's where it was.",
                        "\(app)'s off the round. Its data stayed behind, \(leftBehind.bytesString), safe and sound."])
        }


        public static var oneAtATime: String {
            say(["One app at a time, please. Let's do this one first.",
                 "Steady on. One app at a time; this one first."])
        }

        public static var collectedMixed: String {
            say(["Some of that app didn't go. I've left it on the kerb and said why."])
        }

        // MARK: Refusals

        public static var apple: String {
            say(["That's one of Apple's own. It comes with the Mac, so it stays.",
                 "Apple's app, that. Part of macOS. Not mine to take.",
                 "That one belongs to macOS. I don't touch Apple's own."])
        }

        public static var itsMe: String {
            say(["That's me! I'm not putting myself out. Drag me to the Bin in Finder if you must.",
                 "Uninstall myself? Not on my own round. Finder can do that bit.",
                 "Nice try. I don't bin myself."])
        }

        public static func kept(_ app: String) -> String {
            say(["You asked me to keep \(app). Take it off the keep list first.",
                 "\(app)'s on your keep list, so it stays.",
                 "Keeping \(app), like you said. Change it in Settings if you've changed your mind."])
        }

        public static var notABundle: String {
            say(["That's not a proper app: no Info.plist inside. Looks like a folder with a funny name.",
                 "That isn't an app I can read. It's missing what every app has inside.",
                 "Not a real app, that. I'll not treat it as one."])
        }

        public static var otherVolume: String {
            say(["That's on another disk. I only uninstall from your Applications folders.",
                 "That one's not on this Mac's disk. Eject it, or drag it to the Bin in Finder.",
                 "Other disk, that. Not my round."])
        }

        public static var readOnly: String {
            say(["That disk's read-only. Nothing on it can move.",
                 "Can't move anything off a read-only disk."])
        }

        public static func link(to target: String?) -> String {
            guard let target else {
                return say(["That's a link to an app, not the app. Drop the real one.",
                            "Just a link, that. Drop the app itself."])
            }
            return say(["That's a link. The real app is \(target). Drop that one.",
                        "Only a link to \(target). Drop the real app if that's the one."])
        }

        public static var needsAdmin: String {
            say(["Finder would ask for an administrator for this one. I can't, so drag it to the Bin in Finder.",
                 "This app's locked down: it needs an admin password to move. Finder can do it.",
                 "Not allowed to move this one without an admin password. Finder will ask you."])
        }

        public static var notInApplications: String {
            say(["I only uninstall apps in Applications. Move it there or bin it like any file.",
                 "That app's not in an Applications folder, so it's not mine to uninstall.",
                 "Apps from Applications only, I'm afraid."])
        }

        public static func nested(in outer: String) -> String {
            say(["That's part of \(outer). Drop \(outer) itself.",
                 "That one lives inside \(outer). It goes when \(outer) goes."])
        }

        public static var gone: String {
            say(["That app's not there any more.", "Can't find it now. Gone already?"])
        }

        public static var changed: String {
            say(["That app's changed since you put it out (updated, perhaps). Put it out again.",
                 "It's been swapped or updated since. I'll not take it; drop it again."])
        }

        public static var sensitive: String {
            say(["Its passwords and profiles stay put. Those are yours, not rubbish."])
        }
    }
}


// MARK: - When things stay on the kerb (0.13)

extension Voice {
    /// "3 need Full Disk Access, 1 belongs to the system": the commonest two reasons, by count.
    public static func stuckReasons(_ codes: [CollectProblem.Code]) -> String {
        var counts: [CollectProblem.Code: Int] = [:]
        for code in codes { counts[code, default: 0] += 1 }
        let ordered = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
        var parts = ordered.prefix(2).map { phrase($0.key, $0.value) }
        let rest = ordered.dropFirst(2).reduce(0) { $0 + $1.value }
        if rest > 0 { parts.append("\(rest) for other reasons") }
        return parts.joined(separator: ", ")
    }

    static func phrase(_ code: CollectProblem.Code, _ n: Int) -> String {
        let one = n == 1
        switch code {
        case .needsFullDiskAccess: return "\(n) need\(one ? "s" : "") Full Disk Access"
        case .system: return "\(n) belong\(one ? "s" : "") to the system"
        case .noPermission: return "macOS wouldn't let me move \(n)"
        case .running: return "\(n) \(one ? "is" : "are") open"
        case .changed: return "\(n) changed since"
        case .gone: return "\(n) \(one ? "has" : "have") gone already"
        case .waiting: return "\(n) \(one ? "is" : "are") waiting for \(one ? "its" : "their") app"
        case .trashFailed: return "\(n) the Trash wouldn't take"
        case .noBin: return "\(n) \(one ? "has" : "have") no bin now"
        case .refused: return "\(n) I'm not allowed to take"
        }
    }

    /// After a collection that left something on the kerb. True to what happened: never "mostly
    /// done" when nothing went.
    public static func collectionOutcome(moved: Int, bytes: Int64, stuck codes: [CollectProblem.Code]) -> String {
        // The bubble names the commonest reason (Review has every one).
        let reason = commonestReason(codes)
        let n = codes.count
        if moved == 0 {
            return say(["Nothing went: \(reason). Review says why.",
                        "Lorry came back empty: \(reason).",
                        "Not a thing moved: \(reason). It's all on the kerb."])
        }
        return say(["\(moved) went (\(bytes.bytesString)), \(n) stayed: \(reason).",
                    "Took \(moved), \(bytes.bytesString). \(n) stayed: \(reason).",
                    "\(bytes.bytesString) on the lorry. \(n) stayed: \(reason)."])
    }

    /// "3 need Full Disk Access", plus "and more" when there are other reasons too.
    public static func commonestReason(_ codes: [CollectProblem.Code]) -> String {
        var counts: [CollectProblem.Code: Int] = [:]
        for code in codes { counts[code, default: 0] += 1 }
        guard let top = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }) else { return "no reason given" }
        return phrase(top.key, top.value) + (counts.count > 1 ? " and more" : "")
    }

    public static func binDayOutcome(moved: Int, bytes: Int64, stuck codes: [CollectProblem.Code]) -> Note {
        let reasons = stuckReasons(codes)
        if moved == 0 {
            return Note(title: "Bin day", body: "Nothing went: \(reasons). It's all still on the kerb; Review says why.")
        }
        return Note(title: "Collected \(bytes.bytesString)", body: "Bin day done: \(moved) went, \(codes.count) stayed (\(reasons)). Review says why.")
    }
}

// MARK: - The weigh-in (0.14)

extension Voice {
    /// The survey of the home folder ("What's eating my disk?"). He says where the space went; he
    /// never says what's safe to bin.
    public enum WeighIn {
        /// Before the first one of a session.
        public static var intro: String {
            say(["Want to know what's eating your disk? I'll put it all on the scales, biggest first.",
                 "Let's weigh the place. Biggest lumps at the top, and you can have a dig around in them.",
                 "I'll walk the whole house with the scales. You'll see where the space went."])
        }

        public static var started: String {
            say(["Right, scales out. Let's see where it's all gone.",
                 "Off I go with the scales. I'll call out the big ones.",
                 "Weighing the lot. Won't be long."])
        }

        public static var walking: String {
            say(["Heaving it all onto the scales…", "One room at a time. Biggest lumps float to the top.",
                 "Mind your backs. Weighing."])
        }

        public static func done(_ bytes: Int64, biggest name: String?, _ biggest: Int64) -> String {
            guard let name else { return nothing }
            let n = short(name, 24), b = bytes.bytesString, s = biggest.bytesString
            return say(["\(b) weighed. \(n)'s the heavy one, at \(s).",
                        "All weighed: \(b). The biggest lump's \(n), \(s).",
                        "That's \(b) on the scales, and \(s) of it's \(n)."])
        }

        public static func stopped(_ bytes: Int64) -> String {
            say(["Stopped there. \(bytes.bytesString) weighed so far, and there's more I didn't get to.",
                 "Scales down. That's only part of it: \(bytes.bytesString) up to now."])
        }

        public static var nothing: String {
            say(["Nothing to weigh here. Light as a feather.", "Scales say nothing at all in here."])
        }

        /// "Here's where it goes", under the heading: the biggest few of what he weighed.
        public static func whereItGoes(total: Int64, top: [(name: String, bytes: Int64)]) -> String {
            guard total > 0, let first = top.first, first.bytes > 0 else { return nothing }
            let share = Int((Double(first.bytes) / Double(total) * 100).rounded())
            let shareWords = share < 1 ? "a sliver" : share > 99 ? "nearly all" : "\(share)%"
            let next = top.dropFirst().prefix(2).filter { $0.bytes > 0 }.map { "\(short($0.name, 18)) (\($0.bytes.bytesString))" }
            let tail = next.isEmpty ? "" : " Then \(next.joined(separator: " and "))."
            return "Here's where it goes: \(short(first.name, 18)) is \(shareWords) of it.\(tail)"
        }

        /// Put out something no bin looks after, or something big.
        public static func putOutUnknown(_ name: String) -> String {
            let n = short(name, 24)
            return say(["\(n)'s on the kerb. I don't know what this is. You do.",
                        "Out it goes. I don't know what \(n) is; you do. Nothing moves till you collect.",
                        "Your call, that one: I don't know what \(n) is. It's on the kerb."])
        }

        public static func putOut(_ name: String, bytes: Int64) -> String {
            let n = short(name, 24)
            return say(["\(n)'s on the kerb. \(bytes.bytesString) of it.", "Out goes \(n). \(bytes.bytesString)."])
        }

        public static func refused(_ name: String, why: String) -> String {
            let n = short(name, 24)
            let line = "\(n) stays put. \(why)"
            return line.count <= Voice.bubbleLimit ? line : "\(n) stays put. Hover over it and I'll say why."
        }

        public static var busy: String {
            say(["One thing at a time. Let me finish this first.", "Hands full just now. Try me in a minute."])
        }

        // Plain words for the screen: no variants.

        public static let what = "He adds up the sizes of the files in your home folder and shows the biggest first. Names, sizes and dates only, and nothing moves. It usually takes less than a minute."
        public static let promptsWithoutAccess = "macOS may ask about Desktop, Documents and Downloads if you haven't answered already, the same questions as a scan. He won't look anywhere that would make it ask anything else: other apps' containers and your Music library are left out, and shown as not looked in. With Full Disk Access he can weigh those too."
        public static let promptsWithAccess = "Bin Man has Full Disk Access, so macOS shouldn't ask you anything."
        public static let privacy = "Private places (your mail, messages, keys, browser profiles, Photos, iCloud Drive and the rest) are never looked in. He can't weigh them without listing what's inside, so they're not measured."
        /// The rest: what isn't in home, a line for each part macOS gives a figure for.
        public static func restTitle(_ kind: SurveyRestLine.Kind) -> String {
            switch kind {
            case .macOS: "macOS itself"
            case .startup: "Startup and update files"
            case .swap: "Swap"
            case .unknown: "Couldn't tell you"
            }
        }

        public static func restNote(_ kind: SurveyRestLine.Kind, partial: Bool) -> String {
            switch kind {
            case .macOS: "The system your Mac runs on. Nothing to do here: it's sealed, and macOS looks after it."
            case .startup: "What your Mac starts up and updates from. macOS looks after these too."
            case .swap: "Memory macOS has written to disk. It goes down when you quit things, or restart."
            case .unknown: "Your Applications folder, other users, snapshots, places he doesn't look in\(partial ? ", and what he didn't get to" : "")."
            }
        }

        public static func clearable(_ bytes: Int64) -> String {
            "macOS says it can clear up to \(bytes.bytesString) by itself when it needs the room. Some of that may be in your home folder, so it isn't a line of its own."
        }

        public static func snapshots(_ count: Int) -> String {
            "Time Machine has \(count) snapshot\(count == 1 ? "" : "s") on this disk. They can hold on to things you've already deleted. macOS doesn't say how big they are, and clears them by itself."
        }

        public static let systemData = "macOS calls some of this System Data in its Storage settings, and gives itself a line of its own. Its figure also takes in things from your home folder, such as caches and logs, and the bins look after many of those."
        public static let upTo = "Sizes are space used on disk. Copies that share their storage (APFS clones) count in full, so totals are up to this much."
        public static let simulators = "Remove simulators in Xcode, not by hand: Window › Devices and Simulators, then right-click a device and choose Delete."
        public static let note = "I don't know what this is. You do."
    }
}
