import Foundation
import os
import UniformTypeIdentifiers

/// The weigh-in: where the space in the home folder went. Read-only, names and sizes and dates.
///
/// Walks one folder (home, usually) with a few threads of its own and keeps a tree of *folder
/// totals* plus the biggest files in each, never a list of every file. A folder that turns out to
/// be under `SurveyOptions.floor` is folded into its parent's "smaller things" the moment it's
/// measured, and the floor rises by itself if a home is so busy that too much would be kept, so
/// memory has a ceiling.
///
/// The rules, all enforced here:
/// - Allocated bytes, not logical ones. A hard-linked file counts once, wherever it's met first
///   (so which of two folders it's counted in can differ between runs; the total can't). Copies
///   APFS shares storage between can't be told apart cheaply, so totals are "up to".
/// - Links are never followed: folders are opened with `O_NOFOLLOW_ANY`, which refuses a link
///   anywhere on the path, so a folder swapped for a link half-way through can't lead out of home.
/// - It stays on the starting volume. Mount points and automounter triggers aren't opened at all.
/// - Nothing is downloaded and no access time changes: files and folders kept in the cloud
///   (`SF_DATALESS`) count as nothing and are never opened, and every thread runs with
///   materialising, access-time updates and mount triggers switched off.
/// - It's also how everything else in the app adds up a folder (`BulkSizer`), so these are the rules
///   for a scan, a drop, a proposal, an uninstall and head office's tools too.
/// - The places `PathPolicy` refuses are never opened; they're counted, not named, and not measured
///   (a total can't be had without listing what's inside).
/// - Places that would make macOS ask a *new* permission question (`SurveyOptions.guarded`) aren't
///   opened unless Bin Man has Full Disk Access. Desktop, Documents and Downloads are the ones the
///   ordinary scan already asks about.
public final class DiskSurvey: @unchecked Sendable {
    public let root: String
    private let policy: PathPolicy
    private let options: SurveyOptions
    private let privatePlaces: PrivatePlaces
    private let guarded: Set<String>
    /// Below home, lowercased, "" for home itself.
    private let rootRelative: String
    private static let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "survey")

    /// `root` defaults to the policy's home. Anything it won't list gives an empty, finished survey.
    public init(policy: PathPolicy, root: URL? = nil, options: SurveyOptions? = nil) {
        let resolved = PathPolicy.realPath((root ?? policy.home).path) ?? (root ?? policy.home).path
        self.policy = policy
        self.root = resolved
        let options = options ?? .weighIn(for: policy)
        self.options = options
        guarded = options.guarded
        privatePlaces = policy.privatePlaces
        rootRelative = (policy.relativeToHome(resolved) ?? "").lowercased()
        tree = Tree(floor: options.floor)
    }

    // MARK: Running

    private let lock = NSCondition()
    private var tree: Tree
    private var work: [Work] = []
    private var busy = 0
    private var state: SurveyProgress.State = .notStarted
    private var startedAt: Date?
    private var endedAt: Date?
    private var current = ""
    private var simulators: [String: SimulatorDevice] = [:]
    private var device: Int32 = 0

    /// One folder to read. `flat` folders (inside a package, or deeper than the tree goes) add to
    /// `node`'s totals without getting rows of their own.
    private struct Work {
        let path: String
        let node: Int32
        let flat: Bool
        let depth: Int
        /// Below home, lowercased, while a private place could still start with it.
        let relative: String?
    }

    /// Starts the walk and returns at once. Only the first call does anything.
    public func start() {
        lock.lock()
        guard state == .notStarted else { lock.unlock(); return }
        startedAt = Date()
        begin()
        if state == .walking { addThread() }
        lock.unlock()
    }

    /// With the lock held: the starting folder, or why there's nothing to walk.
    private func begin() {
        var st = stat(), home = stat()
        func nothing() {
            state = .finished
            endedAt = startedAt
            tree.nodes[0].pending = 0
        }
        func unopened(_ why: SurveyNotLooked) {
            tree.nodes[0].refused = why
            tree.nodes[0].notLookedInside = 1
            tree.notLookedCounts[why] = 1
            nothing()
        }
        let isInHome = policy.relativeToHome(root) != nil
        guard isInHome || options.isApp else { return nothing() }
        if isInHome, !policy.mayListResolved(root) {
            tree.nodes[0].privateInside = 1
            return nothing()
        }
        guard lstat(root, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nothing() }
        if st.st_flags & UInt32(SF_DATALESS) != 0 { return unopened(.cloud) }
        if isInHome, guarded.contains(rootRelative) { return unopened(.needsFullDiskAccess) }
        // Somewhere in home that's another disk: not his to look at.
        if isInHome, lstat(policy.home.path, &home) == 0, home.st_dev != st.st_dev { return unopened(.otherVolume) }
        device = st.st_dev
        state = .walking
        work = [Work(path: root, node: 0, flat: options.depth == 0, depth: 0, relative: isInHome ? rootRelative : nil)]
        tree.nodes[0].pending = 1
    }

    /// How many are working (or starting to).
    private var threads = 0

    /// With the lock held. Another thread, while there's enough waiting for one to be worth it.
    private func addThread() {
        guard threads < max(1, options.threads) else { return }
        threads += 1
        let thread = Thread { [self] in run(cancel: cancel) }
        thread.name = "binman.survey.\(threads)"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private var cancel: CancellationFlag?

    /// Stops now. What's been weighed so far stays, marked partial. Doesn't wait for a thread stuck
    /// behind a permission prompt: whatever it finds later is thrown away.
    public func stop() {
        lock.lock()
        if state == .walking { end(.stopped) }
        lock.unlock()
    }

    /// Runs to the end on this thread's time (tests, the probe, checking one folder).
    @discardableResult
    public func runToEnd(cancel: CancellationFlag? = nil) -> SurveyProgress {
        lock.lock()
        self.cancel = cancel
        if state == .notStarted {
            startedAt = Date()
            begin()
            threads = 1 // this one
        }
        lock.unlock()
        run(cancel: cancel)
        // Others may still be on their last folder.
        lock.lock()
        while state == .walking {
            _ = lock.wait(until: Date().addingTimeInterval(0.05))
            if cancel?.isCancelled == true, state == .walking { end(.stopped) }
        }
        lock.unlock()
        return progress
    }

    /// With the lock held.
    private func end(_ how: SurveyProgress.State) {
        state = how
        endedAt = Date()
        work = []
        tree.linked = []
        lock.broadcast()
    }

    private func run(cancel: CancellationFlag?) {
        // Belt and braces: never download, never change an access time, never mount anything.
        QuietFolder.quietly { walk(cancel: cancel) }
    }

    private func walk(cancel: CancellationFlag?) {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: BulkDirectory.bufferSize, alignment: 8)
        defer { buffer.deallocate() }

        lock.lock()
        while true {
            while work.isEmpty, busy > 0, state == .walking, cancel?.isCancelled != true {
                if cancel == nil { lock.wait() } else { _ = lock.wait(until: Date().addingTimeInterval(0.05)) }
            }
            if cancel?.isCancelled == true, state == .walking { end(.stopped) }
            guard state == .walking, let item = work.popLast() else { break }
            busy += 1
            if !item.flat { current = item.path }
            let floor = tree.floor
            lock.unlock()

            let reading = autoreleasepool { read(item, floor: floor, buffer: buffer) }
            options.afterRead?(item.path)

            lock.lock()
            busy -= 1
            guard state == .walking else { break }
            commit(reading, for: item)
            if options.stopsAtPrivate, tree.nodes[0].privateInside > 0 {
                end(.stopped)
            } else if work.isEmpty, busy == 0 {
                end(.finished)
            } else {
                if work.count >= 4 { addThread() }
                lock.broadcast()
            }
        }
        lock.unlock()
    }

    // MARK: Reading one folder (no lock held)

    private struct Reading {
        var folders: [(name: String, package: Bool, relative: String?)] = []
        var files: [SurveyTree.File] = []
        var smallFiles = 0
        var smallBytes: Int64 = 0
        var linked: [(inode: UInt64, bytes: Int64, name: String?, modified: Double)] = []
        var privateWhys: [String] = []
        var notLooked: [SurveyTree.NotLooked] = []
        var cloudFiles = 0
        var simulators: [String: SimulatorDevice] = [:]
        /// The folder itself couldn't be read, and why.
        var refused: SurveyNotLooked?
        /// The listing broke off part-way (it changed or went while being read).
        var isPartial = false
        /// Why it broke off, when some of it had been read.
        var brokeOff: SurveyNotLooked?
    }

    private func read(_ item: Work, floor: Int64, buffer: UnsafeMutableRawPointer) -> Reading {
        var out = Reading()
        let fd = Self.openFolder(item.path)
        guard fd >= 0 else {
            out.refused = Self.reason(errno)
            return out
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return out }
        guard st.st_dev == device else {
            out.refused = .otherVolume
            return out
        }
        let problem = BulkDirectory.read(fd, buffer: buffer) { entry in
            guard entry.nameLength > 0 else { return }
            switch entry.kind {
            case .folder:
                let name = entry.nameString
                var relative: String?
                if let parent = item.relative {
                    let mine = parent.isEmpty ? name.lowercased() : parent + "/" + name.lowercased()
                    if let why = privatePlaces.why(relative: mine) { out.privateWhys.append(why); return }
                    if guarded.contains(mine) {
                        out.notLooked.append(.init(name: name, why: .needsFullDiskAccess))
                        return
                    }
                    if privatePlaces.couldContain(mine) || guarded.contains(where: { $0.hasPrefix(mine + "/") }) { relative = mine }
                }
                if let why = privatePlaces.why(fileExtension: Self.fileExtension(name)) { out.privateWhys.append(why); return }
                if entry.isDataless { out.notLooked.append(.init(name: name, why: .cloud)); return }
                if entry.isMountPoint || entry.device.map({ $0 != device }) == true {
                    out.notLooked.append(.init(name: name, why: .otherVolume))
                    return
                }
                if entry.error != 0 {
                    if let why = Self.reason(Int32(entry.error)) { out.notLooked.append(.init(name: name, why: why)) }
                    return
                }
                out.folders.append((name, !item.flat && Packages.isPackage(name), relative))
            case .file:
                if let parent = item.relative {
                    let name = entry.nameString.lowercased()
                    if let why = privatePlaces.why(relative: parent.isEmpty ? name : parent + "/" + name) { out.privateWhys.append(why); return }
                }
                if privatePlaces.hasPrivateExtension(entry.name, entry.nameLength) { out.privateWhys.append("a keychain"); return }
                guard entry.error == 0 else { return }
                if entry.isDataless { out.cloudFiles += 1; return }
                let named = !item.flat && entry.bytes >= floor
                if entry.links > 1 {
                    out.linked.append((entry.inode, entry.bytes, named ? entry.nameString : nil, entry.modified))
                } else if named {
                    out.files.append(.init(name: entry.nameString, bytes: entry.bytes, modified: entry.modified))
                } else {
                    out.smallFiles += 1
                    out.smallBytes += entry.bytes
                }
            case .other:
                // Links, sockets, devices: never followed, not counted. Unless it couldn't even be told what it is.
                if entry.error != 0, let why = Self.reason(Int32(entry.error)) { out.notLooked.append(.init(name: entry.nameString, why: why)) }
            }
        }
        if problem != 0 {
            out.isPartial = true
            if out.folders.isEmpty, out.files.isEmpty, out.smallFiles == 0 { out.refused = Self.reason(problem) }
            // Some of it was read and the rest wasn't: what's there isn't all there is.
            else if let why = Self.reason(problem) { out.brokeOff = why }
        }
        if options.namesSimulators, item.path == policy.home.path + SimulatorDevice.folder {
            for folder in out.folders {
                if let device = SimulatorDevice.read(folder: item.path + "/" + folder.name) { out.simulators[folder.name] = device }
            }
        }
        return out
    }

    /// Opens a folder only if no part of the path is a link. Paths too long for one call are opened
    /// in steps.
    static func openFolder(_ path: String) -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK
        QuietFolder.note(path)
        let direct = open(path, flags)
        guard direct < 0, errno == ENAMETOOLONG else { return direct }
        var fd: Int32 = -1
        var chunk = "/"
        func step() -> Bool {
            let next = fd < 0 ? open(chunk, flags) : openat(fd, chunk, flags)
            let problem = errno
            if fd >= 0 { close(fd) }
            fd = next
            chunk = ""
            errno = problem
            return next >= 0
        }
        for part in path.split(separator: "/") {
            if chunk.utf8.count + part.utf8.count > 700, !step() { return -1 }
            if !chunk.isEmpty, chunk != "/" { chunk += "/" }
            chunk += part
        }
        if !chunk.isEmpty, !step() { return -1 }
        return fd
    }

    /// Why a folder couldn't be read, or nil when it simply isn't there (or isn't a folder) any more.
    static func reason(_ code: Int32) -> SurveyNotLooked? {
        switch code {
        case ENOENT, ENOTDIR, ELOOP, ESTALE: nil
        case EACCES: .noPermission
        case EDEADLK: .cloud
        default: .refused // EPERM is macOS's privacy protection; anything else, say the same
        }
    }

    private static func fileExtension(_ name: String) -> String? {
        guard let dot = name.lastIndex(of: ".") else { return nil }
        return name[name.index(after: dot)...].lowercased()
    }

    // MARK: Adding it up (lock held)

    private func commit(_ reading: Reading, for item: Work) {
        let index = Int(item.node)
        if let refused = reading.refused {
            // The folder was listed by its parent, but it's the folder that wouldn't open.
            tree.nodes[index].refused = item.flat ? tree.nodes[index].refused : refused
            tree.climb(item.node) { $0.notLookedInside += 1 }
            tree.notLookedCounts[refused, default: 0] += 1
        }
        if let why = reading.brokeOff {
            tree.climb(item.node) { $0.notLookedInside += 1 }
            tree.notLookedCounts[why, default: 0] += 1
        }
        var bytes = reading.smallBytes
        var files = reading.smallFiles
        var small = reading.smallFiles
        var smallBytes = reading.smallBytes
        var kept = reading.files
        for file in reading.files { bytes += file.bytes; files += 1 }
        for link in reading.linked where tree.linked.insert(link.inode).inserted {
            bytes += link.bytes
            files += 1
            if let name = link.name {
                kept.append(.init(name: name, bytes: link.bytes, modified: link.modified))
            } else {
                small += 1
                smallBytes += link.bytes
            }
        }
        tree.addFiles(kept, smaller: small, smallerBytes: smallBytes, to: index, limit: options.filesPerFolder)
        if !reading.privateWhys.isEmpty {
            tree.nodes[index].privatePlaces += reading.privateWhys.count
            tree.privateWhys.formUnion(reading.privateWhys)
        }
        if !reading.notLooked.isEmpty {
            let room = max(0, options.namesPerFolder - tree.nodes[index].notLooked.count)
            if !item.flat { tree.nodes[index].notLooked += reading.notLooked.prefix(room) }
            for one in reading.notLooked { tree.notLookedCounts[one.why, default: 0] += 1 }
        }
        tree.nodes[index].cloudFiles += reading.cloudFiles
        let cloud = reading.cloudFiles + reading.notLooked.filter { $0.why == .cloud }.count
        let folders = reading.folders.count, privates = reading.privateWhys.count, unseen = reading.notLooked.count
        tree.climb(item.node) { node in
            node.bytes += bytes
            node.files += files
            node.folders += folders
            node.privateInside += privates
            node.notLookedInside += unseen
            node.cloudInside += cloud
        }
        simulators.merge(reading.simulators) { _, new in new }

        for folder in reading.folders {
            let path = item.path + "/" + folder.name
            let depth = item.depth + 1
            if item.flat || depth > options.depth {
                tree.nodes[index].pending += 1
                work.append(Work(path: path, node: item.node, flat: true, depth: depth, relative: folder.relative))
            } else {
                let child = tree.add(folder.name, to: item.node, package: folder.package)
                tree.nodes[Int(child)].pending = 1
                tree.nodes[index].pending += 1
                work.append(Work(path: path, node: child, flat: folder.package, depth: depth, relative: folder.relative))
            }
        }
        tree.settle(item.node)
        if tree.kept > max(options.ceiling, tree.raiseAgainAt) { tree.raiseFloor(ceiling: options.ceiling) }
    }

    // MARK: Looking

    public var progress: SurveyProgress {
        lock.lock()
        defer { lock.unlock() }
        let home = tree.nodes[0]
        return SurveyProgress(state: state, bytes: home.bytes, files: home.files, folders: home.folders,
                              privatePlaces: home.privateInside, privateWhys: tree.privateWhys,
                              notLooked: tree.notLookedCounts, cloudFiles: home.cloudInside,
                              floor: tree.floor, kept: tree.kept, startedAt: startedAt, endedAt: endedAt,
                              current: state == .walking ? current : "")
    }

    /// What's in one folder, biggest first: `path` is the names below the root. Nil when the survey
    /// doesn't keep that folder (it's small, or a package, or not there).
    public func folder(_ path: [String] = [], limit: Int = 200) -> SurveyFolder? {
        lock.lock()
        defer { lock.unlock() }
        var index: Int32 = 0
        for name in path {
            guard let child = tree.child(named: name, of: index), !tree.nodes[Int(child)].isPackage else { return nil }
            index = child
        }
        let node = tree.nodes[Int(index)]
        let base = path.reduce(root) { $0 + "/" + $1 }
        let walking = state == .walking
        let isDevices = base == policy.home.path + SimulatorDevice.folder

        var rows: [SurveyRow] = []
        var next = node.firstChild
        var smaller = node.smaller, smallerBytes = node.smallerBytes
        var children: [(index: Int32, bytes: Int64)] = []
        while next >= 0 {
            children.append((next, tree.nodes[Int(next)].bytes))
            next = tree.nodes[Int(next)].next
        }
        var sized: [(bytes: Int64, child: Int32, file: Int)] = children.map { ($0.bytes, $0.index, -1) }
        for (i, file) in node.bigFiles.enumerated() { sized.append((file.bytes, -1, i)) }
        sized.sort { $0.bytes > $1.bytes }
        for (offset, one) in sized.enumerated() {
            guard offset < limit else {
                smaller += 1
                smallerBytes += one.bytes
                continue
            }
            if one.file >= 0 {
                let file = node.bigFiles[one.file]
                rows.append(SurveyRow(kind: .file, name: file.name, path: base + "/" + file.name, bytes: file.bytes, files: 1,
                                      modified: Date(timeIntervalSince1970: file.modified)))
            } else {
                let child = tree.nodes[Int(one.child)]
                // A folder macOS wouldn't open, with nothing in it: say so instead of "0".
                if let why = child.refused, child.bytes == 0 {
                    rows.append(SurveyRow(kind: .notLooked(why), name: child.name, path: base + "/" + child.name))
                    continue
                }
                var row = SurveyRow(kind: child.isPackage ? .package : .folder, name: child.name, path: base + "/" + child.name,
                                    bytes: child.bytes, files: child.files)
                row.isMeasuring = child.pending > 0 && walking
                row.isPartial = child.pending > 0 && !walking
                row.privateInside = child.privateInside
                row.notLookedInside = child.notLookedInside
                row.cloudInside = child.cloudInside
                if isDevices { row.simulator = simulators[child.name] }
                rows.append(row)
            }
        }
        // The ones nobody looked in come last, whatever their size (it isn't known).
        rows = rows.filter(\.isMeasured) + rows.filter { !$0.isMeasured }
        if smaller > 0 {
            rows.append(SurveyRow(kind: .smaller, name: "", path: base + "/\u{0}smaller", bytes: smallerBytes, files: smaller))
        }
        if node.cloudFiles > 0 {
            rows.append(SurveyRow(kind: .cloudFiles, name: "", path: base + "/\u{0}cloud", files: node.cloudFiles))
        }
        for place in node.notLooked {
            rows.append(SurveyRow(kind: .notLooked(place.why), name: place.name, path: base + "/" + place.name))
        }
        if node.privatePlaces > 0 {
            rows.append(SurveyRow(kind: .privatePlaces, name: "", path: base + "/\u{0}private", files: node.privatePlaces))
        }
        return SurveyFolder(path: path, url: URL(fileURLWithPath: base), bytes: node.bytes, files: node.files, rows: rows,
                            isMeasuring: node.pending > 0 && walking, isPartial: node.pending > 0 && !walking, floor: tree.floor)
    }

    /// How many folders and files are being held, for the tests and the probe.
    var keptCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return tree.kept
    }

    private typealias Tree = SurveyTree
}

