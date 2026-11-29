import Foundation
import Testing
@testable import BinManCore

@Suite struct BulkSizerTests {
    @Test func matchesTheReferenceWalkAndIgnoresLinks() throws {
        let home = try TempDir(), outside = try TempDir()
        try outside.file("huge", bytes: 2_000_000)
        for i in 0..<400 { try home.file("tree/d\(i % 17)/e\(i % 5)/f\(i)", bytes: 1_000 + i * 37) }
        try home.file("tree/linked-original", bytes: 300_000)
        try FileManager.default.linkItem(at: home.path("tree/linked-original"), to: home.path("tree/d1/hardlink"))
        try home.link("tree/d2/to-outside-dir", to: outside.url)
        try home.link("tree/d3/to-outside-file", to: outside.path("huge"))

        let flag = CancellationFlag()
        let reference = try #require(FileWalker.allocatedSize(atPath: home.path("tree").path, cancel: flag))
        for threads in [1, 3, 8] {
            #expect(BulkSizer.allocatedSize(atPath: home.path("tree").path, policy: PathPolicy(home: home.url, moveFacts: AlwaysMovable()), threads: threads, cancel: flag) == reference)
        }
        // Links to the 2 MB file outside weren't followed, and the hard link counted once:
        // taking all the links away changes nothing.
        for link in ["tree/d1/hardlink", "tree/d2/to-outside-dir", "tree/d3/to-outside-file"] {
            try FileManager.default.removeItem(at: home.path(link))
        }
        #expect(BulkSizer.allocatedSize(atPath: home.path("tree").path, policy: PathPolicy(home: home.url, moveFacts: AlwaysMovable()), cancel: flag) == reference)
    }

    @Test func handlesFilesMissingPathsAndLinkRoots() throws {
        let home = try TempDir()
        try home.file("one", bytes: 50_000)
        try home.link("link", to: home.path("one"))
        let flag = CancellationFlag()
        #expect((BulkSizer.allocatedSize(atPath: home.path("one").path, policy: PathPolicy(home: home.url, moveFacts: AlwaysMovable()), cancel: flag) ?? 0) >= 50_000)
        #expect(BulkSizer.allocatedSize(atPath: home.path("link").path, policy: PathPolicy(home: home.url, moveFacts: AlwaysMovable()), cancel: flag) == 0)
        #expect(BulkSizer.allocatedSize(atPath: home.path("nope").path, policy: PathPolicy(home: home.url, moveFacts: AlwaysMovable()), cancel: flag) == 0)
    }

    @Test func stopsWhenCancelled() throws {
        let home = try TempDir()
        for i in 0..<200 { try home.file("tree/d\(i)/f", bytes: 1) }
        let flag = CancellationFlag()
        flag.cancel()
        #expect(BulkSizer.allocatedSize(atPath: home.path("tree").path, policy: PathPolicy(home: home.url, moveFacts: AlwaysMovable()), cancel: flag) == nil)
    }
}
