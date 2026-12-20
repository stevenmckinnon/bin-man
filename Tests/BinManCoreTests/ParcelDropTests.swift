import Foundation
import Testing
@testable import BinManCore

struct ParcelDropTests {
    @Test func theVanComesInStopsTossesAndGoes() {
        for cols in [140, 235, 350] {
            let drop = ParcelDrop(streetCols: cols)
            let start = drop.state(at: 0)
            #expect(start.parcel == .inVan && !start.parked)
            #expect((start.vanX ?? 0) >= Double(cols), "starts off the right edge")

            let arriving = drop.state(at: drop.driveIn - 0.01)
            #expect(arriving.parcel == .inVan && (arriving.vanX ?? -1) > drop.stopX)

            let tossing = drop.state(at: drop.driveIn + ParcelDrop.toss / 2)
            #expect(tossing.parked && tossing.vanX == drop.stopX)
            if case .flying(let p) = tossing.parcel { #expect(p > 0.4 && p < 0.6) } else { Issue.record("not flying") }

            let leaving = drop.state(at: drop.driveIn + ParcelDrop.toss + ParcelDrop.pause + 0.1)
            #expect(leaving.parcel == .landed && !leaving.parked && (leaving.vanX ?? 0) < drop.stopX)

            let done = drop.state(at: drop.duration + 0.01)
            #expect(done.vanX == nil && done.parcel == .landed)
            #expect(drop.state(at: 1_000).vanX == nil)
        }
    }

    @Test func itMovesOnlyLeftward() {
        let drop = ParcelDrop(streetCols: 235)
        var last = Double.infinity
        for step in 0...200 {
            let x = drop.state(at: drop.duration * Double(step) / 200).vanX ?? -.infinity
            #expect(x <= last)
            last = x
        }
    }

    @Test func aFewSecondsAtMost() {
        #expect(ParcelDrop(streetCols: 140).duration < 4)
        #expect(ParcelDrop(streetCols: 400).duration < 7)
        #expect(ParcelDrop(streetCols: 0).duration > 0)
    }
}
