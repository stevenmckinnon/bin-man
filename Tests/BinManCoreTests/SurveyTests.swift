import Foundation
import os
import Testing
@testable import BinManCore

private func options(floor: Int64 = 1, threads: Int = 4) -> SurveyOptions {
    var o = SurveyOptions()
    o.floor = floor
    o.threads = threads
    return o
}

private func policy(_ home: TempDir, keep: KeepList = KeepList()) -> PathPolicy {
    PathPolicy(home: home.url, keep: keep, moveFacts: AlwaysMovable())
}

private func survey(_ home: TempDir, _ o: SurveyOptions = options()) -> DiskSurvey {
    let s = DiskSurvey(policy: policy(home), options: o)
    s.runToEnd()
    return s
}

/// What the plain `fts` walk makes of a folder: the independent reference.
private func size(_ url: URL) -> Int64 {
    FileWalker.allocatedSize(atPath: url.path, cancel: CancellationFlag()) ?? -1
}

/// Every folder's rows come to its total, all the way down.
private func addsUp(_ s: DiskSurvey, _ path: [String] = []) -> Bool {
    guard let folder = s.folder(path, limit: 1_000) else { return false }
    guard folder.rows.reduce(Int64(0), { $0 + $1.bytes }) == folder.bytes else { return false }
    return folder.rows.filter(\.canDrillIn).allSatisfy { addsUp(s, path + [$0.name]) }
}

private func names(_ folder: SurveyFolder?) -> [String] { folder?.rows.filter(\.isItem).map(\.name) ?? [] }

/// Every name a survey will show, anywhere.
private func everyName(_ s: DiskSurvey, _ path: [String] = []) -> [String] {
    guard let folder = s.folder(path, limit: 1_000) else { return [] }
    return folder.rows.map(\.name) + folder.rows.filter(\.canDrillIn).flatMap { everyName(s, path + [$0.name]) }
}

@Suite struct SurveyTests {
    // MARK: Adding up

    @Test func totalsMatchTheReferenceAndAddUpAtEveryLevel() throws {
        let home = try TempDir()
        for i in 0..<300 { try home.file("Stuff/d\(i % 13)/e\(i % 5)/f\(i)", bytes: 1_000 + i * 331) }
        try home.file("Movies/long.mov", bytes: 900_000)
        try home.file("top.txt", bytes: 5_000)
        for threads in [1, 3, 8] {
            for floor in [Int64(1), 100_000, 10_000_000] {
                let s = survey(home, options(floor: floor, threads: threads))
                let p = s.progress
                #expect(p.state == .finished)
                #expect(p.bytes == size(home.url))
                #expect(p.files == 302)
                #expect(addsUp(s))
            }
        }
        let s = survey(home)
        #expect(names(s.folder()) == ["Stuff", "Movies", "top.txt"])
        #expect(s.folder(["Stuff", "d1"])?.bytes == size(home.path("Stuff/d1")))
        #expect(s.folder(["Movies"])?.rows.first?.bytes == size(home.path("Movies/long.mov")))
        #expect(s.folder(["Nope"]) == nil)
    }

    @Test func smallThingsAreFoldedButStillCounted() throws {
        let home = try TempDir()
        try home.file("Big/whale", bytes: 2_000_000)
        for i in 0..<50 { try home.file("Big/little\(i)/a", bytes: 4_000) }
        for i in 0..<20 { try home.file("Big/crumb\(i)", bytes: 4_000) }
        let s = survey(home, options(floor: 1_000_000))
        let big = try #require(s.folder(["Big"]))
        #expect(names(big) == ["whale"])
        let smaller = try #require(big.rows.first { $0.kind == .smaller })
        #expect(smaller.files == 70)
        #expect(addsUp(s))
        // Folded folders aren't held.
        #expect(s.keptCount == 3) // home, Big, whale
    }

    @Test func onlySoManyRowsAndTheRestInOneLine() throws {
        let home = try TempDir()
        for i in 0..<60 { try home.file("f\(i)", bytes: 10_000 + i * 4_096) }
        var o = options()
        o.filesPerFolder = 10
        let s = survey(home, o)
        #expect(names(s.folder()).count == 10)
        #expect(names(s.folder()).first == "f59")
        #expect(addsUp(s))
        let five = try #require(s.folder([], limit: 5))
        #expect(names(five).count == 5)
        #expect(five.rows.reduce(0) { $0 + $1.bytes } == five.bytes)
    }

    @Test func memoryHasACeiling() throws {
        let home = try TempDir()
        for i in 0..<1_500 { try home.file("a\(i % 30)/b\(i)/f", bytes: 4_096) }
        var o = options(floor: 1)
        o.ceiling = 200
        let s = survey(home, o)
        let p = s.progress
        #expect(p.files == 1_500)
        #expect(p.bytes == size(home.url))
        #expect(p.floor > 1)
        #expect(s.keptCount < 1_000)
        #expect(addsUp(s))
    }

    // MARK: Links

    @Test func hardLinksCountOnce() throws {
        let home = try TempDir()
        try home.file("a/original", bytes: 400_000)
        for i in 0..<20 {
            try home.dir("b\(i)")
            try FileManager.default.linkItem(at: home.path("a/original"), to: home.path("b\(i)/again"))
        }
        for threads in [1, 8] {
            let s = survey(home, options(threads: threads))
            #expect(s.progress.bytes == size(home.url))
            #expect(s.progress.files == 1)
            #expect(addsUp(s))
        }
    }