// MARK: - The tree

/// Folder totals in one flat array (no object per folder, so a very deep tree can't overflow a
/// stack and dropping a survey is one free). Always used with `DiskSurvey`'s lock held.
struct SurveyTree {
    struct File {
        let name: String
        let bytes: Int64
        let modified: Double
    }

    struct NotLooked {
        let name: String
        let why: SurveyNotLooked
    }

    struct Node {
        var name: String
        var parent: Int32
        var firstChild: Int32 = -1
        var next: Int32 = -1
        /// Folders still to read here and below (and itself).
        var pending: Int32 = 0
        var bytes: Int64 = 0
        var files = 0
        var folders = 0
        /// Things too small for a row: how many, and what they come to.
        var smaller = 0
        var smallerBytes: Int64 = 0
        var bigFiles: [File] = []
        var privatePlaces = 0
        var privateInside = 0
        var notLooked: [NotLooked] = []
        var notLookedInside = 0
        var cloudFiles = 0
        var cloudInside = 0
        var refused: SurveyNotLooked?
        var isPackage = false
    }

    var nodes: [Node]
    var floor: Int64
    private var free: [Int32] = []
    /// Folders and files held.
    private(set) var kept = 1
    /// Set when raising the floor has done all it can for now.
    private(set) var raiseAgainAt = 0
    /// Inodes of hard-linked files already counted (one volume, so the inode is enough).
    var linked: Set<UInt64> = []
    var privateWhys: Set<String> = []
    var notLookedCounts: [SurveyNotLooked: Int] = [:]

