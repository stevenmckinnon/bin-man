import Foundation
import Testing
@testable import BinManCore

/// Lost property: what's on the pegs, what's on his head, and that nothing changes for someone who
/// never opens the peg board.
@Suite struct LostPropertyTests {
    let london: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()

    func almanac(_ y: Int, _ m: Int, _ d: Int, dressUp: Bool = true, southern: Bool = false) -> Almanac {
        let date = london.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
        return Almanac(date: date, calendar: london, southern: southern, dressUp: dressUp)
    }

    static let nothingEarned: (Trophy) -> Bool = { _ in false }
    static let everythingEarned: (Trophy) -> Bool = { _ in true }

    // MARK: The pegs

    @Test func everyItemIsDrawnInBothSizesAndFitsTheRowsAboveHisEye() {
        for kit in LostProperty.all {
            for size in HatSprite.Size.allCases {
                guard let sprite = HatArt.sprite(kit.id, size) else {
                    Issue.record("\(kit.id) has no \(size) hat")
                    continue
                }
                #expect(sprite.rows.count <= HatSprite.rowsAvailable[size]!, "\(kit.id) \(size) is too tall")
                #expect(sprite.rows.allSatisfy { $0.count == sprite.width }, "\(kit.id) \(size): ragged rows")
                #expect(sprite.rows.joined().allSatisfy { HatSprite.palette.contains($0) }, "\(kit.id) \(size): unknown colour")
                // Something on the bottom row, so it sits on the eye rather than floating over it.
                #expect(sprite.rows.last?.contains { $0 != "." } == true, "\(kit.id) \(size) floats")
                // On the grid wherever the eye goes (columns 6…9: a wince, a sway).
                #expect(6 + sprite.dx >= 0 && 9 + sprite.dx + sprite.width <= 24, "\(kit.id) \(size) runs off him")
            }
        }
    }

    @Test func idsAreUniqueAndEveryBoxItemIsOnAPeg() {
        let ids = LostProperty.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for box in LostProperty.boxes {
            #expect(box.items.count >= 3)
            for item in box.items {
                #expect(item.source == .box(box.id))
                #expect(ids.contains(item.id))
            }
        }
        #expect(LostProperty.all.allSatisfy { $0.slot == .hat })
    }