    @Test func linksAreNeverFollowedAndLoopsEnd() throws {
        let home = try TempDir(), outside = try TempDir()
        try outside.file("huge", bytes: 3_000_000)
        try home.file("real/f", bytes: 10_000)
        try home.link("real/loop", to: home.path("real"))
        try home.link("real/up", to: home.url)
        try home.link("outside", to: outside.url)
        try home.link("outside-file", to: outside.path("huge"))
        try home.link("a", to: home.path("b"))
        try home.link("b", to: home.path("a"))
        let s = survey(home)
        #expect(s.progress.files == 1)
        #expect(s.progress.bytes == size(home.path("real/f")))
        #expect(!everyName(s).contains("huge"))
        #expect(!everyName(s).contains("outside"))
    }

    @Test func aFolderSwappedForALinkMidWalkIsNotFollowed() throws {
        let home = try TempDir(), outside = try TempDir()
        try outside.file("inner/secret", bytes: 2_000_000)
        try home.file("victim/inner/f", bytes: 10_000)
        try home.file("other", bytes: 10_000)
        var o = options(threads: 1)
        let victim = home.path("victim"), target = outside.url, base = home.url.path
        // Home's been listed, "victim" is waiting to be read: swap it (and its parent link) now.
        o.afterRead = { path in
            guard path == base else { return }
            try? FileManager.default.removeItem(at: victim)
            try? FileManager.default.createSymbolicLink(at: victim, withDestinationURL: target)
        }
        let s = survey(home, o)
        #expect(s.progress.state == .finished)
        #expect(!everyName(s).contains("secret"))
        #expect(s.progress.bytes == size(home.path("other")))
    }

    @Test func openRefusesALinkAnywhereOnThePath() throws {
        let home = try TempDir()
        try home.file("real/deep/f")
        try home.link("link", to: home.path("real"))
        #expect(DiskSurvey.openFolder(home.path("link/deep").path) < 0)
        #expect(errno == ELOOP)
        let fd = DiskSurvey.openFolder(home.path("real/deep").path)
        #expect(fd >= 0)
        close(fd)
    }

    // MARK: Where he doesn't go

    @Test func privatePlacesAreNeverListed() throws {
        let home = try TempDir()
        let secrets = [".ssh/id_secret", ".SSH2/fine", "Library/Mail/secret-letter", "Library/Messages/Attachments/secret-photo",
                       "Library/Application Support/Google/Chrome/secret-profile", "Library/Application Support/Google/Other/fine2",
                       "Library/Mobile Documents/com~apple~CloudDocs/secret-doc", "Library/CloudStorage/secret-drive",
                       "Pictures/Photos Library.photoslibrary/secret-original", "Pictures/Old/More.PhotosLibrary/secret-too",
                       "Library/Application Support/BinMan/secret-kerb", "vault.keychain-db", "stuff/secret.keychain", ".netrc"]
        for s in secrets { try home.file(s, bytes: 50_000) }
        try home.file("Documents/plain", bytes: 50_000)
        for depth in [1, 48] {
            var o = options()
            o.depth = depth
            let s = survey(home, o)
            let all = everyName(s)
            #expect(!all.contains { $0.contains("secret") }, "\(all)")
            #expect(!all.contains { $0.contains("photoslibrary") || $0.contains("keychain") || $0 == ".netrc" || $0 == ".ssh" || $0 == "Chrome" }, "\(all)")
            // Not measured either: only the three plain files.
            #expect(s.progress.files == 3)
            #expect(s.progress.bytes == size(home.path("Documents/plain")) * 3)
            #expect(s.progress.privatePlaces == 12)
            #expect(s.progress.privateWhys.contains("your mail"))
            #expect(addsUp(s))
        }
        let s = survey(home)
        let row = try #require(s.folder(["Library"])?.rows.first { $0.kind == .privatePlaces })
        #expect(row.files == 4) // Mail, Messages, Mobile Documents, CloudStorage
        #expect(row.bytes == 0)
        #expect(s.folder([])?.rows.first { $0.name == "Pictures" }?.privateInside == 2)
        #expect(s.folder(["Library", "Application Support"])?.rows.first { $0.name == "Google" }?.privateInside == 1)
    }

