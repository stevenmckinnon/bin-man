import Foundation
import Testing
@testable import BinManCore

/// What's out shows on the street, whichever way it got there, and a proposal card tells the truth
/// about it afterwards.
@Suite struct StreetKerbTests {
    private func item(_ path: String, _ bytes: Int64, bin: String, added: Date = Date(timeIntervalSinceReferenceDate: 100),
                      origin: KerbItem.Origin = .scan) -> KerbItem {
        KerbItem(path: path, bytes: bytes, binID: bin, sourceID: "s", added: added, origin: origin)
    }

    /// The bug: build folders head office found in ~/Development, in no bin's folder, were on the
    /// kerb and collected, but no bag was ever drawn for them.
    @Test func proposedThingsInNoBinShowAsExtras() throws {
        let home = try TempDir()
        let names = ["dd", "dd-phase0", "dd-uitest", "dd-sim", "dd-uitest-tv"]
        for name in names { try home.file("Development/Marquee/build/\(name)/x") }
        let bins = CleanupCategory.kerbBins(home: home.url)
        let street = Set(CleanupCategory.street(home: home.url).map(\.id))
        var kerb = KerbStore(items: [])
        for name in names {
            let outcome = kerb.drop(home.path("Development/Marquee/build/\(name)"), bytes: 3_902_000_000, bins: bins,
                                    policy: PathPolicy(home: home.url), origin: .proposal(title: "Marquee builder's rubble")).outcome
            #expect(outcome == .added)
        }
        let shown = StreetKerb(kerb, streetBins: street)
        #expect(shown.extras == .init(count: 5, bytes: 19_510_000_000))
        #expect(shown.piles.isEmpty && shown.uninstalls.isEmpty)
        #expect(StreetKerb.extraBags(shown.extras) == 5)

        kerb.remove(paths: kerb.items.map(\.path))
        #expect(StreetKerb(kerb, streetBins: street) == StreetKerb())
        #expect(StreetKerb.extraBags(StreetKerb(kerb, streetBins: street).extras) == 0)
    }

    @Test func everythingOnTheKerbIsInExactlyOnePile() {
        let home = URL(fileURLWithPath: "/Users/me")
        let tag = UninstallTag(group: "g", app: "Figma", bundleID: "com.figma", role: .leftover)
        // One of every bin a kerb item can have.
        let kerb = KerbStore(items: CleanupCategory.kerbBins(home: home).filter { !$0.isTrash }.enumerated().map { i, bin in
            item("/Users/me/\(bin.id)", Int64(i + 1), bin: bin.id, origin: bin.id == KerbStore.uninstallBinID ? .uninstall(tag) : .scan)
        })
        for off in [[], ["caches"], ["caches", "xcode", "projects"]] as [Set<String>] {
            let street = Set(CleanupCategory.catalog(home: home).map(\.id)).subtracting(off)
            let shown = StreetKerb(kerb, streetBins: street)
            let piles = Array(shown.piles.values) + [shown.uninstalls, shown.extras]
            #expect(piles.reduce(0) { $0 + $1.count } == kerb.count)
            #expect(piles.reduce(0) { $0 + $1.bytes } == kerb.totalBytes)
            // A bin that's switched off keeps what's out, among the extras.
            #expect(shown.extras.count == off.count + 1)
            #expect(off.allSatisfy { shown.pile($0).isEmpty })
        }
    }

    @Test func anythingOutIsAtLeastOneBag() {
        #expect(StreetKerb.bags(.init()) == 0 && StreetKerb.extraBags(.init()) == 0)
        // A size the tool ran out of time on counts as nothing; it still has to show.
        #expect(StreetKerb.bags(.init(count: 1, bytes: 0)) == 1 && StreetKerb.extraBags(.init(count: 1, bytes: 0)) == 1)
        #expect([99_000_000, 100_000_000, 1_000_000_000, 19_510_000_000].map { StreetKerb.bags(.init(count: 1, bytes: $0)) } == [1, 2, 3, 3])
        #expect([4_999_000_000, 5_000_000_000].map { StreetKerb.extraBags(.init(count: 1, bytes: $0)) } == [3, 5])
    }

