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

    @Test func runningLinesNameWhatHesLookingAt() {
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