    @Test func theWearableTrophiesAreTheOnesInThePlan() {
        #expect(LostProperty.kit(for: .oneGig) == LostProperty.cone)
        #expect(LostProperty.kit(for: .rubble) == LostProperty.hardHat)
        #expect(LostProperty.kit(for: .tenGigs) == LostProperty.binLid)
        #expect(LostProperty.kit(for: .clearOut) == LostProperty.duck)
        #expect(LostProperty.kit(for: .firstHaul) == nil)
        // Named after the trophy it comes with, so the peg and the shelf agree.
        for kit in LostProperty.all { if let t = kit.trophy { #expect(kit.name == t.name) } }
    }

    @Test func hisLinesSoundLikeHim() {
        var lines = LostProperty.all.map(\.line) + LostProperty.boxes.map(\.line)
        lines.append(Voice.canWearIt)
        for line in lines {
            #expect(!line.contains("!"), "\(line)")
            #expect(line.count < 100, "\(line)")
            for word in ["buy", "purchase", "unlock", "premium", "£", "$", "€"] {
                #expect(!line.lowercased().contains(word), "\(line)")
            }
        }
    }

    // MARK: Availability

    @Test func earnedThingsNeedTheirTrophyAndBoxesAreAnyones() {
        let plain = almanac(2026, 3, 10)
        let earnedCone: (Trophy) -> Bool = { $0 == .oneGig }
        #expect(!LostProperty.isAvailable(LostProperty.cone, earned: Self.nothingEarned, almanac: plain))
        #expect(LostProperty.isAvailable(LostProperty.cone, earned: earnedCone, almanac: plain))
        #expect(!LostProperty.isAvailable(LostProperty.duck, earned: earnedCone, almanac: plain))
        for item in LostProperty.seaside.items {
            #expect(LostProperty.isAvailable(item, earned: Self.nothingEarned, almanac: plain))
        }
    }

    @Test func theSantaHatIsOnlyOutAtChristmas() {
        let santa = LostProperty.santa
        #expect(LostProperty.isAvailable(santa, earned: Self.nothingEarned, almanac: almanac(2026, 12, 2)))
        #expect(LostProperty.isAvailable(santa, earned: Self.nothingEarned, almanac: almanac(2026, 12, 26)))
        #expect(!LostProperty.isAvailable(santa, earned: Self.everythingEarned, almanac: almanac(2027, 1, 6)))
        #expect(!LostProperty.isAvailable(santa, earned: Self.everythingEarned, almanac: almanac(2026, 12, 2, dressUp: false)))
    }

    // MARK: What's on his head

    @Test func neverChosenIsExactlyTheChristmasHatAsBefore() {
        // Every day of a year, with and without "Dress up", up north and down south: the hat is on
        // exactly when the street is dressed for Christmas, whatever's been earned.
        var day = london.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
        for _ in 0..<366 {
            for dressUp in [true, false] {
                for southern in [false, true] {
                    let a = Almanac(date: day, calendar: london, southern: southern, dressUp: dressUp)
                    for earned in [Self.nothingEarned, Self.everythingEarned] {
                        let on = LostProperty.onHead(.whateverHeLikes, earned: earned, almanac: a)
                        #expect(on == (a.isChristmas ? LostProperty.santa : nil))
                    }
                }
            }
            day = london.date(byAdding: .day, value: 1, to: day)!
        }
        #expect(CharacterState().wearing == nil)
    }

    @Test func todayBoxingDayAndTwelfthNight() {
        // Early December: Christmas, so the hat. Boxing Day still. 6 January, packed away.
        #expect(LostProperty.onHead(.whateverHeLikes, earned: Self.nothingEarned, almanac: almanac(2026, 12, 2)) == LostProperty.santa)
        #expect(LostProperty.onHead(.whateverHeLikes, earned: Self.nothingEarned, almanac: almanac(2026, 12, 26)) == LostProperty.santa)
        #expect(LostProperty.onHead(.whateverHeLikes, earned: Self.nothingEarned, almanac: almanac(2027, 1, 6)) == nil)
    }

    @Test func aChosenHatBeatsChristmasAndBareHeadedTurnsItDown() {
        let christmas = almanac(2026, 12, 20)
        let earnedCone: (Trophy) -> Bool = { $0 == .oneGig }
        #expect(LostProperty.onHead(.kit("cone"), earned: earnedCone, almanac: christmas) == LostProperty.cone)
        #expect(LostProperty.onHead(.kit("tricorn"), earned: Self.nothingEarned, almanac: christmas) == LostProperty.tricorn)
        #expect(LostProperty.onHead(.nothing, earned: Self.everythingEarned, almanac: christmas) == nil)
        // And the rest of the year.
        let march = almanac(2026, 3, 10)
        #expect(LostProperty.onHead(.kit("cone"), earned: earnedCone, almanac: march) == LostProperty.cone)
        #expect(LostProperty.onHead(.nothing, earned: earnedCone, almanac: march) == nil)
    }

    @Test func aChoiceThatIsntHisTodayFallsBackToWhateverHeLikes() {
        // The cone's trophy has gone with the history: Christmas gets its hat, March nothing.
        #expect(LostProperty.onHead(.kit("cone"), earned: Self.nothingEarned, almanac: almanac(2026, 12, 20)) == LostProperty.santa)
        #expect(LostProperty.onHead(.kit("cone"), earned: Self.nothingEarned, almanac: almanac(2026, 3, 10)) == nil)
        // The Santa hat, chosen, after Christmas; and something no longer known at all.
        #expect(LostProperty.onHead(.kit("santa"), earned: Self.everythingEarned, almanac: almanac(2027, 1, 6)) == nil)
        #expect(LostProperty.onHead(.kit("bowler"), earned: Self.everythingEarned, almanac: almanac(2026, 12, 20)) == LostProperty.santa)
    }

    @Test func clickingAPegPutsItOnAndClickingAgainTakesItOff() {
        let christmas = almanac(2026, 12, 20)
        let all = Self.everythingEarned
        // Taking the automatic Santa hat off: bare-headed, Christmas turned down.
        #expect(LostProperty.choosing(LostProperty.santa, wearing: .whateverHeLikes, earned: all, almanac: christmas) == .nothing)
        #expect(LostProperty.choosing(LostProperty.santa, wearing: .nothing, earned: all, almanac: christmas) == .kit("santa"))
        #expect(LostProperty.choosing(LostProperty.cone, wearing: .whateverHeLikes, earned: all, almanac: christmas) == .kit("cone"))
        #expect(LostProperty.choosing(LostProperty.cone, wearing: .kit("cone"), earned: all, almanac: christmas) == .nothing)
        #expect(LostProperty.choosing(LostProperty.duck, wearing: .kit("cone"), earned: all, almanac: christmas) == .kit("duck"))
    }

    // MARK: Saved

    @Test func theChoiceIsSavedAsPlainWords() throws {
        for (wearing, raw) in [(Wearing.whateverHeLikes, "whatever"), (.nothing, "nothing"), (.kit("duck"), "duck")] {
            let data = try JSONEncoder().encode([wearing])
            #expect(String(decoding: data, as: UTF8.self) == "[\"\(raw)\"]")
            #expect(try JSONDecoder().decode([Wearing].self, from: data) == [wearing])
        }
        // A character state saved before lost property existed reads as never chosen.
        let old = #"{"onboarded":true,"scansFinished":4,"rummageCount":0,"quietScans":0,"rummageSeen":[]}"#
        let state = try JSONDecoder().decode(CharacterState.self, from: Data(old.utf8))
        #expect(state.onboarded && state.wearing == nil && state.paidUp.isEmpty)
    }

    @Test func theChoiceRoundTripsThroughPreferences() {
        let suite = testDefaultsSuite()
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        #expect(store.character.wearing == nil)
        for wearing in [Wearing.kit("cone"), .nothing, .whateverHeLikes, .kit("tricorn")] {
            var state = store.character
            state.wearing = wearing
            store.character = state
            #expect(PreferencesStore(defaults: UserDefaults(suiteName: suite)!).character.wearing == wearing)
        }
    }

    /// `--data-dir` keeps preferences in a plist inside the data folder (`AppPaths.defaults`, an
    /// absolute path as the suite name). The choice lives with the rest of the character state, so
    /// it goes where they go, and nowhere else.
    @Test func theChoiceStaysInsideAnIsolatedDataFolder() throws {
        let dataDir = FileManager.default.temporaryDirectory.appendingPathComponent("binman-lp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dataDir) }
        let plist = dataDir.appendingPathComponent("preferences.plist").path
        let isolated = PreferencesStore(defaults: try #require(UserDefaults(suiteName: plist)))
        let otherSuite = testDefaultsSuite()
        let other = UserDefaults(suiteName: otherSuite)!
        defer { other.removePersistentDomain(forName: otherSuite) }
        let real = PreferencesStore(defaults: other)

        var state = isolated.character
        state.wearing = .kit("duck")
        isolated.character = state
        UserDefaults(suiteName: plist)?.synchronize()

        #expect(real.character.wearing == nil)
        #expect(isolated.character.wearing == .kit("duck"))
        let saved = try #require(NSDictionary(contentsOfFile: plist))
        #expect(saved["character.state"] != nil)
    }

    // MARK: The honesty box

    @Test func noURLMeansNoHonestyBoxAtAll() {
        #expect(HonestyBox.offer(for: LostProperty.seaside, url: nil, paidUp: []) == nil)
        #expect(HonestyBox.offer(for: LostProperty.seaside, url: nil, paidUp: [LostProperty.seasideID]) == nil)
    }

    @Test func theBoxGoesToOnePlainHTTPSPage() throws {
        let url = try #require(HonestyBox.url)
        #expect(url.scheme == "https" && url.host == "ko-fi.com")
        // Nothing about you or this Mac goes with it.
        #expect(url.query == nil && url.fragment == nil)
        #expect(HonestyBox.offer(for: LostProperty.seaside, paidUp: [])?.url == url)
    }

    @Test func withAURLTheBoxAppearsAndKnowsOnlyWhatYouToldIt() throws {
        let url = try #require(URL(string: "https://example.invalid/box"))
        let offer = try #require(HonestyBox.offer(for: LostProperty.seaside, url: url, paidUp: []))
        #expect(offer.url == url && !offer.paidUp)
        #expect(!offer.prompt.contains("!") && !offer.button.contains("!"))
        #expect(HonestyBox.offer(for: LostProperty.seaside, url: url, paidUp: [LostProperty.seasideID])?.paidUp == true)
        // Nothing in a box is ever withheld, paid or not.
        for item in LostProperty.seaside.items {
            #expect(LostProperty.isAvailable(item, earned: Self.nothingEarned, almanac: almanac(2026, 6, 1)))
        }
    }
}