    init(floor: Int64) {
        self.floor = floor
        nodes = [Node(name: "", parent: -1)]
    }

    mutating func climb(_ index: Int32, _ change: (inout Node) -> Void) {
        var at = index
        while at >= 0 {
            change(&nodes[Int(at)])
            at = nodes[Int(at)].parent
        }
    }

    func child(named name: String, of index: Int32) -> Int32? {
        var at = nodes[Int(index)].firstChild
        while at >= 0 {
            if nodes[Int(at)].name == name { return at }
            at = nodes[Int(at)].next
        }
        return nil
    }

    mutating func add(_ name: String, to parent: Int32, package: Bool) -> Int32 {
        var node = Node(name: name, parent: parent)
        node.isPackage = package
        node.next = nodes[Int(parent)].firstChild
        let index: Int32
        if let spare = free.popLast() {
            index = spare
            nodes[Int(index)] = node
        } else {
            index = Int32(nodes.count)
            nodes.append(node)
        }
        nodes[Int(parent)].firstChild = index
        kept += 1
        return index
    }

    mutating func addFiles(_ files: [File], smaller: Int, smallerBytes: Int64, to index: Int, limit: Int) {
        nodes[index].smaller += smaller
        nodes[index].smallerBytes += smallerBytes
        guard !files.isEmpty else { return }
        kept += files.count
        nodes[index].bigFiles += files
        let count = nodes[index].bigFiles.count
        guard count > limit else { return }
        nodes[index].bigFiles.sort { $0.bytes > $1.bytes }
        for file in nodes[index].bigFiles[limit...] {
            nodes[index].smaller += 1
            nodes[index].smallerBytes += file.bytes
        }
        nodes[index].bigFiles.removeLast(count - limit)
        kept -= count - limit
    }

