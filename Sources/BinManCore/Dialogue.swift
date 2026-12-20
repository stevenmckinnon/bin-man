import Foundation

// MARK: - The pieces

/// Something a reply asks the app to do. The app interprets it; nothing here touches a file. Anything
/// that moves things goes through the app's usual path (collection always via its confirmation).
public enum ReplyAction: Hashable, Sendable {
    case selectBin(String)
    /// The toolbar's "Put out everything safe".
    case putOutSafe
    /// Everything in one safe bin ("Select all").
    case putOutBin(String)
    /// Opens the kerb review.
    case reviewKerb
    /// Asks the collection question. Never collects by itself.
    case collect
    case putBackLast
    /// Opens the chat and asks head office.
    case ask(Question)
    case openSettings(SettingsPage)
    case openShelf
    case rescan
    case showBiggestBin
    /// No more replies this session.
    case snooze
    case dismiss
    /// The game (his secret). Offered rarely, in the chat menu.
    case playGame
    /// Opens the Memory panel. Quits nothing: quitting is always the user's own click on an app.
    case showMemory
    /// Opens the weigh-in ("What's eating my disk?").
    case showWeighIn
    /// Opens the update Sparkle found (its window, with the release notes). Installs nothing by itself.
    case showUpdate
    /// Opens What's New for the version that's running.
    case showWhatsNew
}

/// A question for head office: what's sent, and what the transcript shows.
public struct Question: Hashable, Sendable {
    public let prompt: String
    public let display: String
    public init(prompt: String, display: String) {
        self.prompt = prompt
        self.display = display
    }
}

/// Settings tabs a reply can open (mirrors the app's tabs).
public enum SettingsPage: String, Hashable, Sendable {
    case binDay, keepList, scanning, headOffice, general
}

/// The short chats he'll have when you've time for one.
public enum SmallTalk: String, CaseIterable, Hashable, Sendable {
    case round, seagulls, derivedData, vest, twentyYears, headOffice, tips, thisWeek
}

/// Where a reply leads: another line from him.
public enum Topic: Hashable, Sendable {
    /// "What about?" with a couple of small-talk topics.
    case chatMenu
    /// "Anything need doing?": the most useful thing right now.
    case anythingToDo
    /// After a put-back: how to stop it being suggested again.
    case keepTip
    /// What a bin is, in plain words.
    case explainBin(String)
    /// One node of a small-talk tree. Node 0 is where it starts.
    case smallTalk(SmallTalk, Int)
}

/// Something you can say back. `label` is what you say: short and plain.
public struct Reply: Hashable, Sendable, Identifiable {
    /// Stable, for tests, the smoke run and telling "Not now" apart.
    public let id: String
    public let label: String
    public let action: ReplyAction?
    public let next: Topic?

    public init(_ id: String, _ label: String, action: ReplyAction? = nil, next: Topic? = nil) {
        self.id = id
        self.label = label
        self.action = action
        self.next = next
    }

    /// The "not now" kind: counted, and turned into "stop asking" after a couple.
    public var isNotNow: Bool { id == Reply.notNowID }
    static let notNowID = "notNow"
}

/// A line he says, and up to three replies.
public struct DialogueLine: Hashable, Sendable {
    public let text: String
    public let replies: [Reply]
    public init(text: String, replies: [Reply]) {
        self.text = text
        self.replies = Array(replies.prefix(Dialogue.maxReplies))
    }
}

/// What just happened, for deciding which replies make sense after his line about it.
public enum DialogueEvent: Hashable, Sendable {
    /// A look round finished (not a quiet rescan).
    case scanFinished
    /// First sight this session of a bin over 5 GB.
    case bigBin(String)
    /// Things on the kerb and bin day far off (or not set).
    case kerbWaiting
    /// Bin day, with things on the kerb, and he's waiting to be asked.
    case binDayToday
    case collected
    case putBack
    case poked
    /// Nothing's happened for a while.
    case idle
    /// Memory pressure turned tight while the window was open (once an episode: `MemoryEpisodes`).
    case memoryTight
    /// A newer version is out and waiting (Sparkle found it).
    case updateFound
    /// The first launch after an update.
    case updated

