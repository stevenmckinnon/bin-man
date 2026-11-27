import BinManCore
import Foundation

/// The pretend home folder `--ui-smoke` works in: a few of every kind of thing the bins look for,
/// all made here, inside the stand-in home (`--home`, which must itself sit inside the real home so
/// collection uses the user's real Trash, exactly as the shipped app would). Nothing outside that
/// folder is created or touched.
@MainActor
enum SmokeFixture {
    /// The files dragged onto him and collected for real, so the run can show where they went.
    static let e2eNames = ["binman-e2e-report.txt", "binman-e2e-photo-copy.jpg", "binman-e2e-folder"]

    /// Back-dates when a file "arrived" in its folder (Downloads counts that as touching it).
    private static func setAddedDate(_ date: Date, path: String) {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_ADDEDTIME)
        var time = timespec(tv_sec: Int(date.timeIntervalSince1970), tv_nsec: 0)
        _ = setattrlist(path, &list, &time, MemoryLayout<timespec>.size, 0)
    }

    /// Builds the fixture under `home`. Refuses to touch anything outside the isolated home.
    static func build(home: URL) throws {
        guard AppPaths.isIsolated, let isolatedHome = AppPaths.isolation?.home,
              PathPolicy.realPath(home.path) == PathPolicy.realPath(isolatedHome.path) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let fm = FileManager.default
        let old = Date().addingTimeInterval(-400 * 86_400)
        func file(_ relative: String, kb: Int, modified: Date? = nil) throws {
            let url = home.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Random bytes, so APFS can't make them free and sizes are honest.
            var bytes = [UInt8](repeating: 0, count: kb * 1024)
            for i in stride(from: 0, to: bytes.count, by: 97) { bytes[i] = UInt8.random(in: 0...255) }
            try Data(bytes).write(to: url)
            if let modified {
                try fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
                setAddedDate(modified, path: url.path)
            }
        }
        // Caches: a handful of apps.
        try file("Library/Caches/com.example.Paintbox/cache.db", kb: 900)
        try file("Library/Caches/com.example.Paintbox/thumbs/1.bin", kb: 300)
        try file("Library/Caches/com.example.Radio/stream.cache", kb: 640)
        try file("Library/Caches/org.example.Mapper/tiles.bin", kb: 420)
        try file("Library/Caches/net.example.Notes/index", kb: 210)
        // Logs.
        try file("Library/Logs/Paintbox/paintbox.log", kb: 160)
        try file("Library/Logs/old-crash.log", kb: 60)
        // Xcode: two sources, so the bin has section headers.
        try file("Library/Developer/Xcode/DerivedData/CrabGame-fhqzwx/Build/index.bin", kb: 1_400)
        try file("Library/Developer/Xcode/DerivedData/ShopApp-aaqzzr/Build/index.bin", kb: 800)
        try file("Library/Developer/CoreSimulator/Caches/dyld/cache.bin", kb: 700)
        // Package caches.
        try file(".npm/_cacache/index-v5/aa/bb", kb: 520)
        // Downloads: old and new.
        try file("Downloads/Paintbox-Installer.dmg", kb: 1_100, modified: old)
        try file("Downloads/IMG_0001 (1) copy.jpg", kb: 340, modified: old)
        try file("Downloads/old-paper.pdf", kb: 200, modified: old)
        try file("Downloads/fresh.pdf", kb: 90)
        // Backups.
        try file("Library/Developer/Xcode/Archives/2025-01-01/CrabGame.xcarchive/Info.plist", kb: 220)
        // The pretend Trash, for emptying the skip without going near the real one.
        try file(".Trash/smoke-old-thing.txt", kb: 120)
        // Head office's sample proposal points at these.
        try file("Developer/old-shop-app/node_modules/left-pad/index.js", kb: 300)
        try file("Developer/old-shop-app/dist/app.js", kb: 120)
        try file("Developer/crab-game/.build/debug/crab", kb: 400)
        try file("Library/Developer/Xcode/DerivedData/CrabGame-fhqzwx/Logs/build.log", kb: 30)
        // Things dragged onto him: a file, another, and a folder.
        try file("Desktop/e2e/\(e2eNames[0])", kb: 48)
        try file("Desktop/e2e/\(e2eNames[1])", kb: 96)
        try file("Desktop/e2e/\(e2eNames[2])/inside.txt", kb: 12)
        // Not allowed: a link, and something private.
        try fm.createDirectory(at: home.appendingPathComponent(".ssh"), withIntermediateDirectories: true)
        try file(".ssh/id_test", kb: 1)
        let link = home.appendingPathComponent("Desktop/e2e/link-to-documents")
        try? fm.removeItem(at: link)
        try fm.createDirectory(at: home.appendingPathComponent("Documents/Precious"), withIntermediateDirectories: true)
        try file("Documents/Precious/thesis.txt", kb: 20)
        try fm.createSymbolicLink(at: link, withDestinationURL: home.appendingPathComponent("Documents/Precious"))
    }
}