    /// One folder of `index` is done: anything finished by that settles, and what's too small for
    /// a row is folded into its parent.
    mutating func settle(_ index: Int32) {
        var at = index
        while at >= 0 {
            nodes[Int(at)].pending -= 1
            guard nodes[Int(at)].pending == 0 else { return }
            let parent = nodes[Int(at)].parent
            foldChildren(of: at)
            at = parent
        }
    }

    private func isSmall(_ index: Int32, evenUnseen: Bool) -> Bool {
        let node = nodes[Int(index)]
        // One with somewhere unopened in it stays, so that can be said.
        return node.pending == 0 && node.bytes < floor && node.refused == nil && (evenUnseen || node.notLookedInside + node.privateInside == 0)
    }

    private mutating func foldChildren(of index: Int32, evenUnseen: Bool = false) {
        var at = nodes[Int(index)].firstChild
        var previous: Int32 = -1
        while at >= 0 {
            let next = nodes[Int(at)].next
            if isSmall(at, evenUnseen: evenUnseen) {
                nodes[Int(index)].smaller += 1
                nodes[Int(index)].smallerBytes += nodes[Int(at)].bytes
                if previous >= 0 { nodes[Int(previous)].next = next } else { nodes[Int(index)].firstChild = next }
                release(at)
            } else {
                previous = at
            }
            at = next
        }
    }

