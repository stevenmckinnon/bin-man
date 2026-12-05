import Foundation
import Testing
@testable import BinManCore

@Suite struct HeadOfficeTests {
    @Test func theBriefingSummarisesTheLieOfTheLand() throws {
        let dir = try TempDir()
        let caches = bin("caches", [CleanupSource(id: "c", name: "c", root: dir.path("Caches"))])
        let result = ScanResult(category: caches, items: [ScanItem(url: dir.path("Caches/a"), bytes: 2_000_000, modified: nil, sourceID: "c")],
                                scannedAt: Date())
        let kerb = KerbStore(items: [KerbItem(path: "/x", bytes: 5_000_000, binID: "caches", sourceID: "c", added: Date(), origin: .scan)])
        let text = HeadOffice.briefing(disk: DiskStats(total: 1_000_000_000_000, available: 400_000_000_000), results: [result],
                                       kerb: kerb, binDay: "Thursday at 9:00 (asks first)", keepCount: 2)
        #expect(text.contains("Disk: 400 GB free of 1 TB (60% used)."))
        #expect(text.contains("Last scan (today): caches 2 MB (1 item, safe)."))
        #expect(text.contains("On the kerb: 1 item, 5 MB"))
        #expect(text.contains("Bin day: Thursday at 9:00 (asks first)."))
        #expect(text.contains("Keep list: 2 things"))
        #expect(text.hasSuffix("[The user's message]\n"))

        let empty = HeadOffice.briefing(disk: nil, results: [], kerb: KerbStore(items: []), binDay: nil, keepCount: 0)
        #expect(empty.contains("No scan yet."))
        #expect(empty.contains("On the kerb: nothing."))
        #expect(empty.contains("Bin day: not set."))
    }

    @Test func theBriefingMentionsABigChangeBetweenLooksOnly() throws {
        let dir = try TempDir()
        let xcode = bin("xcode", [CleanupSource(id: "x", name: "x", root: dir.path("X"))])
        let results = [ScanResult(category: xcode, items: [], scannedAt: Date())]
        let to = Date(timeIntervalSince1970: 1_796_461_200)
        func changes(_ was: Int64, _ now: Int64, daysApart: Int) -> ScanChanges {
            let a = ScanSnapshot(takenAt: to.addingTimeInterval(-Double(daysApart) * 86_400), freeBytes: nil,
                                 bins: [ScanSnapshot.Bin(id: "xcode", totalBytes: was, itemCount: 0, items: [])])
            let b = ScanSnapshot(takenAt: to, freeBytes: nil, bins: [ScanSnapshot.Bin(id: "xcode", totalBytes: now, itemCount: 0, items: [])])
            return ScanChanges(from: a, to: b, askedDays: 7, comparedDays: daysApart)
        }
        func brief(_ c: ScanChanges?) -> String {
            HeadOffice.briefing(disk: nil, results: results, kerb: KerbStore(items: []), binDay: nil, keepCount: 0, changes: c)
        }
        let grew = brief(changes(1_000_000_000, 4_200_000_000, daysApart: 7))
        // Dates are the user's own days.
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let span = "(\(day.string(from: to.addingTimeInterval(-7 * 86_400))) to \(day.string(from: to)))"
        #expect(grew.contains("Biggest change between looks round \(span): xcode grew 3.2 GB."))
        #expect(brief(changes(4_000_000_000, 1_000_000_000, daysApart: 3)).contains("xcode shrank 3 GB"))
        // Under a gigabyte, or looks less than a day apart: nothing said.
        #expect(!brief(changes(1_000_000_000, 1_900_000_000, daysApart: 7)).contains("Biggest change"))
        #expect(!brief(changes(1_000_000_000, 9_000_000_000, daysApart: 0)).contains("Biggest change"))
        #expect(!brief(nil).contains("Biggest change"))
    }

