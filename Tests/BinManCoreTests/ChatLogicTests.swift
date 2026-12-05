import Foundation
import Testing
@testable import BinManCore

@Suite struct ScrollPinTests {
    @Test func startsPinnedAndFollowsContent() {
        var pin = ScrollPin()
        #expect(pin.isPinned)
        let r1 = pin.contentChanged()

        #expect(r1)
        #expect(!pin.showsJumpButton)
    }

    @Test func scrollingUpUnpinsAndStopsFollowing() {
        var pin = ScrollPin(threshold: 40)
        pin.userScrolled(distanceFromBottom: 300)
        #expect(!pin.isPinned)
        #expect(pin.showsJumpButton)
        let r2 = pin.contentChanged()

        #expect(!r2)
        #expect(pin.hasUnseen)
    }

    @Test func aSmallNudgeStaysPinned() {
        var pin = ScrollPin(threshold: 40)
        pin.userScrolled(distanceFromBottom: 12)
        #expect(pin.isPinned)
        let r3 = pin.contentChanged()

        #expect(r3)
    }

    @Test func returningToTheBottomPinsAgain() {
        var pin = ScrollPin(threshold: 40)
        pin.userScrolled(distanceFromBottom: 500)
        _ = pin.contentChanged()
        pin.userScrolled(distanceFromBottom: 0)
        #expect(pin.isPinned)
        #expect(!pin.hasUnseen)
        let r4 = pin.contentChanged()

        #expect(r4)
    }

    @Test func thePillAndSendingPin() {
        var pin = ScrollPin()
        pin.userScrolled(distanceFromBottom: 500)
        pin.pin()
        #expect(pin.isPinned)
        #expect(!pin.showsJumpButton)
        let r5 = pin.contentChanged()

        #expect(r5)
    }
}

@Suite struct DeltaCoalescerTests {
    @Test func theFirstDeltaShowsAtOnce() {
        var c = DeltaCoalescer(interval: 0.033)
        let r6 = c.add("Right", now: 10)

        #expect(r6 == "Right")
        #expect(c.due() == nil)
    }

    @Test func fastDeltasAreGatheredUntilTheIntervalPasses() {
        var c = DeltaCoalescer(interval: 0.033)
        _ = c.add("a", now: 0)
        let r7 = c.add("b", now: 0.010)

        #expect(r7 == nil)
        let r8 = c.add("c", now: 0.020)

        #expect(r8 == nil)
        #expect(c.due() == 0.033)
        let r9 = c.add("d", now: 0.040)

        #expect(r9 == "bcd")
    }

    @Test func takeFlushesEverythingInOrder() {
        var c = DeltaCoalescer(interval: 0.033)
        _ = c.add("a", now: 0)
        _ = c.add("b", now: 0.001)
        let r10 = c.take(now: 0.002)

        #expect(r10 == "b")
        let r11 = c.take(now: 0.003)

        #expect(r11 == nil)
    }

    /// 1,000 deltas over two seconds become about sixty updates, and no text is lost.
    @Test func aBurstBecomesAboutThirtyUpdatesASecond() {
        var c = DeltaCoalescer(interval: 1.0 / 30)
        var shown = "", updates = 0
        for i in 0..<1_000 {
            if let out = c.add("x", now: Double(i) * 0.002) { shown += out; updates += 1 }
        }
        if let rest = c.take(now: 2) { shown += rest; updates += 1 }
        #expect(shown.count == 1_000)
        #expect((55...65).contains(updates))
    }
}

@Suite struct ChatSuggestionsTests {
    @Test func withoutAScanTheyAreGeneral() {
        let s = ChatSuggestions.make(bins: [])
        #expect(s.map(\.id) == ["disk", "downloads", "dev", "apps"])
        #expect((4...6).contains(s.count))
    }

    @Test func theBiggestBinGetsItsOwnQuestion() {
        let bins = [ChatSuggestions.Bin(id: "caches", name: "App caches", bytes: 9_000_000_000),
                    ChatSuggestions.Bin(id: "downloads", name: "Old downloads", bytes: 1_000_000_000),
                    ChatSuggestions.Bin(id: "trash", name: "Trash", bytes: 50_000_000_000)]
        let s = ChatSuggestions.make(bins: bins)
        #expect(s.first?.id == "disk")
        #expect(s.contains { $0.title == "What's in my App caches bin?" })
        #expect(!s.contains { $0.id == "bin-trash" })
        #expect(s.first { $0.id == "bin-caches" }?.prompt.contains("9 GB") == true)
        #expect(s.count == 5)
    }

    @Test func emptyDownloadsIsNotSuggested() {
        let bins = [ChatSuggestions.Bin(id: "downloads", name: "Old downloads", bytes: 0)]
        #expect(!ChatSuggestions.make(bins: bins).contains { $0.id == "downloads" })
    }

    @Test func builderRubbleMovesProjectsUp() {
        let bins = [ChatSuggestions.Bin(id: "xcode", name: "Xcode", bytes: 20_000_000_000)]
        let s = ChatSuggestions.make(bins: bins, limit: 6)
        #expect(s[1].id == "dev")
        #expect(s.contains { $0.id == "review" })
    }
}

