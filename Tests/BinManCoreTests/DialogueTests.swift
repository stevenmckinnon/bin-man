import Foundation
import Testing
@testable import BinManCore

@Suite(.serialized) struct DialogueTests {
    static let binIDs = ["caches", "logs", "xcode", "packages", "downloads", "bigfiles", "backups", "trash", CleanupCategory.droppedID]

    static func bins(_ fill: Int) -> [Situation.Bin] {
        let safety: [String: Safety] = ["caches": .safe, "logs": .safe, "xcode": .safe, "packages": .safe, "downloads": .review,
                                        "bigfiles": .review, "backups": .caution, "trash": .caution, CleanupCategory.droppedID: .review]
        let sizes: [Int64] = [0, 30_000_000, 700_000_000, 9_000_000_000, .max / 32]
        return binIDs.enumerated().map { i, id in
            let bytes = fill == 0 ? 0 : sizes[(i + fill) % sizes.count]
            return Situation.Bin(id: id, name: String(repeating: "Long bin name ", count: i % 3 + 1), bytes: bytes,
                                 safety: safety[id] ?? .review, isTrash: id == "trash", bytesNotOut: fill == 3 ? 0 : bytes)
        }
    }

    /// A broad sweep of situations: empty and full streets, kerbs, bin days, head office, busy, a
    /// session that's said "not now" a lot, one that's talked about everything.
    static func situations() -> [Situation] {
        var out: [Situation] = []
        let long = String(repeating: "final FINAL ", count: 12) + "v2.mov"
        for fill in 0...4 {
            for kerb in [0, 7] {
                for putBack in [false, true] {
                    for days in [nil, 0, 1, 5] as [Int?] {
                        for headOffice in [false, true] {
                            for busy in [false, true] {
                                var s = Situation()
                                s.bins = bins(fill)
                                s.kerbCount = kerb
                                s.kerbBytes = kerb == 0 ? 0 : 3_000_000_000
                                s.canPutBack = putBack
                                s.binDayOn = days != nil
                                s.daysToBinDay = days
                                s.headOfficeAvailable = headOffice
                                s.headOfficeBusy = headOffice && busy
                                s.busy = busy
                                s.lifetimeBytes = putBack ? .max / 4 : 0
                                s.lifetimeHauls = putBack ? 12 : 0
                                s.lastCollection = putBack ? Date().addingTimeInterval(-86_400 * Double(fill * 9)) : nil
                                if fill > 0 {
                                    s.biggestItem = .init(name: long, bytes: .max / 8, modified: nil)
                                    s.oldestItem = .init(name: "a", bytes: 1, modified: Date(timeIntervalSince1970: 0))
                                }
                                s.dismissals = busy ? 3 : 0
                                s.talkedAbout = fill == 4 ? Set(SmallTalk.allCases) : fill == 2 ? [.tips, .round] : []
                                out.append(s)
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    static var events: [DialogueEvent] {
        [.scanFinished, .kerbWaiting, .binDayToday, .collected, .putBack, .poked, .idle, .updateFound, .updated] + binIDs.map { .bigBin($0) } + [.bigBin("nope")]
    }

    static var allTopics: [Topic] {
        [.chatMenu, .anythingToDo, .keepTip] + binIDs.map { .explainBin($0) }
            + SmallTalk.allCases.flatMap { t in (0...2).map { .smallTalk(t, $0) } }
    }

    static func checkReplies(_ replies: [Reply], in s: Situation, _ context: String) {
        #expect(replies.count <= Dialogue.maxReplies, "\(context): \(replies.count) replies")
        #expect(Set(replies.map(\.id)).count == replies.count, "\(context): duplicate ids \(replies.map(\.id))")
        #expect(Set(replies.map(\.label)).count == replies.count, "\(context): duplicate labels")
        for r in replies {
            #expect(r.label.count <= Dialogue.labelLimit, "\(context): label too long: \(r.label)")
            #expect(!r.label.isEmpty && r.label.first?.isUppercase == true, "\(context): label \(r.label)")
            #expect(r.action != nil || r.next != nil, "\(context): \(r.id) goes nowhere")
            #expect(Dialogue.stillValid(r, in: s), "\(context): offered an invalid reply \(r.id)")
            if let a = r.action { #expect(Dialogue.isValid(a, in: s), "\(context): \(a) invalid") }
        }
    }

    @Test func everySituationOffersOnlyValidReplies() {
        for (i, s) in Self.situations().enumerated() {
            for event in Self.events {
                let replies = Dialogue.replies(for: event, in: s)
                Self.checkReplies(replies, in: s, "situation \(i) \(event)")
                for r in replies { if let next = r.next { Self.checkReplies(Dialogue.line(for: next, in: s).replies, in: s, "\(event) → \(next)") } }
            }
            for topic in Self.allTopics {
                let line = Dialogue.line(for: topic, in: s)
                Self.checkReplies(line.replies, in: s, "situation \(i) \(topic)")
                // A graceful way out of every line that asks something.
                if !line.replies.isEmpty {
                    #expect(line.replies.contains { $0.action == .dismiss || $0.action == .snooze },
                            "\(topic): no way out")
                }
            }
        }
    }

    @Test func everyLineFitsTheBubble() {
        let captured = Lines.capturing {
            for s in Self.situations() {
                for topic in Self.allTopics { _ = Dialogue.line(for: topic, in: s) }
            }
            _ = Voice.fancyAChat; _ = Voice.replyDismissed; _ = Voice.replySnoozed; _ = Voice.replyStale
        }
        #expect(captured.count > 100)
        for (key, options) in captured {
            for line in options { VoiceTests.check(line, limit: Voice.bubbleLimit, key: key) }
        }
    }

    /// Every small-talk tree: nothing points back up it, every path ends within three of his lines,
    /// and every node has a way out.
    @Test func smallTalkTreesAreFiniteWithAWayOut() {
        let s = Self.situations()[200]
        for talk in SmallTalk.allCases {
            var seen = Set<Int>()
            func walk(_ node: Int, depth: Int) {
                #expect(depth <= 3, "\(talk) is deeper than three lines")
                #expect(seen.insert(node).inserted || depth > 0, "\(talk) loops at \(node)")
                let line = Dialogue.line(for: .smallTalk(talk, node), in: s)
                #expect(line.replies.contains { $0.action == .dismiss }, "\(talk) node \(node) has no way out")
                for r in line.replies {
                    if case .smallTalk(let t, let n)? = r.next {
                        #expect(t == talk, "\(talk) jumps to \(t)")
                        #expect(n > node, "\(talk) goes back up from \(node) to \(n)")
                        walk(n, depth: depth + 1)
                    }
                }
            }
            walk(0, depth: 1)
        }
    }

    /// A whole session of chatting, every branch taken, as the app does it: entering a chat marks it
    /// had. No state is ever reached again from itself (so it always ends), and the menu is never
    /// offered with nothing left to talk about.
    @Test func chattingAlwaysEnds() {
        struct State: Hashable { let topic: Topic; let talked: Set<SmallTalk> }
        var done = Set<State>(), onPath = Set<State>()
        var base = Self.situations()[300]
        func explore(_ state: State) {
            #expect(!onPath.contains(state), "a chat loops back to \(state.topic)")
            guard !onPath.contains(state), !done.contains(state) else { return }
            onPath.insert(state)
            var talked = state.talked
            if case .smallTalk(let t, 0) = state.topic { talked.insert(t) }
            base.talkedAbout = talked
            for r in Dialogue.line(for: state.topic, in: base).replies {
                guard let next = r.next else { continue }
                if case .chatMenu = next { #expect(talked.count < SmallTalk.allCases.count, "menu offered with nothing left") }
                explore(State(topic: next, talked: talked))
            }
            onPath.remove(state)
            done.insert(state)
        }
        explore(State(topic: .chatMenu, talked: []))
        #expect(done.count > 50)
        // Talked out: the menu says so and offers nothing.
        var s = Situation()
        s.talkedAbout = Set(SmallTalk.allCases)
        #expect(Dialogue.line(for: .chatMenu, in: s).replies.isEmpty)
    }

    @Test func repliesMapToTheRightActions() {
        var s = Situation()
        s.bins = [.init(id: "caches", name: "App caches", bytes: 8_000_000_000, safety: .safe),
                  .init(id: "bigfiles", name: "Big old files", bytes: 12_000_000_000, safety: .review)]
        let scan = Dialogue.replies(for: .scanFinished, in: s)
        #expect(scan.map(\.action) == [.putOutSafe, .showBiggestBin, .dismiss])

        s.headOfficeAvailable = true
        let big = Dialogue.replies(for: .bigBin("bigfiles"), in: s)
        guard case .ask(let q)? = big.first?.action else { Issue.record("no ask: \(big)"); return }
        #expect(q.display.contains("Big old files") && q.prompt.contains("12"))
        #expect(!big.contains { $0.action == .putOutBin("bigfiles") }, "a review bin is never put out wholesale")
        let caches = Dialogue.replies(for: .bigBin("caches"), in: s)
        #expect(caches.map(\.action).contains(.putOutBin("caches")))
        #expect(caches.first?.next == .explainBin("caches"))

        s.kerbCount = 3
        s.canPutBack = true
        #expect(Dialogue.replies(for: .collected, in: s).map(\.action) == [.putBackLast, .openSettings(.binDay), .dismiss])
        s.binDayOn = true
        s.daysToBinDay = 0
        #expect(Dialogue.replies(for: .binDayToday, in: s).map(\.action) == [.collect, .reviewKerb, .dismiss])
        #expect(Dialogue.replies(for: .kerbWaiting, in: s).first?.action == .collect)
        #expect(Dialogue.line(for: .anythingToDo, in: s).replies.first?.action == .collect)
        #expect(Dialogue.replies(for: .putBack, in: s).first?.next == .keepTip)
        #expect(Dialogue.replies(for: .idle, in: s).map(\.id) == ["chat", "notNow", "snooze"])
        #expect(Dialogue.replies(for: .poked, in: s).first?.next == .chatMenu)

        // Nothing to put back: never offered.
        s.canPutBack = false
        #expect(!Dialogue.replies(for: .collected, in: s).contains { $0.action == .putBackLast })
        // Nothing found: no "put out" anywhere.
        var empty = Situation()
        empty.bins = [.init(id: "caches", name: "App caches", bytes: 0, safety: .safe)]
        #expect(!Dialogue.replies(for: .scanFinished, in: empty).contains { $0.action == .putOutSafe || $0.action == .showBiggestBin })
    }

    @Test func staleRepliesAreRefused() {
        var s = Situation()
        s.bins = [.init(id: "caches", name: "App caches", bytes: 8_000_000_000, safety: .safe)]
        s.kerbCount = 2
        s.canPutBack = true
        s.headOfficeAvailable = true
        let collect = Reply("collect", "Collect now", action: .collect)
        let putBack = Reply("putBack", "Put it back", action: .putBackLast)
        let ask = Reply("ask", "Ask head office", action: .ask(Question(prompt: "p", display: "d")))
        let safe = Reply("putOutSafe", "Put it out", action: .putOutSafe)
        let talk = Reply("talk.seagulls", "What about seagulls?", next: .smallTalk(.seagulls, 0))
        for r in [collect, putBack, ask, safe, talk] { #expect(Dialogue.stillValid(r, in: s)) }

        var later = s
        later.kerbCount = 0
        later.canPutBack = false
        later.headOfficeBusy = true
        later.bins = [.init(id: "caches", name: "App caches", bytes: 8_000_000_000, safety: .safe, bytesNotOut: 0)]
        later.talkedAbout = [.seagulls]
        for r in [collect, putBack, ask, safe, talk] { #expect(!Dialogue.stillValid(r, in: later), "\(r.id) should be stale") }

        var collecting = s
        collecting.busy = true
        #expect(!Dialogue.stillValid(collect, in: collecting) && !Dialogue.stillValid(putBack, in: collecting))
        #expect(!Dialogue.stillValid(Reply("x", "Nowhere"), in: s), "a reply that does nothing is never valid")
    }

    @Test func heDoesntNag() {
        var session = DialogueSession()
        #expect(Dialogue.shouldOffer(.idle, session: session, enabled: true, blocked: false))
        #expect(!Dialogue.shouldOffer(.idle, session: session, enabled: false, blocked: false), "the setting is off")
        #expect(!Dialogue.shouldOffer(.poked, session: session, enabled: true, blocked: true), "a find or card is up")
        session.offered = ["idle", "kerb", "binday"]
        for e in [DialogueEvent.idle, .kerbWaiting, .binDayToday] {
            #expect(!Dialogue.shouldOffer(e, session: session, enabled: true, blocked: false), "\(e) is once a session")
        }
        session.offered.insert("scan")
        session.lastOffered = Date()
        #expect(!Dialogue.shouldOffer(.scanFinished, session: session, enabled: true, blocked: false), "not twice in two minutes")
        #expect(Dialogue.shouldOffer(.scanFinished, session: session, enabled: true, blocked: false, now: Date().addingTimeInterval(200)))
        session.snoozed = true
        for e in Self.events { #expect(!Dialogue.shouldOffer(e, session: session, enabled: true, blocked: false)) }

        // After two "not now"s, "not now" becomes "stop asking".
        var s = Situation()
        s.dismissals = 2
        let replies = Dialogue.replies(for: .putBack, in: s)
        #expect(replies.contains { $0.action == .snooze } && !replies.contains { $0.isNotNow })
    }

    @Test func menuOffersFreshTopicsFirstAndRelevantOnes() {
        var s = Situation()
        s.bins = [.init(id: "xcode", name: "Xcode", bytes: 9_000_000_000, safety: .safe)]
        s.lifetimeHauls = 3
        s.lifetimeBytes = 5_000_000_000
        let menu = Dialogue.line(for: .chatMenu, in: s).replies
        #expect(menu.count == 3 && menu.last?.action == .dismiss)
        #expect(menu.first?.next == .smallTalk(.tips, 0), "with things found, tips come first")
        s.talkedAbout = [.tips, .round, .thisWeek, .derivedData, .seagulls, .vest]
        let left = Dialogue.line(for: .chatMenu, in: s).replies.compactMap { r -> SmallTalk? in
            if case .smallTalk(let t, 0)? = r.next { t } else { nil }
        }
        #expect(Set(left) == [.twentyYears, .headOffice])
    }

    @Test func tipsAreAboutWhatTheScanFound() {
        var s = Situation()
        s.bins = [.init(id: "downloads", name: "Old downloads", bytes: 4_000_000_000, safety: .review)]
        let options = Lines.capturing { _ = Dialogue.line(for: .smallTalk(.tips, 0), in: s) }.flatMap(\.options)
        #expect(options.allSatisfy { $0.contains("installer") })
        s.bins = [.init(id: "xcode", name: "Xcode", bytes: 4_000_000_000, safety: .safe)]
        #expect(Lines.capturing { _ = Dialogue.line(for: .smallTalk(.tips, 0), in: s) }.flatMap(\.options).allSatisfy { $0.contains("DerivedData") })
    }

    @Test func theRoundUsesRealStats() {
        var s = Situation()
        s.lifetimeBytes = 12_300_000_000
        s.lifetimeHauls = 4
        s.lastCollection = Date().addingTimeInterval(-86_400 * 3)
        let options = Lines.capturing { _ = Dialogue.line(for: .smallTalk(.round, 0), in: s) }.flatMap(\.options)
        #expect(options.allSatisfy { $0.contains("12.3 GB") || $0.contains("12,3 GB") })
        #expect(options.contains { $0.contains("3 days ago") })
        #expect(options.contains { $0.contains("4 loads") })
    }
}

@Suite struct AnniversaryTests {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 15))! }

    @Test func onlyOnTheDayAndOnlyAfterAYear() {
        let first = day(2024, 11, 27)
        #expect(Moment.anniversary(of: first, on: day(2026, 11, 27), calendar: cal) == 2)
        #expect(Moment.anniversary(of: first, on: day(2025, 11, 27), calendar: cal) == 1)
        #expect(Moment.anniversary(of: first, on: day(2024, 11, 27), calendar: cal) == nil)
        #expect(Moment.anniversary(of: first, on: day(2026, 11, 26), calendar: cal) == nil)
        #expect(Moment.anniversary(of: nil, on: day(2026, 11, 27), calendar: cal) == nil)
        let birthday = Lines.capturing { _ = Voice.greeting(Moment(date: day(2026, 11, 27), calendar: cal, anniversaryYears: 2)) }.flatMap(\.options)
        #expect(birthday.allSatisfy { $0.contains("2 years") })
    }
}