    /// For "offer this kind at most once a session".
    public var kind: String {
        switch self {
        case .scanFinished: "scan"
        case .bigBin(let id): "big-\(id)"
        case .kerbWaiting: "kerb"
        case .binDayToday: "binday"
        case .collected: "collected"
        case .putBack: "putback"
        case .poked: "poked"
        case .idle: "idle"
        case .memoryTight: "memory"
        case .updateFound: "update"
        case .updated: "updated"
        }
    }
}

/// Everything the provider needs to know, as plain values. The app builds one from its stores.
public struct Situation: Sendable {
    public struct Bin: Sendable, Equatable {
        public let id: String
        public let name: String
        public let bytes: Int64
        public let safety: Safety
        public let isTrash: Bool
        /// What in it isn't on the kerb yet.
        public let bytesNotOut: Int64
        public init(id: String, name: String, bytes: Int64, safety: Safety, isTrash: Bool = false, bytesNotOut: Int64? = nil) {
            self.id = id
            self.name = name
            self.bytes = bytes
            self.safety = safety
            self.isTrash = isTrash
            self.bytesNotOut = bytesNotOut ?? bytes
        }
    }

    /// A single thing from the scan, for small talk.
    public struct Item: Sendable, Equatable {
        public let name: String
        public let bytes: Int64
        public let modified: Date?
        public init(name: String, bytes: Int64, modified: Date?) {
            self.name = name
            self.bytes = bytes
            self.modified = modified
        }
    }

    public var bins: [Bin] = []
    public var kerbCount = 0
    public var kerbBytes: Int64 = 0
    public var canPutBack = false
    public var binDayOn = false
    /// Days to the next collection, 0 for today. Nil when bin day is off.
    public var daysToBinDay: Int?
    public var headOfficeAvailable = false
    public var headOfficeBusy = false
    /// Scanning, collecting, putting back or emptying the skip.
    public var busy = false
    public var lifetimeBytes: Int64 = 0
    public var lifetimeHauls = 0
    public var lastCollection: Date?
    public var biggestItem: Item?
    public var oldestItem: Item?
    /// Small talk already had this session, so the menu never offers it twice.
    public var talkedAbout: Set<SmallTalk> = []
    /// "Not now"s this session.
    public var dismissals = 0
    /// The game can start now (no welcome, collection or question in the way).
    public var gameAvailable = false
    /// "Fancy a game?" has been offered this session already.
    public var gameOffered = false
    public var now = Date()

    public init() {}

    public var scanBins: [Bin] { bins.filter { !$0.isTrash } }
    public var totalBytes: Int64 { scanBins.reduce(0) { $0 + $1.bytes } }
    /// Safe stuff still to put out.
    public var safeNotOut: Int64 { scanBins.filter { $0.safety == .safe }.reduce(0) { $0 + $1.bytesNotOut } }
    public var biggestBin: Bin? { bins.filter { $0.bytes > 0 }.max { $0.bytes < $1.bytes } }
    public func bin(_ id: String) -> Bin? { bins.first { $0.id == id } }
}

/// What he remembers about replies within a session.
public struct DialogueSession: Sendable, Equatable {
    public var snoozed = false
    public var talkedAbout: Set<SmallTalk> = []
    public var dismissals = 0
    /// Event kinds already offered (some are once a session).
    public var offered: Set<String> = []
    public var lastOffered: Date?
    public init() {}
}

// MARK: - The provider

/// Decides what you can say back to him, and what he says next. Pure: the same situation gives the
/// same replies (only his wording varies, through `Lines`). Every reply it offers is valid for the
/// situation it was given, and `stillValid` checks again at the moment one is clicked.
public enum Dialogue {
    public static let maxReplies = 3
    /// Longest reply label: it's what *you* say, on a small button.
    public static let labelLimit = 22
    /// How long replies wait for an answer before he gives up on them.
    public static let expiry: TimeInterval = 30
    /// A big bin is one worth wincing at.
    public static let bigBinBytes: Int64 = 5_000_000_000
    /// Bins whose contents are personal: head office is worth asking about them.
    public static let unexplainedBins: Set<String> = ["downloads", "bigfiles", "backups", CleanupCategory.movedOutID, CleanupCategory.droppedID]
    static let lotBytes: Int64 = 1_000_000_000
    static let tinyBytes: Int64 = 50_000_000