    /// Frees a folder and everything under it.
    private mutating func release(_ index: Int32) {
        var stack = [index]
        while let one = stack.popLast() {
            var child = nodes[Int(one)].firstChild
            while child >= 0 {
                stack.append(child)
                child = nodes[Int(child)].next
            }
            kept -= 1 + nodes[Int(one)].bigFiles.count
            nodes[Int(one)] = Node(name: "", parent: -1)
            free.append(one)
        }
    }

    /// Too much is being kept: only bigger things get rows from now on. Stops when that stops
    /// helping (folders still being read can't be folded yet) and waits for a good deal more to
    /// pile up before trying again.
    mutating func raiseFloor(ceiling: Int) {
        while kept > ceiling * 3 / 4, floor < 1 << 40 {
            let before = kept
            floor *= 2
            for index in liveFolders() {
                let files = nodes[Int(index)].bigFiles
                let bigger = files.filter { $0.bytes >= floor }
                guard bigger.count < files.count else { continue }
                nodes[Int(index)].bigFiles = bigger
                nodes[Int(index)].smaller += files.count - bigger.count
                nodes[Int(index)].smallerBytes += files.reduce(Int64(0)) { $0 + ($1.bytes < floor ? $1.bytes : 0) }
                kept -= files.count - bigger.count
            }
            var stack: [Int32] = [0]
            while let one = stack.popLast() {
                foldChildren(of: one, evenUnseen: true)
                var child = nodes[Int(one)].firstChild
                while child >= 0 {
                    stack.append(child)
                    child = nodes[Int(child)].next
                }
            }
            if before - kept < before / 20 { break }
        }
        raiseAgainAt = kept + max(1, ceiling / 4)
    }