    @Test func thePrivatePlacesAreExactlyThePolicys() throws {
        let home = try TempDir()
        let p = policy(home)
        let places = PrivatePlaces()
        for entry in PathPolicy.sensitive {
            let lower = entry.path.lowercased()
            #expect(places.why(relative: lower) == entry.why)
            #expect(!p.mayListResolved(home.url.path + "/" + entry.path))
            var parent = (lower as NSString).deletingLastPathComponent
            while !parent.isEmpty {
                #expect(places.couldContain(parent))
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        for ext in PathPolicy.sensitiveExtensions.keys {
            for name in ["x.\(ext)", "X.\(ext.uppercased())", "a.b.\(ext)"] {
                #expect(name.withCString { places.hasPrivateExtension($0, name.utf8.count) })
                #expect(!p.mayListResolved(home.url.path + "/" + name))
            }
        }
        for name in ["keychain", "photoslibrary", "x.keychains", "x.keychain.txt", ""] {
            #expect(!name.withCString { places.hasPrivateExtension($0, name.utf8.count) })
        }
    }

    @Test func aPrivateRootIsRefused() throws {
        let home = try TempDir()
        try home.file(".ssh/id_secret", bytes: 50_000)
        let s = DiskSurvey(policy: policy(home), root: home.path(".ssh"), options: options())
        #expect(s.runToEnd().files == 0)
        let outside = try TempDir()
        try outside.file("x", bytes: 5_000)
        #expect(DiskSurvey(policy: policy(home), root: outside.url, options: options()).runToEnd().files == 0)
        #expect(DiskSurvey(policy: policy(home), root: home.path("gone"), options: options()).runToEnd().state == .finished)
    }

    @Test func foldersThatWontOpenAreSaidSo() throws {
        let home = try TempDir()
        try home.file("open/f", bytes: 50_000)
        try home.file("shut/f", bytes: 50_000)
        try home.file("open/inner-shut/f", bytes: 50_000)
        chmod(home.path("shut").path, 0)
        chmod(home.path("open/inner-shut").path, 0)
        let s = survey(home, options(floor: 1_000_000_000))
        #expect(s.progress.notLooked == [.noPermission: 2])
        #expect(s.progress.bytes == size(home.path("open/f")))
        let shut = try #require(s.folder()?.rows.first { $0.name == "shut" })
        #expect(shut.kind == .notLooked(.noPermission))
        #expect(!shut.isMeasured)
        // Small or not, a folder with somewhere unopened in it keeps its row, and says so.
        let open = try #require(s.folder()?.rows.first { $0.name == "open" })
        #expect(open.notLookedInside == 1)
        #expect(addsUp(s))
    }

    @Test func guardedPlacesArentOpened() throws {
        let home = try TempDir()
        try home.file("Library/Containers/com.example.app/Data/secret", bytes: 50_000)
        try home.file("Library/Caches/fine", bytes: 50_000)
        var o = options()
        o.guarded = ["library/containers"]
        let s = survey(home, o)
        #expect(s.progress.files == 1)
        #expect(s.progress.notLooked == [.needsFullDiskAccess: 1])
        #expect(s.folder(["Library"])?.rows.last?.kind == .notLooked(.needsFullDiskAccess))
        #expect(s.progress.fullDiskAccessCount == 1)
    }

    @Test func whatsGuardedDependsOnFullDiskAccessAndTheRealHome() throws {
        let home = try TempDir()
        struct Facts: MoveFacts {
            var hasFullDiskAccess: Bool
            var guards = ""
            func hold(for path: String) -> HoldReason? { nil }
            func isGuarded(_ path: String) -> Bool { !guards.isEmpty && path.lowercased().contains(guards) }
        }
        func places(_ facts: Facts, real: URL) -> Set<String> {
            SurveyOptions.guardedPlaces(for: PathPolicy(home: home.url, moveFacts: facts), realHome: real)
        }
        #expect(places(Facts(hasFullDiskAccess: true), real: home.url).isEmpty)
        #expect(places(Facts(hasFullDiskAccess: false), real: home.url) == SurveyOptions.promptingPlaces)
        let other = try TempDir()
        #expect(places(Facts(hasFullDiskAccess: false), real: other.url).isEmpty)
        #expect(places(Facts(hasFullDiskAccess: false, guards: "/library/containers/"), real: other.url) == ["library/containers"])
    }

    @Test func anotherVolumeIsNotCrossed() throws {
        let home = try TempDir()
        try home.file("mine", bytes: 20_000)
        try home.dir("mounted")
        let image = home.path("disk.sparseimage").path
        func hdiutil(_ args: [String]) -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return -1 }
            p.waitUntilExit()
            return p.terminationStatus
        }
        guard hdiutil(["create", "-size", "8m", "-fs", "HFS+", "-type", "SPARSE", "-volname", "BinManTest", "-quiet", image]) == 0,
              hdiutil(["attach", image, "-mountpoint", home.path("mounted").path, "-nobrowse", "-quiet", "-noautoopen"]) == 0 else {
            return // no disk images here (a locked-down CI machine): the device check is still covered by the walk itself
        }
        defer { _ = hdiutil(["detach", home.path("mounted").path, "-force", "-quiet"]) }
        try Data(repeating: 1, count: 500_000).write(to: home.path("mounted/elsewhere"))
        let s = survey(home)
        #expect(s.progress.notLooked == [.otherVolume: 1])
        #expect(!everyName(s).contains("elsewhere"))
        #expect(s.folder()?.rows.contains { $0.name == "mounted" && $0.kind == .notLooked(.otherVolume) } == true)
        // Nor when it's where he's asked to start: another disk isn't his to look at.
        let there = DiskSurvey(policy: policy(home), root: home.path("mounted"), options: options()).runToEnd()
        #expect(there.files == 0)
        #expect(there.notLooked == [.otherVolume: 1])
        #expect(BulkSizer.measure(atPath: home.url.path, policy: policy(home), cancel: CancellationFlag()).notLooked == 1)
        let tools = MCPTools(environment: ToolEnvironment(home: home.url, supportDirectory: home.path("support"), appFolders: [], commandFolders: []))
        for name in ["measure", "list_folder", "largest_items", "find_dev_leftovers"] {
            let key = name == "find_dev_leftovers" ? "root" : "path"
            #expect(tools.call(name, arguments: [key: .string(home.path("mounted").path)])?.isError == true, "\(name)")
        }
        let listing = tools.call("list_folder", arguments: ["path": .string(home.url.path)])
        let row = listing?.result["items"]?.array?.first { $0["name"] == "mounted" }
        #expect(row?["other_disk"] == true)
        #expect(row?["bytes"] == nil)
    }

    @Test func cloudEntriesAreToldApartByTheirFlag() {
        // SF_DATALESS can't be set on a real file without a file provider, so the decision is
        // checked where it's made.
        let name = strdup("x")!
        defer { free(name) }
        var entry = BulkDirectory.Entry(name: name, nameLength: 1)
        #expect(!entry.isDataless)
        entry.flags = UInt32(SF_DATALESS)
        #expect(entry.isDataless)
        entry.flags = UInt32(UF_HIDDEN)
        #expect(!entry.isDataless)
        #expect(DiskSurvey.reason(EDEADLK) == .cloud)
        #expect(DiskSurvey.reason(EPERM) == .refused)
        #expect(DiskSurvey.reason(EACCES) == .noPermission)
        #expect(DiskSurvey.reason(ENOENT) == nil)
    }