    // MARK: When

    /// Whether to offer replies at all. He doesn't nag: some events are once a session, the idle chat
    /// is rare, and nothing is offered over a find, a proposal or the welcome, or once snoozed.
    public static func shouldOffer(_ event: DialogueEvent, session: DialogueSession, enabled: Bool, blocked: Bool,
                                   now: Date = Date()) -> Bool {
        guard enabled, !blocked, !session.snoozed else { return false }
        switch event {
        case .poked, .bigBin, .collected, .putBack:
            return true
        case .memoryTight:
            // How often is decided by the pressure episode, not here: at most once an episode.
            return true
        case .scanFinished:
            // Every look round you asked for, but not twice inside a couple of minutes.
            guard let last = session.lastOffered else { return true }
            return now.timeIntervalSince(last) > 120 || !session.offered.contains(event.kind)
        case .kerbWaiting, .binDayToday, .idle, .updateFound, .updated:
            return !session.offered.contains(event.kind)
        }
    }

    // MARK: What

    /// The replies to offer after his line about `event`. Already filtered for validity.
    public static func replies(for event: DialogueEvent, in s: Situation) -> [Reply] {
        var out: [Reply] = []
        switch event {
        case .scanFinished:
            let total = s.totalBytes
            if total < tinyBytes {
                if !s.talkedAbout.contains(.tips) { out.append(Reply("tips", "Any tidy tips?", next: .smallTalk(.tips, 0))) }
                if !s.binDayOn { out.append(Reply("setBinDay", "Set a bin day", action: .openSettings(.binDay))) }
                // Little to bin, but the space went somewhere.
                if out.count < 2 { out.append(weighIn) }
            } else if s.safeNotOut >= lotBytes || total >= bigBinBytes {
                out.append(Reply("putOutSafe", "Put out the safe stuff", action: .putOutSafe))
                out.append(Reply("biggest", "Show me the biggest", action: .showBiggestBin))
            } else if s.safeNotOut > 0 {
                out.append(Reply("putOutSafe", "Put the crumbs out", action: .putOutSafe))
            } else {
                out.append(Reply("biggest", "Show me the biggest", action: .showBiggestBin))
            }
            out.append(notNow(s, "Not now"))

        case .bigBin(let id):
            guard let bin = s.bin(id) else { break }
            if unexplainedBins.contains(id), s.headOfficeAvailable {
                out.append(Reply("ask", "Ask head office", action: .ask(question(about: bin))))
            } else {
                out.append(Reply("explain", "What's in it?", next: .explainBin(id)))
            }
            if bin.safety == .safe, !bin.isTrash {
                out.append(Reply("putOutBin", "Put it all out", action: .putOutBin(id)))
            }
            out.append(notNow(s, "Leave it for now"))

        case .kerbWaiting:
            out.append(Reply("collect", "Collect now, then", action: .collect))
            if s.binDayOn {
                out.append(Reply("review", "Show me the kerb", action: .reviewKerb))
                out.append(notNow(s, "Wait for bin day"))
            } else {
                out.append(Reply("setBinDay", "Set a bin day", action: .openSettings(.binDay)))
                out.append(notNow(s, "Not now"))
            }

        case .binDayToday:
            out.append(Reply("collect", "Collect now", action: .collect))
            out.append(Reply("review", "Show me the kerb", action: .reviewKerb))
            out.append(notNow(s, "Next week, then"))

        case .collected:
            out.append(Reply("putBack", "Put it back", action: .putBackLast))
            if !s.binDayOn { out.append(Reply("setBinDay", "Set a bin day", action: .openSettings(.binDay))) }
            out.append(notNow(s, "Lovely, ta"))

        case .putBack:
            out.append(Reply("keepTip", "How do I stop that?", next: .keepTip))
            out.append(notNow(s, "No harm done"))

        case .poked:
            out.append(Reply("chat", "Got a minute?", next: .chatMenu))
            out.append(Reply("todo", "Anything need doing?", next: .anythingToDo))
            out.append(notNow(s, "Sorry, carry on"))

        case .memoryTight:
            out.append(Reply("showMemory", "Show me", action: .showMemory))
            out.append(notNow(s, "Not now"))

        case .updateFound:
            out.append(Reply("showUpdate", "Show me", action: .showUpdate))
            out.append(notNow(s, "Later"))

        case .updated:
            out.append(Reply("whatsNew", "What's new?", action: .showWhatsNew))
            out.append(notNow(s, "Lovely"))

        case .idle:
            out.append(Reply("chat", "Go on then", next: .chatMenu))
            out.append(Reply(Reply.notNowID, "Not now", action: .dismiss))
            out.append(Reply("snooze", "Stop asking", action: .snooze))
        }
        return valid(out, in: s)
    }