    private func liveFolders() -> [Int32] {
        var live: [Int32] = []
        var stack: [Int32] = [0]
        while let one = stack.popLast() {
            live.append(one)
            var child = nodes[Int(one)].firstChild
            while child >= 0 {
                stack.append(child)
                child = nodes[Int(child)].next
            }
        }
        return live
    }
}

// MARK: - Private places, packages

/// `PathPolicy`'s private places, arranged so a walk can ask about every folder cheaply. Built from
/// the policy's own lists (a test checks the two never disagree).
struct PrivatePlaces {
    static let shared = PrivatePlaces()

    private let exact: [String: String]
    private let above: Set<String>

    /// `also`: below home, lowercased.
    init(also: [(path: String, why: String)] = []) {
        var exact: [String: String] = [:]
        var above: Set<String> = [""]
        for entry in PathPolicy.sensitive + also {
            let path = entry.path.lowercased()
            if exact[path] == nil { exact[path] = entry.why }
            var parent = path
            while let slash = parent.utf8.lastIndex(of: UInt8(ascii: "/")) {
                parent = String(parent[..<slash])
                above.insert(parent)
            }
        }
        self.exact = exact
        self.above = above
    }

    /// `relative`: below home, lowercased, with every folder above it already checked.
    func why(relative: String) -> String? { exact[relative] }
    /// Something private can be inside.
    func couldContain(_ relative: String) -> Bool { above.contains(relative) }
    func why(fileExtension: String?) -> String? { fileExtension.flatMap { PathPolicy.sensitiveExtensions[$0] } }