    @Test func walkingChangesNoAccessTimes() throws {
        let home = try TempDir()
        try home.file("a/b/f", bytes: 5_000)
        let old = timeval(tv_sec: 1_000_000_000, tv_usec: 0)
        let paths = [home.path("a/b/f").path, home.path("a/b").path, home.path("a").path]
        for path in paths { var times = [old, old]; utimes(path, &times) }
        _ = survey(home)
        for path in paths {
            var st = stat()
            lstat(path, &st)
            #expect(st.st_atimespec.tv_sec == 1_000_000_000, "\(path)")
        }
    }

    // MARK: Packages and depth

    @Test func packagesAreOneRow() throws {
        let home = try TempDir()
        try home.file("Applications/Thing.app/Contents/MacOS/Thing", bytes: 300_000)
        try home.file("Applications/Thing.app/Contents/Resources/a/b/c", bytes: 100_000)
        try home.file("VMs/Windows.pvm/disk.hdd", bytes: 800_000)
        try home.file("Code/com.example.folder/f", bytes: 10_000)
        let s = survey(home)
        let app = try #require(s.folder(["Applications"])?.rows.first)
        #expect(app.kind == .package)
        #expect(!app.canDrillIn)
        #expect(app.bytes == size(home.path("Applications/Thing.app")))
        #expect(app.files == 2)
        #expect(s.folder(["Applications", "Thing.app"]) == nil)
        #expect(s.folder(["VMs"])?.rows.first?.kind == .package)
        #expect(s.folder(["Code"])?.rows.first?.kind == .folder)
        #expect(addsUp(s))
    }

    @Test func veryDeepTreesAreCountedToTheBottom() throws {
        let home = try TempDir()
        // Far past PATH_MAX: made (and later removed) a step at a time.
        var fd = open(home.url.path, O_RDONLY | O_DIRECTORY)
        let name = String(repeating: "d", count: 60)
        for _ in 0..<80 {
            #expect(mkdirat(fd, name, 0o755) == 0)
            let next = openat(fd, name, O_RDONLY | O_DIRECTORY)
            #expect(next >= 0)
            close(fd)
            fd = next
        }
        let file = openat(fd, "bottom", O_CREAT | O_WRONLY, 0o644)
        let data = [UInt8](repeating: 7, count: 40_000)
        #expect(write(file, data, data.count) == data.count)
        close(file)
        close(fd)
        let s = survey(home)
        #expect(s.progress.state == .finished)
        #expect(s.progress.files == 1)
        #expect(s.progress.bytes >= 40_000)
        #expect(s.progress.folders == 80)
        #expect(s.progress.notLookedTotal == 0)
        #expect(addsUp(s))
        // The rest of the clean-up: /bin/rm copes with any depth.
        let rm = Process()
        rm.executableURL = URL(fileURLWithPath: "/bin/rm")
        rm.arguments = ["-rf", home.path(name).path]
        try rm.run()
        rm.waitUntilExit()
    }

    // MARK: Stopping, and things changing

    @Test func stoppingKeepsWhatWasWeighedAndSaysPartial() throws {
        let home = try TempDir()
        for i in 0..<200 { try home.file("d\(i)/f", bytes: 8_000) }
        var o = options(threads: 2)
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let box = Box()
        o.afterRead = { _ in
            if reads.withLock({ $0 += 1; return $0 }) == 60 { box.survey?.stop() }
        }
        let s = DiskSurvey(policy: policy(home), options: o)
        box.survey = s
        let p = s.runToEnd()
        #expect(p.state == .stopped)
        #expect(p.isPartial)
        #expect(p.files > 0)
        #expect(p.files < 200)
        #expect(p.endedAt != nil)
        let folder = try #require(s.folder())
        #expect(folder.isPartial)
        #expect(!folder.isMeasuring)
        #expect(folder.rows.contains { $0.isPartial })
        #expect(addsUp(s))
        // Nothing arrives after it's stopped.
        Thread.sleep(forTimeInterval: 0.1)
        #expect(s.progress.files == p.files)
        s.start()
        #expect(s.progress.state == .stopped)
        box.survey = nil
    }

    private final class Box: @unchecked Sendable { var survey: DiskSurvey? }

    @Test func stopDoesntWaitForAFolderThatsStuck() throws {
        let home = try TempDir()
        try home.file("stuck/f", bytes: 8_000)
        let release = DispatchSemaphore(value: 0), reached = DispatchSemaphore(value: 0)
        var o = options(threads: 1)
        // A permission prompt that nobody answers.
        o.afterRead = { path in
            if path.hasSuffix("/stuck") { reached.signal(); release.wait() }
        }
        let s = DiskSurvey(policy: policy(home), options: o)
        s.start()
        reached.wait()
        #expect(s.progress.isWalking)
        let started = Date()
        s.stop()
        #expect(s.progress.state == .stopped)
        #expect(Date().timeIntervalSince(started) < 1)
        let before = s.progress.files
        release.signal()
        Thread.sleep(forTimeInterval: 0.1)
        #expect(s.progress.files == before) // what it found later is thrown away
    }

    @Test func cancellingThroughTheFlag() throws {
        let home = try TempDir()
        for i in 0..<50 { try home.file("d\(i)/f", bytes: 8_000) }
        let flag = CancellationFlag()
        flag.cancel()
        var o = options(threads: 1)
        o.afterRead = { _ in Thread.sleep(forTimeInterval: 0.02) }
        #expect(DiskSurvey(policy: policy(home), options: o).runToEnd(cancel: flag).state == .stopped)
    }