    // MARK: The card afterwards

    private let t0 = Date(timeIntervalSinceReferenceDate: 100)

    private func standing(_ paths: [String], kerb: [KerbItem], hauls: [Haul] = []) -> ProposalStanding {
        var history = HaulHistory(directory: nil)
        hauls.forEach { history.record($0) }
        return ProposalStanding(paths: paths, putOut: t0, kerb: KerbStore(items: kerb), history: history)
    }

    private func haul(_ path: String, restored: Bool = false, at offset: TimeInterval = 60) -> Haul {
        Haul(date: t0.addingTimeInterval(offset), trigger: .manual,
             items: [Haul.Item(originalPath: path, bytes: 1, trashPath: nil, binID: "dropped", restored: restored)])
    }

    @Test func aCardFollowsWhatHappensToItsThings() {
        #expect(standing(["/h/a"], kerb: [item("/h/a", 1, bin: "dropped")]).out == ["/h/a"])
        // Collected: no longer out, nothing to take back in.
        let collected = standing(["/h/a"], kerb: [], hauls: [haul("/h/a")])
        #expect(collected.collected == ["/h/a"] && collected.onKerb.isEmpty && collected.off.isEmpty)
        // Put back, or taken in from the review.
        #expect(standing(["/h/a"], kerb: [], hauls: [haul("/h/a", restored: true)]).off == ["/h/a"])
        #expect(standing(["/h/a"], kerb: []).off == ["/h/a"])
        // An older collection of the same path isn't this card's.
        #expect(standing(["/h/a"], kerb: [], hauls: [haul("/h/a", at: -60)]).off == ["/h/a"])
        // Partly collected: one stayed on the kerb.
        let part = standing(["/h/a", "/h/b"], kerb: [item("/h/b", 1, bin: "dropped")], hauls: [haul("/h/a")])
        #expect(part.collected == ["/h/a"] && part.out == ["/h/b"])
    }

    @Test func takeThemBackInOnlyTouchesWhatTheCardPutOut() {
        // Taken in, then ticked by hand: it's on the kerb, but not this card's to take in.
        let byHand = standing(["/h/a"], kerb: [item("/h/a", 1, bin: "caches", added: t0.addingTimeInterval(30))])
        #expect(byHand.out.isEmpty && byHand.covered == ["/h/a"] && byHand.onKerb == ["/h/a"])
        // Its folder went out since, then was collected.
        #expect(standing(["/h/a"], kerb: [item("/h", 1, bin: "dropped", added: t0.addingTimeInterval(30))]).covered == ["/h/a"])
        #expect(standing(["/h/a"], kerb: [], hauls: [haul("/h")]).collected == ["/h/a"])
    }

    /// The whole trip on real (temporary) files: out, collected, put back.
    @Test func aCardThroughCollectionAndPutBack() throws {
        let home = try TempDir(), trash = try TempDir()
        try home.file("Development/M/build/dd/x")
        let path = try #require(PathPolicy.realPath(home.path("Development/M/build/dd").path))
        let bins = CleanupCategory.kerbBins(home: home.url)
        let policy = PathPolicy(home: home.url)
        let street = Set(CleanupCategory.street(home: home.url).map(\.id))
        var kerb = KerbStore(items: []), history = HaulHistory(directory: nil)
        let now = Date()
        kerb.drop(URL(fileURLWithPath: path), bytes: 10, bins: bins, policy: policy, origin: .proposal(title: "t"), now: now)
        func standing() -> ProposalStanding { ProposalStanding(paths: [path], putOut: now, kerb: kerb, history: history) }
        #expect(standing().out == [path])
        let collector = Collector(policy: policy, trasher: FakeTrasher(trashDir: trash.url))
        let trip = Lorry(collector: collector, bins: bins).run(kerb.items, trigger: .manual)
        Lorry.apply(trip, kerb: &kerb, history: &history)
        #expect(standing().collected == [path])
        #expect(StreetKerb(kerb, streetBins: street) == StreetKerb())
        let haul = try #require(trip.haul)
        history.markRestored(haulID: haul.id, originalPaths: [path])
        #expect(standing().off == [path])
    }
}
