import Foundation
import Testing
@testable import BinManCore

@Suite struct HaulHistoryTests {
    let support: TempDir

    init() throws { support = try TempDir() }

    func haul(_ bytes: Int64..., date: Date = wholeSecond) -> Haul {
        Haul(date: date, trigger: .manual, items: bytes.enumerated().map {
            Haul.Item(originalPath: "/u/item\($0.offset)", bytes: $0.element, trashPath: "/u/.Trash/item\($0.offset)", binID: "caches")
        })
    }

    @Test func recordsAndReloads() throws {
        var history = HaulHistory(directory: support.url)
        let first = haul(100, 200)
        var second = haul(50)
        second = Haul(id: second.id, date: second.date, trigger: .binDay, items: second.items)
        history.record(first)
        history.record(second)
        history.record(Haul(date: Date(), trigger: .manual, items: [])) // empty: ignored
        try history.save()

        let again = HaulHistory(directory: support.url)
        #expect(again.hauls == history.hauls)
        #expect(again.hauls.count == 2)
        #expect(again.latest?.trigger == .binDay)
        #expect(again.lifetime == HaulTotals(bytes: 350, items: 3, hauls: 2))
        #expect(again.haul(id: first.id)?.items.first?.trashPath == "/u/.Trash/item0")
    }

    @Test func trimmingKeepsTheNewestAndNeverLosesLifetimeTotals() throws {
        var history = HaulHistory(directory: support.url, cap: 3)
        var ids: [UUID] = []
        for i in 1...5 {
            let h = haul(Int64(i * 10))
            ids.append(h.id)
            history.record(h)
        }
        #expect(history.hauls.map(\.id) == Array(ids.suffix(3)))
        #expect(history.lifetime == HaulTotals(bytes: 150, items: 5, hauls: 5))
        try history.save()
        let again = HaulHistory(directory: support.url, cap: 2)
        #expect(again.hauls.map(\.id) == Array(ids.suffix(2)))
        #expect(again.lifetime.bytes == 150)
    }

    @Test func putBackItemsStopCountingAsHauled() {
        var history = HaulHistory(directory: nil)
        let h = haul(100, 200)
        history.record(h)
        history.markRestored(haulID: h.id, originalPaths: ["/u/item0"])
        #expect(history.latest?.restoration == .partly)
        #expect(history.lifetime == HaulTotals(bytes: 200, items: 1, hauls: 1))
        history.markRestored(haulID: h.id, originalPaths: ["/u/item0", "/u/item1"]) // item0 twice: counted once
        #expect(history.latest?.restoration == .fully)
        #expect(history.lifetime == HaulTotals(bytes: 0, items: 0, hauls: 1))
    }

    @Test func legacyTallyIsImportedOnceAndSurvivesAReload() throws {
        var history = HaulHistory(directory: support.url)
        history.record(haul(10))
        let first = history.importLegacy(bytes: 5_000, rounds: 3)
        let second = history.importLegacy(bytes: 5_000, rounds: 3)
        #expect(first)
        #expect(!second)
        #expect(history.lifetime == HaulTotals(bytes: 5_010, items: 1, hauls: 4))
        try history.save()

        var again = HaulHistory(directory: support.url)
        #expect(again.importedLegacy)
        let third = again.importLegacy(bytes: 5_000, rounds: 3)
        #expect(!third)
        #expect(again.lifetime.bytes == 5_010)
    }
}
