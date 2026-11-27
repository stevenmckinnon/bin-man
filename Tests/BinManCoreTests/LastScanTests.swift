import Foundation
import Testing
@testable import BinManCore

@Suite struct LastScanTests {
    // ISO 8601 keeps whole seconds, so test dates are whole seconds.
    let when = Date(timeIntervalSince1970: 1_790_000_000)

    func sampleResults(home: URL) -> (bins: [CleanupCategory], results: [ScanResult]) {
        let bins = CleanupCategory.catalog(home: home)
        let xcode = bins.first { $0.id == "xcode" }!
        let trash = bins.first { $0.id == "trash" }!
        let results = [
            ScanResult(category: xcode, items: [
                ScanItem(url: home.appendingPathComponent("Library/Developer/Xcode/DerivedData/App-abc"), bytes: 5_000,
                         modified: when, sourceID: "xcode.deriveddata"),
                ScanItem(url: home.appendingPathComponent("Library/Developer/Xcode/iOS DeviceSupport/18.0"), bytes: 3_000,
                         modified: nil, sourceID: "xcode.ios-devicesupport"),
            ], scannedAt: when),
            ScanResult(category: trash, items: [], note: Voice.binNoAccess, unreadableSourceIDs: ["trash.user"], scannedAt: when),
        ]
        return (bins, results)
    }

    @Test func roundTripsThroughDisk() throws {
        let dir = try TempDir()
        let home = dir.path("home")
        let (bins, results) = sampleResults(home: home)
        let store = LastScanStore(url: dir.path("nested/BinMan/last-scan.json"))
        let file = LastScanFile(results: results, savedAt: when)
        try store.save(file)

        let loaded = try #require(store.load())
        #expect(loaded == file)
        #expect(loaded.schemaVersion == 1)

        let back = loaded.results(for: bins)
        #expect(back.map(\.id) == ["xcode", "trash"])
        #expect(back[0].items == results[0].items)
        #expect(back[0].sections.map(\.source.id) == ["xcode.deriveddata", "xcode.ios-devicesupport"])
        #expect(back[1].note == Voice.binNoAccess)
        #expect(back[1].unreadableSourceIDs == ["trash.user"])
        #expect(loaded.bins[0].totalBytes == 8_000)
        #expect(loaded.bins[0].sources.first { $0.id == "xcode.deriveddata" }?.totalBytes == 5_000)
    }

    @Test func writesTheDocumentedShape() throws {
        let dir = try TempDir()
        let (_, results) = sampleResults(home: dir.path("home"))
        let store = LastScanStore(url: dir.path("last-scan.json"))
        try store.save(LastScanFile(results: results, savedAt: when))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == 1)
        #expect(json["savedAt"] as? String == "2026-09-21T14:13:20Z")
        let bin = try #require((json["bins"] as? [[String: Any]])?.first)
        #expect(bin["id"] as? String == "xcode")
        #expect(bin["safety"] as? String == "safe")
        let item = try #require((bin["items"] as? [[String: Any]])?.first)
        #expect(Set(item.keys) == ["path", "bytes", "modified", "sourceID"])
    }

    @Test func refusesUnknownVersionsAndJunk() throws {
        let dir = try TempDir()
        let store = LastScanStore(url: dir.path("last-scan.json"))
        #expect(store.load() == nil)
        try Data(#"{"schemaVersion": 99, "savedAt": "2026-01-01T00:00:00Z", "bins": []}"#.utf8).write(to: store.url)
        #expect(store.load() == nil)
        try Data("not json".utf8).write(to: store.url)
        #expect(store.load() == nil)
    }

    @Test func dropsBinsAndSourcesThatNoLongerExist() throws {
        let dir = try TempDir()
        let home = dir.path("home")
        let (bins, results) = sampleResults(home: home)
        let file = LastScanFile(results: results, savedAt: when)
        let fewer = bins.filter { $0.id != "trash" }.map { bin -> CleanupCategory in
            guard bin.id == "xcode" else { return bin }
            return CleanupCategory(id: bin.id, name: bin.name, shortName: bin.shortName, detail: bin.detail, quip: bin.quip,
                                   symbol: bin.symbol, safety: bin.safety,
                                   sources: bin.sources.filter { $0.id != "xcode.ios-devicesupport" })
        }
        let back = file.results(for: fewer)
        #expect(back.map(\.id) == ["xcode"])
        #expect(back[0].items.map(\.sourceID) == ["xcode.deriveddata"])
    }
}
