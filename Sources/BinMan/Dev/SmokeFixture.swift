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

        // Old projects, in a folder only found once it's added ("Add a project folder…").
        try file("Work-e2e/old-shop/package.json", kb: 1, modified: old)
        try file("Work-e2e/old-shop/src/index.js", kb: 4, modified: old)
        try file("Work-e2e/old-shop/node_modules/left-pad/index.js", kb: 600, modified: old)
        try file("Work-e2e/old-shop/.next/cache/a.bin", kb: 200, modified: old)
        try file("Work-e2e/old-swift/Package.swift", kb: 1, modified: old)
        try file("Work-e2e/old-swift/Sources/main.swift", kb: 2, modified: old)
        try file("Work-e2e/old-swift/.build/debug/thing", kb: 700, modified: old)
        try file("Work-e2e/busy-app/package.json", kb: 1, modified: old)
        try file("Work-e2e/busy-app/node_modules/x/index.js", kb: 300, modified: old)
        try file("Work-e2e/busy-app/src/today.js", kb: 2)                       // worked on today
        try file("Work-e2e/no-manifest/build/output.bin", kb: 300, modified: old)  // a build folder alone: never

        // What a removed app left (0.14): crumbs, and data that's only ever ticked by hand. Nothing
        // recent anywhere in it, folders included. And one that changed today: never listed.
        let movedOut = ["Library/Caches/\(goneID)", "Library/Saved Application State/\(goneID).savedState",
                        "Library/Application Support/\(goneID)"]
        try file(movedOut[0] + "/cache.db", kb: 700, modified: old)
        try file(movedOut[1] + "/window.data", kb: 8, modified: old)
        try file(movedOut[2] + "/drawings.db", kb: 300, modified: old)
        try file("Library/Preferences/\(goneID).plist", kb: 4, modified: old)
        for folder in movedOut { try fm.setAttributes([.modificationDate: old], ofItemAtPath: home.appendingPathComponent(folder).path) }
        try file("Library/Application Support/org.zz-e2e-busy.Plotter/today.db", kb: 90)
        // A downloaded model, and things beside it that are never touched.
        try file(".lmstudio/models/acme/tiny-model/weights.gguf", kb: 1_600)
        try file(".lmstudio/settings.json", kb: 2)

        // Can't move: "root-owned" logs (by the smoke run's stand-in facts), and a cache the Trash refuses.
        try file("Library/Logs/binman-e2e-system-logs/daemon.log", kb: 80)
        try file("Library/Caches/binman-e2e-stuck/cache.db", kb: 150)
        try buildSurvey(home: home) { try file($0, kb: $1, modified: $2) }
        try buildApps(home: home)
    }

    /// For the weigh-in: a lump nobody knows, one with something private in it, a simulator, and a
    /// folder that won't open.
    static let lump = "binman-e2e-lump"
    private static func buildSurvey(home: URL, file: (String, Int, Date?) throws -> Void) throws {
        try file("Documents/\(lump)/blob.bin", 6_000, nil)
        try file("Documents/binman-e2e-mixed/film.bin", 2_000, nil)
        try file("Documents/binman-e2e-mixed/Family.photoslibrary/original", 2_000, nil)
        // Old enough for the Downloads bin, but with something private inside: held, never offered.
        let old = Date().addingTimeInterval(-400 * 86_400)
        try file("Downloads/binman-e2e-private/plain.bin", 200, old)
        try file("Downloads/binman-e2e-private/Family.photoslibrary/original", 400, old)
        let privateFolder = home.appendingPathComponent("Downloads/binman-e2e-private")
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: privateFolder.path)
        setAddedDate(old, path: privateFolder.path)
        let device = "Library/Developer/CoreSimulator/Devices/E2E0E2E0-0000-0000-0000-000000000000"
        try file(device + "/data/blob.bin", 3_000, nil)
        try PropertyListSerialization.data(fromPropertyList: ["name": "iPhone E2E", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-0"],
                                           format: .xml, options: 0)
            .write(to: home.appendingPathComponent(device + "/device.plist"))
    }

    /// The fake Applications folder (`<stand-in home>/Applications`, the only one an isolated run
    /// may uninstall from) and what the apps in it leave in the stand-in Library.
    static let goneID = "com.zz-e2e-gone.Sketchette"
    static let gadget = "binman-e2e-Gadget.app"
    static let gadgetID = "com.example.gadget"

    static func buildApps(home: URL) throws {
        let fm = FileManager.default
        let apps = home.appendingPathComponent("Applications", isDirectory: true)
        func app(_ name: String, id: String?, display: String? = nil, executable: Bool = true) throws {
            let url = apps.appendingPathComponent(name)
            try fm.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            var info: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleShortVersionString": "2.1"]
            if let id { info["CFBundleIdentifier"] = id }
            if let display { info["CFBundleName"] = display }
            if executable {
                info["CFBundleExecutable"] = "Main"
                try Data(repeating: 0xCF, count: 200_000).write(to: url.appendingPathComponent("Contents/MacOS/Main"))
            }
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: url.appendingPathComponent("Contents/Info.plist"))
        }
        func library(_ relative: String, kb: Int = 64) throws {
            let url = home.appendingPathComponent("Library").appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x42, count: kb * 1024).write(to: url)
        }
        try app(gadget, id: gadgetID, display: "Gadget")
        try app("binman-e2e-Gadget Pro.app", id: "com.example.gadget.pro", display: "Gadget Pro")
        try app("binman-e2e-Fake Apple.app", id: "com.apple.e2e-fake")
        try app("binman-e2e-Me.app", id: "uk.co.stevenmckinnon.binman.e2e")
        try app("binman-e2e-Locked.app", id: "com.example.locked", display: "Locked")
        try app("binman-e2e-Kept.app", id: "com.example.kept")
        // A folder with an app's name, full of someone's documents.
        try fm.createDirectory(at: apps.appendingPathComponent("binman-e2e-Docs.app"), withIntermediateDirectories: true)
        try Data("Dear diary".utf8).write(to: apps.appendingPathComponent("binman-e2e-Docs.app/letter.txt"))
        // A link to Gadget, and an app outside every Applications folder.
        try? fm.removeItem(at: apps.appendingPathComponent("binman-e2e-Link.app"))
        try fm.createSymbolicLink(at: apps.appendingPathComponent("binman-e2e-Link.app"), withDestinationURL: apps.appendingPathComponent(gadget))
        let stray = home.appendingPathComponent("Desktop/e2e/binman-e2e-Stray.app")
        try fm.createDirectory(at: stray.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1000).write(to: stray.appendingPathComponent("Contents/MacOS/Main"))
        let strayInfo: [String: Any] = ["CFBundleIdentifier": "com.example.stray", "CFBundleExecutable": "Main"]
        try PropertyListSerialization.data(fromPropertyList: strayInfo, format: .xml, options: 0)
            .write(to: stray.appendingPathComponent("Contents/Info.plist"))
        // Gadget's things: confident by bundle id, possible by name, and the maker's shared folder.
        try library("Caches/com.example.gadget/cache.db", kb: 900)
        try library("Preferences/com.example.gadget.plist", kb: 4)
        try library("Containers/com.example.gadget/Data/Library/Preferences/com.example.gadget.plist", kb: 8)
        try library("Saved Application State/com.example.gadget.savedState/window.data", kb: 4)
        try library("Application Support/Gadget/notes.db", kb: 200)               // name only: possible
        try library("Application Support/com.example/shared.db", kb: 50)          // the maker's: shared with Gadget Pro
        try library("Caches/com.example.gadget.pro/cache.db", kb: 300)            // Gadget Pro's, not Gadget's
        // Locked's (made unwritable by the run: the leftovers-only tidy).
        // Inside Gadget, and named after it: its updater. One that only looks like it has no name.
        let agent = apps.appendingPathComponent(gadget + "/Contents/Library/LoginItems/Agent.app/Contents")
        try fm.createDirectory(at: agent, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": gadgetID + ".agent"], format: .xml, options: 0)
            .write(to: agent.appendingPathComponent("Info.plist"))
        try library("Logs/com.example.gadget.agent/agent.log", kb: 40)
        try library("Logs/com.example.gadget.pretender/x.log", kb: 30)
        try library("Caches/com.example.locked/cache.db", kb: 400)
        try library("Preferences/com.example.locked.plist", kb: 4)
        try library("Application Support/com.example.locked/library.db", kb: 120)
    }
}