    /// By its name alone: a Photos library, a keychain, wherever it is.
    func why(name: String) -> String? {
        guard let dot = name.lastIndex(of: ".") else { return nil }
        return PathPolicy.sensitiveExtensions[name[name.index(after: dot)...].lowercased()]
    }

    private static let extensions: [[UInt8]] = PathPolicy.sensitiveExtensions.keys.map { Array(("." + $0).utf8) }

    /// The same question of a C name, without making a string of it (it's asked of every file).
    func hasPrivateExtension(_ name: UnsafePointer<CChar>, _ length: Int) -> Bool {
        for ext in Self.extensions where length >= ext.count {
            var matches = true
            let start = length - ext.count
            for i in 0..<ext.count {
                var c = UInt8(bitPattern: name[start + i])
                if c >= 65, c <= 90 { c += 32 }
                if c != ext[i] { matches = false; break }
            }
            if matches { return true }
        }
        return false
    }
}

/// Whether a folder's name makes it one thing to a person (an app, a Photos library, a virtual
/// machine). By extension only, so nothing is opened: first our own list, then the types this Mac
/// knows, remembered per extension.
enum Packages {
    private static let known = OSAllocatedUnfairLock<[String: Bool]>(initialState: [:])
    private static let extra: Set<String> = ["pvm", "vmwarevm", "utm", "backupbundle"]

    static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        guard !ext.isEmpty, ext.count <= 24 else { return false }
        if extra.contains(ext) || FileWalker.isPackageExtension(ext) { return true }
        if let answer = known.withLock({ $0[ext] }) { return answer }
        let answer = UTType(filenameExtension: ext, conformingTo: .directory)?.conforms(to: .package) == true
        // (A home full of folders named like web addresses has a lot of "extensions".)
        known.withLock { if $0.count < 4_000 { $0[ext] = answer } }
        return answer
    }
}