    /// His line after a reply that leads somewhere, with its own replies (already filtered).
    public static func line(for topic: Topic, in s: Situation) -> DialogueLine {
        let built: DialogueLine
        switch topic {
        case .chatMenu:
            let left = SmallTalk.allCases.filter { !s.talkedAbout.contains($0) }
            if left.isEmpty {
                built = DialogueLine(text: Voice.Talk.talkedOut, replies: [])
            } else {
                var picks = menuPicks(left, in: s).map { Reply("talk.\($0.rawValue)", menuLabel($0), next: .smallTalk($0, 0)) }
                // Once a session, from the second chat on, the game takes the second topic's place.
                if offersGame(in: s), !picks.isEmpty { picks = [picks[0], Reply(gameReplyID, "Fancy a game?", action: .playGame)] }
                built = DialogueLine(text: Voice.Talk.menu, replies: picks + [Reply("endChat", "Never mind", action: .dismiss)])
            }

        case .anythingToDo:
            built = anythingToDo(s)

        case .keepTip:
            built = DialogueLine(text: Voice.Talk.keepTip, replies: [Reply("endChat", "Got it", action: .dismiss)])

        case .explainBin(let id):
            var replies: [Reply] = []
            if let bin = s.bin(id), bin.safety == .safe, !bin.isTrash {
                replies.append(Reply("putOutBin", "Put it all out", action: .putOutBin(id)))
            }
            replies.append(Reply("endChat", "Fair enough", action: .dismiss))
            built = DialogueLine(text: Voice.Talk.explain(binID: id), replies: replies)

        case .smallTalk(let talk, let node):
            built = smallTalk(talk, node: node, in: s)
        }
        return DialogueLine(text: built.text, replies: valid(built.replies, in: s))
    }

    // MARK: Validity

    /// Whether `action` makes sense right now. Used to filter offers and again when one is clicked.
    public static func isValid(_ action: ReplyAction, in s: Situation) -> Bool {
        switch action {
        case .selectBin(let id): return s.bin(id) != nil
        case .putOutSafe: return !s.busy && s.safeNotOut > 0
        case .putOutBin(let id):
            guard let bin = s.bin(id) else { return false }
            return !s.busy && bin.safety == .safe && !bin.isTrash && bin.bytesNotOut > 0
        case .reviewKerb: return s.kerbCount > 0
        case .collect: return !s.busy && s.kerbCount > 0
        case .putBackLast: return !s.busy && s.canPutBack
        case .ask: return s.headOfficeAvailable && !s.headOfficeBusy
        case .openSettings, .openShelf, .snooze, .dismiss: return true
        case .rescan: return !s.busy
        case .showBiggestBin: return s.biggestBin != nil
        case .playGame: return !s.busy && s.gameAvailable
        case .showMemory, .showWeighIn, .showUpdate, .showWhatsNew: return true
        }
    }

    /// The game reply's id, so the app can tell it's been offered.
    public static let gameReplyID = "game"

    /// "Fancy a game?" in the chat menu: rarely. Once a session, never on the first chat, and only
    /// when it could start.
    public static func offersGame(in s: Situation) -> Bool {
        !s.gameOffered && !s.talkedAbout.isEmpty && s.gameAvailable && !s.busy
    }

    /// A reply clicked now: is it still something he'd offer? Stale ones are refused.
    public static func stillValid(_ reply: Reply, in s: Situation) -> Bool {
        if let action = reply.action, !isValid(action, in: s) { return false }
        if case .smallTalk(let talk, 0)? = reply.next, s.talkedAbout.contains(talk) { return false }
        return reply.action != nil || reply.next != nil
    }