    @Test func theBriefingCountsWhatWasTurnedDownButNeverNamesIt() {
        func brief(_ n: Int) -> String {
            HeadOffice.briefing(disk: nil, results: [], kerb: KerbStore(items: []), binDay: nil, keepCount: 0, turnedDown: n)
        }
        #expect(!brief(0).contains("Turned down"))
        #expect(brief(1).contains("Turned down: 1 of your suggestions") == false)
        #expect(brief(1).contains("Turned down: 1 of your suggestion the user said no or not yet to"))
        #expect(brief(12).contains("Turned down: 12 of your suggestions the user said no or not yet to, still remembered (tools mark them turned_down)."))
        #expect(brief(12).hasSuffix("[The user's message]\n"))
    }

    @Test func thePromptSaysNotToProposeWhatWasTurnedDown() {
        let rule = HeadOffice.rules.first { $0.text.contains("turned_down") }
        #expect(rule != nil)
        #expect(rule?.text.contains("Don't propose them again unless the user") == true)
        #expect(rule?.text.contains("and when") == true)
        #expect(rule?.why.isEmpty == false)
        #expect(HeadOffice.systemPrompt.contains("turned_down_before"))
    }

    @Test func thePromptSaysToAskWithChoicesAndThenWait() {
        let rule = HeadOffice.rules.first { $0.text.contains("offer_choices") }
        #expect(rule?.why.isEmpty == false)
        let text = rule?.text ?? ""
        #expect(text.contains("only the user knows"))
        #expect(text.contains("instead of guessing or proposing a maybe"))
        #expect(text.contains("One question at a time"))
        #expect(text.contains("After calling it, stop"))
        #expect(text.contains("things a tool could find out"))
        #expect(text.contains("proposal card already asks"))
        #expect(Voice.toolRunning("offer_choices", input: [:]) == "Working out how to put it to you…")
    }

    @Test func runningLinesNameWhatHesLookingAt() {
        #expect(Voice.toolRunning("what_changed", input: [:]) == "Looking back over the last 7 days…")
        #expect(Voice.toolRunning("what_changed", input: ["since_days": 1]) == "Looking back over the last day…")
        #expect(Voice.toolRunning("list_folder", input: ["path": "~/Downloads"]) == "Having a look in ~/Downloads…")
        #expect(Voice.toolRunning("find_dev_leftovers", input: [:]) == "Looking for builder's rubble in ~…")
        #expect(Voice.toolRunning("something_new", input: [:]) == "Using something new…")
        for failure: ChatFailure in [.notInstalled, .notTrusted("/x/claude"), .notSignedIn, .rateLimited(resetsAt: nil), .rateLimited(resetsAt: Date()),
                                     .cancelled, .cliTooOld("x"), .busy, .cliError("boom"), .capped("x"), .toolsUnavailable("x")] {
            #expect(!Voice.headOfficeFailure(failure).isEmpty)
            #expect(!failure.detail.isEmpty)
        }
        #expect(Voice.headOfficeFailure(.notSignedIn).contains("sign in"))
        // Plain words for him; the reason is for the log and the details.
        #expect(!Voice.headOfficeFailure(.toolsUnavailable("socket path too long")).contains("socket"))
        #expect(ChatFailure.toolsUnavailable("socket path too long").detail.contains("socket path too long"))
    }

    @Test func proposalItemsAreFiledLikeDropsWithTheirOwnOrigin() throws {
        let home = try TempDir()
        try home.file("Library/Caches/App/blob")
        try home.file("Projects/old/node_modules/x")
        let bins = CleanupCategory.kerbBins(home: home.url)
        let policy = PathPolicy(home: home.url)
        var kerb = KerbStore(items: [])
        let origin = KerbItem.Origin.proposal(title: "Crumbs")
        let cache = kerb.drop(home.path("Library/Caches/App"), bytes: 10, bins: bins, policy: policy, origin: origin)
        #expect(cache.outcome == .added && cache.binID == "caches")
        let rubble = kerb.drop(home.path("Projects/old/node_modules"), bytes: 10, bins: bins, policy: policy, origin: origin)
        #expect(rubble.binID == CleanupCategory.droppedID)
        #expect(kerb.items.allSatisfy { $0.origin == origin })
        // The kerb still applies every rule.
        #expect(kerb.drop(home.path("Library/Caches"), bytes: 10, bins: bins, policy: policy, origin: origin).outcome != .added)
    }
}
