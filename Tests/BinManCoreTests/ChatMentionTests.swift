import Foundation
import Testing
@testable import BinManCore

@Suite struct ChatMentionTests {
    let kerb = ChatMention(kind: .kerb, name: ChatMention.kerbName, bytes: 1_200_000_000, count: 4)
    let caches = ChatMention(kind: .bin(id: "caches"), name: "App caches", bytes: 3_700_000_000, count: 5,
                             biggest: [.init(path: "/tmp/com.spotify.client", bytes: 2_400_000_000, modified: nil)])
    let packages = ChatMention(kind: .bin(id: "packages"), name: "Package caches", bytes: 1_200_000_000, count: 2)
    let logs = ChatMention(kind: .bin(id: "logs"), name: "Logs", bytes: 300_000_000, count: 2)
    let xcode = ChatMention(kind: .bin(id: "xcode"), name: "Xcode", bytes: 6_000_000_000, count: 3)
    let empty = ChatMention(kind: .bin(id: "backups"), name: "Backups", bytes: 0, count: 0)
    var all: [ChatMention] { [logs, caches, empty, packages, xcode, kerb] }

    // MARK: The list

    @Test func nothingTypedListsKerbThenBinsBiggestFirst() {
        #expect(ChatMentions.matches("", in: all).map(\.name) == ["Kerb", "Xcode", "App caches", "Package caches", "Logs"])
    }

    @Test func emptyBinsAreNotOffered() {
        #expect(ChatMentions.matches("back", in: all).isEmpty)
    }

    @Test func prefixBeatsWordBeatsContains() {
        let cachey = ChatMention(kind: .bin(id: "x"), name: "Cachey stuff", bytes: 1, count: 1)
        let inside = ChatMention(kind: .bin(id: "y"), name: "Precache", bytes: 9_000_000_000, count: 1)
        let names = ChatMentions.matches("cache", in: [caches, cachey, inside, packages]).map(\.name)
        #expect(names == ["Cachey stuff", "App caches", "Package caches", "Precache"])
    }

    @Test func matchingIgnoresCase() {
        #expect(ChatMentions.matches("XC", in: all).map(\.name) == ["Xcode"])
    }

    @Test func theListIsCapped() {
        let many = (0..<20).map { ChatMention(kind: .bin(id: "\($0)"), name: "Bin \($0)", bytes: Int64($0), count: 1) }
        #expect(ChatMentions.matches("", in: many).count == ChatMentions.limit)
    }

    // MARK: What's being typed

    @Test func anAtAfterSpaceStartsAQuery() {
        let text = "what's in @ca"
        let q = ChatMentions.activeQuery(in: text, caret: (text as NSString).length, candidates: all)
        #expect(q?.query == "ca")
        #expect(q?.at == 10)
    }

    @Test func aBareAtStartsAnEmptyQuery() {
        #expect(ChatMentions.activeQuery(in: "@", caret: 1, candidates: all)?.query == "")
    }

    @Test func anEmailAddressIsNotAMention() {
        let text = "mail me@lo"
        #expect(ChatMentions.activeQuery(in: text, caret: (text as NSString).length, candidates: all) == nil)
    }

    @Test func spacesAreFineWhileSomethingStillMatches() {
        let text = "@app ca"
        #expect(ChatMentions.activeQuery(in: text, caret: 7, candidates: all)?.query == "app ca")
        let sentence = "@ is a funny sign"
        #expect(ChatMentions.activeQuery(in: sentence, caret: (sentence as NSString).length, candidates: all) == nil)
    }

    @Test func aFinishedMentionIsNotCompletedAgain() {
        let text = "@Logs"
        #expect(ChatMentions.activeQuery(in: text, caret: 5, candidates: all) == nil)
    }

    @Test func aNewLineEndsTheQuery() {
        let text = "@lo\nso"
        #expect(ChatMentions.activeQuery(in: text, caret: (text as NSString).length, candidates: all) == nil)
    }

    // MARK: Finding

    @Test func findsMentionsWithTheirRanges() {
        let found = ChatMentions.find(in: "Is @App caches or @logs worth it?", candidates: all)
        #expect(found.map(\.mention.name) == ["App caches", "Logs"])
        #expect(found.map(\.range) == [NSRange(location: 3, length: 11), NSRange(location: 18, length: 5)])
    }

    @Test func theLongestNameWins() {
        let app = ChatMention(kind: .bin(id: "app"), name: "App", bytes: 1, count: 1)
        #expect(ChatMentions.find(in: "@App caches", candidates: [app, caches]).map(\.mention.name) == ["App caches"])
    }

    @Test func aNameMustEndAtABoundary() {
        #expect(ChatMentions.find(in: "@Logsy", candidates: all).isEmpty)
        #expect(ChatMentions.find(in: "@Logs, then @Xcode.", candidates: all).count == 2)
        #expect(ChatMentions.find(in: "me@Logs", candidates: all).isEmpty)
    }

    // MARK: Expanding

    @Test func textWithoutMentionsIsUntouched() {
        #expect(ChatMentions.expand("hello @nobody", candidates: all) == "hello @nobody")
    }

    @Test func mentionsBecomeNamesAndFacts() {
        let prompt = ChatMentions.expand("Is @App caches or @Kerb worth keeping? And @app caches again", candidates: all)
        #expect(prompt.hasPrefix("Is \"App caches\" or \"Kerb\" worth keeping? And \"App caches\" again\n\n[Mentioned]\n"))
        #expect(prompt.contains("- Bin \"App caches\" (caches): "))
        #expect(prompt.contains("5 things. Biggest:\n  /tmp/com.spotify.client ("))
        #expect(prompt.contains("- The kerb (put out, waiting for collection): "))
        // Each mention described once.
        #expect(prompt.components(separatedBy: "- Bin \"App caches\"").count == 2)
    }
}