    static func valid(_ replies: [Reply], in s: Situation) -> [Reply] {
        Array(replies.filter { stillValid($0, in: s) }.prefix(maxReplies))
    }

    static let weighIn = Reply("weighIn", "What's eating my disk?", action: .showWeighIn)

    /// "Not now", or once you've said it twice, a way to make him stop asking.
    static func notNow(_ s: Situation, _ label: String) -> Reply {
        s.dismissals >= 2 ? Reply("snooze", "Stop asking for now", action: .snooze)
            : Reply(Reply.notNowID, label, action: .dismiss)
    }

    static func question(about bin: Situation.Bin) -> Question {
        Question(prompt: "What's in my \"\(bin.name)\" bin (\(bin.bytes.bytesString))? Have a look and tell me what's worth keeping and what could go.",
                 display: "What's in \(bin.name)?")
    }

    // MARK: Small talk

    static func menuLabel(_ t: SmallTalk) -> String {
        switch t {
        case .round: "How's the round?"
        case .seagulls: "What about seagulls?"
        case .derivedData: "DerivedData, eh?"
        case .vest: "Nice vest."
        case .twentyYears: "Twenty years, really?"
        case .headOffice: "Who's head office?"
        case .tips: "Any tidy tips?"
        case .thisWeek: "Found anything good?"
        }
    }

    /// Two topics: whatever the situation makes interesting first, then the rest in a turning order.
    static func menuPicks(_ left: [SmallTalk], in s: Situation) -> [SmallTalk] {
        var preferred: [SmallTalk] = []
        if s.totalBytes >= tinyBytes { preferred.append(.tips) }
        if s.lifetimeHauls > 0 { preferred.append(.round) }
        if s.biggestItem != nil || s.oldestItem != nil { preferred.append(.thisWeek) }
        if (s.bin("xcode")?.bytes ?? 0) > lotBytes { preferred.append(.derivedData) }
        let turn = s.talkedAbout.count
        let rest = left.indices.map { left[($0 + turn) % left.count] }
        var picks: [SmallTalk] = []
        for t in preferred + rest where left.contains(t) && !picks.contains(t) {
            picks.append(t)
            if picks.count == 2 { break }
        }
        return picks
    }

    /// The way out at the end of a chat: another topic (if there's one left), or back to work.
    static func closing(_ s: Situation, after talk: SmallTalk) -> [Reply] {
        var out: [Reply] = []
        if SmallTalk.allCases.contains(where: { $0 != talk && !s.talkedAbout.contains($0) }) {
            out.append(Reply("more", "Something else?", next: .chatMenu))
        }
        out.append(Reply("endChat", "Back to work", action: .dismiss))
        return out
    }