@Suite struct ToolResultSummaryTests {
    @Test func factsAndTablesNotJSON() throws {
        let json = try JSONValue.parse("""
        {"headline":"Had a look in ~/Downloads · 2 items","path":"~/Downloads","total":2,"truncated":false,
         "items":[{"name":"a.dmg","size":"1.2 GB","kind":"file","bytes":1200000000},{"name":"b","size":"3 MB","kind":"folder"}]}
        """)
        let s = ToolResultSummary(json)
        #expect(s.facts.map(\.label) == ["Path", "Total", "Truncated"])
        #expect(s.facts.map(\.value) == ["~/Downloads", "2", "No"])
        #expect(s.tables.count == 1)
        #expect(s.tables[0].columns == ["Name", "Size", "Kind"])
        #expect(s.tables[0].rows == [["a.dmg", "1.2 GB", "file"], ["b", "3 MB", "folder"]])
    }

    @Test func longListsAreCut() throws {
        let items = (0..<20).map { JSONValue.object(["name": .string("f\($0)")]) }
        let s = ToolResultSummary(.object(["items": .array(items)]), rowLimit: 5)
        #expect(s.tables[0].rows.count == 5)
        #expect(s.tables[0].more == 15)
    }

    @Test func plainTextResults() {
        #expect(ToolResultSummary(.string("MCP error")).facts.map(\.value) == ["MCP error"])
        #expect(ToolResultSummary(nil).isEmpty)
    }
}

@Suite struct ChatWordsTests {
    @Test func activitySummary() {
        #expect(Voice.activitySummary(count: 4, failed: 0, allPlaces: true) == "Looked in 4 places")
        #expect(Voice.activitySummary(count: 1, failed: 1, allPlaces: false) == "Had a look round · 1 check · 1 didn't work")
    }

    @Test func confidenceInPlainWords() {
        #expect(Proposal.Confidence.allCases.map(\.label) == ["Sure", "Fairly sure", "Check first"])
    }

    @Test func modelAliases() {
        #expect(HeadOfficeModel.sonnet.cliAlias == "sonnet")
        #expect(HeadOfficeModel.opus.cliAlias == "opus")
        #expect(HeadOfficeModel.cliDefault.cliAlias == nil)
    }

    @Test func chatSettingsSurviveAnUnknownModel() throws {
        let decoded = try JSONDecoder().decode(ChatSettings.self, from: Data(#"{"model":"haiku9","showCost":true}"#.utf8))
        #expect(decoded == ChatSettings(model: .sonnet, showCost: true))
        let suite = testDefaultsSuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        #expect(store.chat == ChatSettings())
        store.chat = ChatSettings(model: .opus, showCost: false)
        #expect(PreferencesStore(defaults: defaults).chat.model == .opus)
    }
}

@Suite struct ChoiceSlotTests {
    static func offer(_ id: String = "t1", _ choices: [String] = ["Mine", "A backup"]) throws -> ChoiceOffer {
        try ChoiceOffer.checked(id: id, question: "Yours or a backup?", choices: choices.map { .string($0) }).get()
    }

    @Test func showsUnderItsMessageOnly() throws {
        var slot = ChoiceSlot()
        #expect(slot.offer == nil && !slot.isEnabled(running: false))
        slot.show(try Self.offer(), under: "m1")
        #expect(slot.showing(under: "m1")?.choices == ["Mine", "A backup"])
        #expect(slot.showing(under: "m2") == nil)
    }

    @Test func aSecondOfferReplacesTheFirst() throws {
        var slot = ChoiceSlot()
        slot.show(try Self.offer("t1"), under: "m1")
        slot.show(try Self.offer("t2", ["Keep", "Bin", "Ask later"]), under: "m1")
        #expect(slot.offer?.id == "t2")
        #expect(slot.pick("Mine", running: false) == nil)   // the first set's labels are gone
        #expect(slot.pick("Bin", running: false) == "Bin")
    }

    @Test func aPickSendsTheLabelAndTheButtonsGo() throws {
        var slot = ChoiceSlot()
        slot.show(try Self.offer(), under: "m1")
        #expect(slot.pick("A backup", running: false) == "A backup")
        #expect(slot.offer == nil && slot.showing(under: "m1") == nil)
        #expect(slot.pick("Mine", running: false) == nil)   // only once
    }

    @Test func notWhileATurnRunsNorForALabelNotOnOffer() throws {
        var slot = ChoiceSlot()
        slot.show(try Self.offer(), under: "m1")
        #expect(!slot.isEnabled(running: true))
        #expect(slot.pick("Mine", running: true) == nil)
        #expect(slot.pick("mine", running: false) == nil)
        #expect(slot.pick("Delete everything", running: false) == nil)
        #expect(slot.offer != nil)                           // still showing, still answerable
        #expect(slot.isEnabled(running: false))
    }

    @Test func clearedUnanswered() throws {
        // Typing something else, a new chat or a retry: the store clears them.
        var slot = ChoiceSlot()
        slot.show(try Self.offer(), under: "m1")
        slot.clear()
        #expect(slot == ChoiceSlot())
        #expect(slot.pick("Mine", running: false) == nil)
    }
}