    @Test func foldersThatGoMidWalkAreSimplyNotThere() throws {
        let home = try TempDir()
        for i in 0..<30 { try home.file("d\(i)/f", bytes: 8_000) }
        var o = options(threads: 1)
        let base = home.url.path, urls = (0..<15).map { home.path("d\($0)") }
        o.afterRead = { path in
            guard path == base else { return }
            for url in urls { try? FileManager.default.removeItem(at: url) }
            // One comes back as a file.
            try? Data(repeating: 1, count: 9_000).write(to: urls[0])
        }
        let s = survey(home, o)
        #expect(s.progress.state == .finished)
        #expect(s.progress.files == 15)
        #expect(s.progress.notLookedTotal == 0)
        #expect(addsUp(s))
    }

    @Test func lookingWhileItWalksIsSafeAndAddsUp() throws {
        let home = try TempDir()
        for i in 0..<600 { try home.file("a\(i % 9)/b\(i % 40)/f\(i)", bytes: 5_000) }
        let s = DiskSurvey(policy: policy(home), options: options(floor: 20_000, threads: 6))
        s.start()
        var looks = 0
        // At least one look, however quickly the walk finishes: on a fast runner it can be over
        // before a `while` would check even once (it was, under Thread Sanitizer on CI).
        repeat {
            if let f = s.folder() { #expect(f.rows.reduce(Int64(0)) { $0 + $1.bytes } == f.bytes) }
            looks += 1
        } while !s.progress.isOver
        #expect(looks > 0)
        #expect(addsUp(s))
        #expect(s.progress.bytes == size(home.url))
    }

    // MARK: Simulators

    @Test func simulatorsAreNamedFromDevicePlistOnly() throws {
        let home = try TempDir()
        let booted = Date(timeIntervalSince1970: 1_790_000_000)
        func device(_ id: String, _ plist: [String: Any]?) throws {
            try home.file("Library/Developer/CoreSimulator/Devices/\(id)/data/blob", bytes: 100_000)
            guard let plist else { return }
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: home.path("Library/Developer/CoreSimulator/Devices/\(id)/device.plist"))
        }
        try device("AAAA", ["name": "iPhone 18 Pro", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-1", "lastBootedAt": booted])
        try device("BBBB", nil)
        try device("CCCC", ["name": 7])
        try home.file("Library/Developer/CoreSimulator/Devices/DDDD/device.plist", bytes: 100_000)
        // A device.plist that's a link isn't read.
        try home.file("elsewhere.plist", bytes: 10)
        try device("EEEE", nil)
        try home.link("Library/Developer/CoreSimulator/Devices/EEEE/device.plist", to: home.path("Library/Developer/CoreSimulator/Devices/AAAA/device.plist"))
        var o = options()
        o.namesSimulators = true
        let s = survey(home, o)
        let rows = try #require(s.folder(["Library", "Developer", "CoreSimulator", "Devices"])?.rows)
        #expect(rows.count == 5)
        #expect(rows.first { $0.name == "AAAA" }?.simulator == SimulatorDevice(name: "iPhone 18 Pro", runtime: "iOS 27.1", lastBooted: booted))
        for other in ["BBBB", "CCCC", "DDDD", "EEEE"] { #expect(rows.first { $0.name == other }?.simulator == nil) }
        #expect(SurveyPlace.handsOff("Library/Developer/CoreSimulator/Devices/AAAA") != nil)
        #expect(SurveyPlace.handsOff("Library/Developer/CoreSimulator/Devices/AAAA/data") != nil)
        #expect(SurveyPlace.handsOff("Library/Developer/CoreSimulator/Caches/dyld") == nil)
    }

    // MARK: What's known, and putting out

    @Test func unknownStaysUnknownAndNothingIsCalledSafe() {
        #expect(SurveyPlace.known("Library/Application Support/SomethingNew") == nil)
        #expect(SurveyPlace.known("Stuff") == nil)
        #expect(SurveyPlace.known("LIBRARY/Caches") != nil)
        #expect(SurveyPlace.known("VMs/Windows 11.PVM")?.handsOff != nil)
        for (path, place) in SurveyPlace.table {
            #expect(path == path.lowercased())
            for text in [place.note, place.handsOff ?? ""] {
                for word in ["safe", "can go", "delete it", "you don't need", "junk", "rubbish"] {
                    #expect(!text.lowercased().contains(word), "\(text)")
                }
            }
        }
    }

    @Test func findsTheBinThatLooksAfterAPlace() throws {
        let home = try TempDir()
        let bins = CleanupCategory.catalog(home: home.url)
        func bin(_ path: String, listed: [String: String] = [:]) -> String? {
            SurveyBins.bin(for: home.url.path + "/" + path, bins: bins, listed: listed)?.id
        }
        #expect(bin("Library/Caches") == "caches")
        #expect(bin("Library/Caches/com.example.app/x") == "caches")
        #expect(bin("Library/Caches/com.apple.thing") == nil) // left alone by the bin
        #expect(bin("Library/Caches/Homebrew/downloads") == "packages")
        #expect(bin("Library/Developer/Xcode/DerivedData/App-x") == "xcode")
        #expect(bin("Downloads") == "downloads")
        #expect(bin("Downloads/new.pdf") == nil) // it might not be old
        let old = home.url.path + "/Downloads/old.pdf"
        #expect(bin("Downloads/old.pdf", listed: [old: "downloads"]) == "downloads")
        #expect(bin("Movies/film.mov") == nil)
        #expect(bin(".Trash/x") == "trash")
        #expect(bin("Documents") == nil)
        #expect(bin("Library/Application Support/Thing") == nil)
    }

    @Test func modelsAreBigFilesAndOnlyWhole() throws {
        let home = try TempDir()
        try home.file(".cache/huggingface/hub/models--acme--tiny/blobs/x", bytes: 5_000)
        try home.file(".cache/huggingface/token", bytes: 50)
        try home.file(".lmstudio/models/acme/tiny/x.gguf", bytes: 5_000)
        try home.file(".lmstudio/credentials/key", bytes: 50)
        try home.file(".ollama/models/blobs/x", bytes: 5_000)
        try home.file(".ollama/models/manifests/x", bytes: 5_000)
        try home.file(".ollama/id_ed25519", bytes: 50)
        let bins = CleanupCategory.catalog(home: home.url)
        func bin(_ path: String) -> String? { SurveyBins.bin(for: home.url.path + "/" + path, bins: bins)?.id }
        for path in [".ollama", ".ollama/models", ".lmstudio", ".lmstudio/models", ".lmstudio/models/acme/tiny", ".cache/huggingface",
                     ".cache/huggingface/hub", ".cache/huggingface/hub/models--acme--tiny"] {
            #expect(bin(path) == "bigfiles", "\(path)")
            if SurveyPlace.known(path) != nil { #expect(SurveyPlace.known(path)?.note.contains("Big files looks after") == true, "\(path)") }
        }
        #expect(bin(".cache") == nil)
        // Whole models can go; parts of one, the tools' own things and the folders of models can't.
        for path in [".cache/huggingface/hub/models--acme--tiny", ".lmstudio/models/acme/tiny", ".ollama/models"] {
            #expect(verdict(home, path) == .allowed, "\(path)")
        }
        for path in [".cache/huggingface", ".cache/huggingface/hub", ".cache/huggingface/hub/models--acme--tiny/blobs", ".lmstudio",
                     ".lmstudio/models", ".lmstudio/models/acme", ".ollama", ".ollama/models/blobs"] {
            #expect(verdict(home, path).reason != nil, "\(path)")
        }
        // The keys and tokens beside them aren't looked at.
        let all = everyName(survey(home))
        #expect(!all.contains("id_ed25519") && !all.contains("token") && !all.contains("credentials") && !all.contains("key"))
    }

    @Test func whatARemovedAppLeftIsOnlyPutOutFromItsOwnBin() throws {
        let home = try TempDir()
        try home.file("Library/Application Support/com.acme.gone/x", bytes: 5_000)
        try home.file("Library/Containers/com.acme.gone/Data/x", bytes: 5_000)
        let bins = CleanupCategory.kerbBins(home: home.url)
        let movedOut = try #require(bins.first { $0.id == CleanupCategory.movedOutID })
        let path = home.path("Library/Application Support/com.acme.gone").path
        let row = SurveyRow(kind: .folder, name: "com.acme.gone", path: path, bytes: 10)
        let bin = SurveyBins.bin(for: path, bins: bins, listed: [path: movedOut.id])
        #expect(bin?.id == movedOut.id)
        #expect(SurveyPutOut.verdict(for: row, kerb: KerbStore(items: []), bins: bins, policy: policy(home), bin: bin) == .refused(SurveyPutOut.movedOut))
        // Its container: refused even when nothing has it listed.
        #expect(verdict(home, "Library/Containers/com.acme.gone").reason != nil)
        #expect(verdict(home, "Library/Containers/com.acme.gone/Data").reason != nil)
        // Not listed there: nothing's said to belong to it.
        #expect(SurveyBins.bin(for: path, bins: bins) == nil)
    }

    private func verdict(_ home: TempDir, _ relative: String, kerb: KerbStore = KerbStore(items: []), keep: KeepList = KeepList(),
                         facts: any MoveFacts = AlwaysMovable(), _ change: (inout SurveyRow) -> Void = { _ in }) -> SurveyPutOut.Verdict {
        var row = SurveyRow(kind: .folder, name: (relative as NSString).lastPathComponent, path: home.url.path + "/" + relative, bytes: 10)
        change(&row)
        let policy = PathPolicy(home: home.url, keep: keep, moveFacts: facts)
        return SurveyPutOut.verdict(for: row, kerb: kerb, bins: CleanupCategory.kerbBins(home: home.url), policy: policy)
    }

    @Test func putOutIsNeverLooserThanTheKerb() throws {
        let home = try TempDir()
        for path in ["Documents/Old/f", "Library/Application Support/Thing/f", "Library/Application Support/Google/Chrome/f", ".Trash/x/f",
                     "Applications/A.app/Contents/f", "Library/Developer/CoreSimulator/Devices/X/f", "Library/Containers/com.x/Data/f",
                     "Library/Group Containers/g/f", "Stuff/Windows.pvm/f", "Library/Caches/com.example/f"] {
            try home.file(path, bytes: 5_000)
        }
        #expect(verdict(home, "Documents/Old") == .allowed)
        #expect(verdict(home, "Library/Application Support/Thing") == .allowed)
        #expect(verdict(home, "Library/Caches/com.example") == .allowed)
        // Whole top-level folders, Library's own, home.
        for path in ["Documents", "Library", "Library/Caches", "Library/Application Support", "Stuff", "Applications"] {
            #expect(verdict(home, path).reason != nil, "\(path)")
        }
        // Looked after by an app, private inside, in the Trash, an app, a container, not there.
        for path in ["Library/Developer/CoreSimulator/Devices/X", "Library/Developer/CoreSimulator/Devices", "Stuff/Windows.pvm",
                     "Library/Application Support/Google", "Library/Application Support/Google/Chrome", ".Trash/x", "Applications/A.app",
                     "Library/Containers/com.x", "Library/Group Containers/g", "Documents/Gone"] {
            #expect(verdict(home, path).reason != nil, "\(path)")
        }
        // What the survey saw inside.
        #expect(verdict(home, "Documents/Old") { $0.privateInside = 1 } == .refused(SurveyPutOut.privateInside))
        #expect(verdict(home, "Documents/Old") { $0.notLookedInside = 1 } == .refused(SurveyPutOut.notLookedInside))
        #expect(verdict(home, "Documents/Old") { $0.cloudInside = 1 } == .refused(SurveyPutOut.cloudInside))
        #expect(verdict(home, "Documents/Old") { $0.isPartial = true } == .refused(SurveyPutOut.unfinished))
        #expect(verdict(home, "Documents/Old") { $0.isMeasuring = true } == .refused(SurveyPutOut.unfinished))
        // Kept, inside something kept, something kept inside.
        var keep = KeepList()
        keep.add(home.path("Documents/Old/f"))
        #expect(verdict(home, "Documents/Old", keep: keep).reason?.contains("keep") == true)
        var keepWhole = KeepList()
        keepWhole.add(home.path("Documents/Old"))
        #expect(verdict(home, "Documents/Old", keep: keepWhole).reason == PathPolicy.keptReason)
        // This user can't move it.
        struct Held: MoveFacts {
            func hold(for path: String) -> HoldReason? { .system }
            func isGuarded(_ path: String) -> Bool { false }
            var hasFullDiskAccess: Bool { true }
        }
        #expect(verdict(home, "Documents/Old", facts: Held()).reason == HoldReason.system.explanation)
        // Already out.
        let bins = CleanupCategory.kerbBins(home: home.url)
        var kerb = KerbStore(items: [])
        #expect(kerb.drop(home.path("Documents/Old"), bytes: 5, bins: bins, policy: policy(home)).outcome == .added)
        #expect(verdict(home, "Documents/Old", kerb: kerb) == .out)
        #expect(verdict(home, "Documents/Old/f", kerb: kerb).reason != nil)
        #expect(kerb.count == 1) // asking changed nothing
    }

    @Test func looksAgainRightBeforePuttingOut() throws {
        let home = try TempDir()
        try home.file("Documents/Old/f", bytes: 5_000)
        let row = SurveyRow(kind: .folder, name: "Old", path: home.path("Documents/Old").path, bytes: 1)
        let p = policy(home)
        let first = try #require(SurveyPutOut.fresh(row, policy: p))
        #expect(first.bytes == size(home.path("Documents/Old")))
        #expect(first.privateInside == 0)
        // Someone moved a Photos library in since.
        try home.file("Documents/Old/Family.photoslibrary/f", bytes: 5_000)
        let second = try #require(SurveyPutOut.fresh(row, policy: p))
        #expect(SurveyPutOut.verdict(for: second, kerb: KerbStore(items: []), bins: CleanupCategory.kerbBins(home: home.url), policy: p)
                == .refused(SurveyPutOut.privateInside))
        try FileManager.default.removeItem(at: home.path("Documents/Old"))
        #expect(SurveyPutOut.fresh(row, policy: p) == nil)
        try home.link("Documents/Old", to: home.path("Documents"))
        #expect(SurveyPutOut.fresh(row, policy: p) == nil)
        let file = SurveyRow(kind: .file, name: "g", path: try home.file("Documents/g", bytes: 9_000).path)
        #expect(SurveyPutOut.fresh(file, policy: p)?.bytes == size(home.path("Documents/g")))
    }

    @Test func theNoteIsForTheBigAndTheUnknown() throws {
        let home = try TempDir()
        let bin = CleanupCategory.catalog(home: home.url)[0]
        #expect(SurveyPutOut.needsNote(SurveyRow(kind: .folder, name: "x", path: "/x", bytes: 1), bin: nil))
        #expect(!SurveyPutOut.needsNote(SurveyRow(kind: .folder, name: "x", path: "/x", bytes: 1), bin: bin))
        #expect(SurveyPutOut.needsNote(SurveyRow(kind: .folder, name: "x", path: "/x", bytes: 2_000_000_000), bin: bin))
    }

    @Test func hisLinesFitAndNeverSayWhatsSafe() {
        let names = ["x", "Library", String(repeating: "A very long folder name ", count: 8)]
        let sizes: [Int64] = [0, 1, 999, 1_500_000, 356_000_000_000, 98_765_432_109_876]
        let lines = Lines.capturing {
            _ = Voice.WeighIn.intro; _ = Voice.WeighIn.started; _ = Voice.WeighIn.walking; _ = Voice.WeighIn.nothing; _ = Voice.WeighIn.busy
            for name in names {
                _ = Voice.WeighIn.putOutUnknown(name)
                for b in sizes {
                    _ = Voice.WeighIn.done(b, biggest: name, b)
                    _ = Voice.WeighIn.putOut(name, bytes: b)
                    _ = Voice.WeighIn.stopped(b)
                }
            }
        }.flatMap(\.options)
        #expect(!lines.isEmpty)
        for line in lines {
            #expect(line.count <= Voice.bubbleLimit, "\(line)")
            for word in ["safe", "rubbish", "junk", "delete"] { #expect(!line.lowercased().contains(word), "\(line)") }
        }
        for name in names {
            #expect(Voice.WeighIn.refused(name, why: SurveyPutOut.notLookedInside).count <= Voice.bubbleLimit)
            #expect(Voice.WeighIn.refused(name, why: "Short.").contains("Short."))
            #expect(Voice.WeighIn.whereItGoes(total: 100, top: [(name, 60), (name, 30), (name, 10)]).contains("60%"))
        }
        #expect(!Voice.WeighIn.whereItGoes(total: 0, top: []).isEmpty)
    }

    @Test func whatsEatingMyDiskIsOffered() {
        var s = Situation()
        let small = Dialogue.replies(for: .scanFinished, in: s)
        #expect(small.contains { $0.id == "setBinDay" })
        s.binDayOn = true
        #expect(Dialogue.replies(for: .scanFinished, in: s).contains { $0.action == .showWeighIn })
        #expect(Dialogue.line(for: .anythingToDo, in: s).replies.contains { $0.action == .showWeighIn })
        #expect(Dialogue.weighIn.label.count <= Dialogue.labelLimit)
        #expect(Dialogue.line(for: .anythingToDo, in: s).replies.contains { $0.action == .dismiss })
    }

    // MARK: The reckoning

    @Test func theRestIsWhatsLeftAndNeverInvented() throws {
        #expect(SurveyReckoning(used: 100, found: 60).rest == 40)
        #expect(SurveyReckoning(used: 60, found: 60).rest == 0)
        #expect(SurveyReckoning(used: 50, found: 60).rest == nil) // shared copies: say so, don't show a negative
        let home = try TempDir()
        #expect((SurveyReckoning.used(home: home.url) ?? 0) > 0)
    }

    @Test func theRestsLinesAddUpToIt() {
        let system = SystemSpace(macOS: 14_000_000_000, startup: 10_000_000_000, swap: 2_000_000_000, clearable: 8_000_000_000, snapshots: 3)
        let r = SurveyReckoning(used: 400_000_000_000, found: 340_000_000_000, system: system)
        #expect(r.lines.map(\.kind) == [.macOS, .startup, .swap, .unknown])
        // What macOS could clear might be in home, so it isn't taken off what's unknown.
        #expect(r.lines.last?.bytes == 34_000_000_000)
        #expect(r.lines.reduce(0) { $0 + $1.bytes } == r.rest)
    }

    @Test func aLineTooSmallToMatterStaysInWhatsLeft() {
        let r = SurveyReckoning(used: 100_000_000_000, found: 50_000_000_000,
                                system: SystemSpace(macOS: 14_000_000_000, startup: 0, swap: 20_480))
        #expect(r.lines == [SurveyRestLine(.macOS, 14_000_000_000), SurveyRestLine(.unknown, 36_000_000_000)])
    }

    @Test func theRestIsntSplitWhenItCantBe() {
        let system = SystemSpace(macOS: 14_000_000_000, startup: 10_000_000_000, swap: 0)
        #expect(SurveyReckoning(used: 100, found: 60).lines.isEmpty) // no figures: another disk
        #expect(SurveyReckoning(used: 50_000_000_000, found: 60_000_000_000, system: system).lines.isEmpty)
        #expect(SurveyReckoning(used: 80_000_000_000, found: 60_000_000_000, system: system).lines.isEmpty) // less left than macOS takes
        // Exactly used up: no "Couldn't tell you" of nothing.
        #expect(SurveyReckoning(used: 84_000_000_000, found: 60_000_000_000, system: system).lines.map(\.kind) == [.macOS, .startup])
    }

    @Test func onlyVolumesOnTheSameDiskCount() {
        #expect(SystemSpace.container("/dev/disk3s1s1") == "disk3")
        #expect(SystemSpace.container("/dev/disk3s5") == "disk3")
        #expect(SystemSpace.container("/dev/disk31s5") == "disk31")
        #expect(SystemSpace.container("//me@server/homes") == nil)
        #expect(SystemSpace.container("map auto_home") == nil)
    }

    @Test func snapshotsAreTimeMachinesOnly() {
        #expect(SystemSpace.timeMachineCount(["com.apple.TimeMachine.2026-12-27-090000.local", "com.apple.os.update-8F5F", "com.bombich.ccc.1"]) == 1)
        #expect(SystemSpace.timeMachineCount([]) == 0)
    }

    @Test func aSnapshotListIsReadAndABadOneRefused() {
        func entry(_ name: String, offset: Int32 = 8, claims: UInt32? = nil) -> [UInt8] {
            let text = Array(name.utf8) + [0]
            var bytes = [UInt8]()
            func put<T>(_ value: T) { withUnsafeBytes(of: value) { bytes += Array($0) } }
            put(UInt32(32 + text.count))
            bytes += [UInt8](repeating: 0, count: 20)
            put(offset)
            put(claims ?? UInt32(text.count))
            return bytes + text
        }
        func parse(_ bytes: [UInt8], _ count: Int) -> [String]? { bytes.withUnsafeBytes { SystemSpace.parse($0, count: count) } }
        #expect(parse(entry("one") + entry("another"), 2) == ["one", "another"])
        #expect(parse([], 0) == [])
        #expect(parse(entry("one"), 2) == nil) // says there's more than there is
        #expect(parse(entry("one", claims: 4_000), 1) == nil)
        #expect(parse(entry("one", offset: -30), 1) == nil)
    }

    @Test func thisMacsOwnFiguresAreSane() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // Nil is right on a Mac whose home is on another disk.
        guard let system = SystemSpace.read(home: home), let used = SurveyReckoning.used(home: home) else { return }
        #expect(system.macOS > 0)
        #expect(system.startup >= 0 && system.swap >= 0 && system.clearable >= 0)
        #expect(system.macOS + system.startup + system.swap < used)
    }
}