    /// Every chat is a small tree: node 0, one or two branches, then a way out. Nothing points
    /// back up a tree, so every path ends within three of his lines.
    static func smallTalk(_ talk: SmallTalk, node: Int, in s: Situation) -> DialogueLine {
        let T = Voice.Talk.self
        let end = closing(s, after: talk)
        // Every line has a way out: the openers get "Never mind" when there's room for it.
        func line(_ text: String, _ replies: [Reply]) -> DialogueLine {
            let out = replies.contains { $0.action == .dismiss } || replies.count >= maxReplies ? replies
                : replies + [Reply("endChat", "Never mind", action: .dismiss)]
            return DialogueLine(text: text, replies: out)
        }
        func to(_ id: String, _ label: String, _ n: Int) -> Reply { Reply("\(talk.rawValue).\(id)", label, next: .smallTalk(talk, n)) }

        switch (talk, node) {
        case (.round, 0):
            return line(T.round(lifetime: s.lifetimeBytes, hauls: s.lifetimeHauls, last: s.lastCollection, now: s.now),
                        [to("biggest", "Biggest bin?", 1), to("well", "Keep it up", 2)])
        case (.round, 1):
            let biggest = s.biggestBin
            return line(T.roundBiggest(name: biggest?.name, bytes: biggest?.bytes ?? 0),
                        (biggest != nil ? [Reply("round.show", "Show me, then", action: .showBiggestBin)] : []) + end)
        case (.round, _):
            return line(T.roundThanks, end)

        case (.seagulls, 0):
            return line(T.seagulls, [to("bad", "Are they that bad?", 1), to("like", "I like seagulls", 2)])
        case (.seagulls, 1):
            return line(T.seagullsBad, end)
        case (.seagulls, _):
            return line(T.seagullsLike, end)

        case (.derivedData, 0):
            return line(T.derivedData, [to("safe", "Is it safe to bin?", 1), to("big", "Why so big?", 2)])
        case (.derivedData, 1):
            return line(T.derivedDataSafe, end)
        case (.derivedData, _):
            return line(T.derivedDataBig, end)

        case (.vest, 0):
            return line(T.vest, [to("shell", "And the shell?", 1), to("smart", "Very smart", 2)])
        case (.vest, 1):
            return line(T.shell, end)
        case (.vest, _):
            return line(T.vestSafety, end)

        case (.twentyYears, 0):
            return line(T.twentyYears, [to("changed", "What's changed?", 1), to("bored", "Ever get bored?", 2)])
        case (.twentyYears, 1):
            return line(T.twentyYearsChanged, end)
        case (.twentyYears, _):
            return line(T.twentyYearsBored, end)

        case (.headOffice, 0):
            // Ask it something when it's there; how to set it up when it isn't.
            let second = s.headOfficeAvailable
                ? Reply("headOffice.ask", "Ask it something", action: .ask(Question(
                    prompt: "What's taking up the most space on my Mac, and what could safely go?",
                    display: "What's taking up the most space?")))
                : to("setup", "How do I set it up?", 2)
            return line(T.headOffice, [to("see", "What can it see?", 1), second])
        case (.headOffice, 1):
            return line(T.headOfficeSees, end)
        case (.headOffice, _):
            return line(T.headOfficeSetup, end)

        case (.tips, 0):
            return line(T.tip(forBin: s.biggestBin?.id), [to("more", "Another one?", 1), Reply("endChat", "Ta, noted", action: .dismiss)])
        case (.tips, _):
            return line(T.generalTip(binDayOn: s.binDayOn), end)

        case (.thisWeek, 0):
            if let big = s.biggestItem {
                let more = s.oldestItem.map { $0 != big } ?? false
                return line(T.weekBiggest(name: big.name, bytes: big.bytes), more ? [to("older", "Anything older?", 1)] + end : end)
            }
            if let old = s.oldestItem { return line(T.weekOldest(name: old.name, modified: old.modified, now: s.now), end) }
            return line(T.weekQuiet, end)
        case (.thisWeek, _):
            if let old = s.oldestItem { return line(T.weekOldest(name: old.name, modified: old.modified, now: s.now), end) }
            return line(T.weekQuiet, end)
        }
    }

    /// "Anything need doing?": the one most useful thing.
    static func anythingToDo(_ s: Situation) -> DialogueLine {
        let T = Voice.Talk.self
        let later = Reply("endChat", "Later", action: .dismiss)
        if s.binDayOn, s.daysToBinDay == 0, s.kerbCount > 0 {
            return DialogueLine(text: T.todoBinDay(count: s.kerbCount, bytes: s.kerbBytes),
                                replies: [Reply("collect", "Collect now", action: .collect), later])
        }
        if s.kerbCount > 0 {
            return DialogueLine(text: T.todoKerb(count: s.kerbCount, bytes: s.kerbBytes),
                                replies: [Reply("review", "Show me the kerb", action: .reviewKerb),
                                          Reply("collect", "Collect now", action: .collect), later])
        }
        if s.safeNotOut >= tinyBytes {
            return DialogueLine(text: T.todoSafe(s.safeNotOut),
                                replies: [Reply("putOutSafe", "Put it out", action: .putOutSafe), later])
        }
        if !s.binDayOn {
            return DialogueLine(text: T.todoNoBinDay,
                                replies: [Reply("setBinDay", "Set a bin day", action: .openSettings(.binDay)), weighIn, later])
        }
        return DialogueLine(text: T.todoNothing, replies: [weighIn, Reply("endChat", "Fair enough", action: .dismiss)])
    }
}
