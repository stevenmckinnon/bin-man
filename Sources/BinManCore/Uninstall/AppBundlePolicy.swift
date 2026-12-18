import Foundation

/// The app the user approved for uninstalling: enough to notice if anything about it changes
/// before it's moved (a different app put in its place, an update, a link swapped in).
public struct ApprovedApp: Codable, Sendable, Hashable {
    /// Canonical, as it was checked.
    public let path: String
    public let bundleID: String
    public let device: Int64
    public let inode: UInt64

    public init(path: String, bundleID: String, device: Int64, inode: UInt64) {
        self.path = path
        self.bundleID = bundleID
        self.device = device
        self.inode = inode
    }

    public init(_ info: AppBundleInfo) {
        self.init(path: info.path, bundleID: info.bundleID, device: info.device, inode: info.inode)
    }
}

/// Why an app can't be uninstalled. Each has a plain reason for the UI and a line in his voice.
public enum UninstallRefusal: Error, Sendable, Equatable {
    case gone
    case notABundle
    case apple
    case binMan
    case kept(String)
    /// A symbolic link (or a path through one): carries where it really leads.
    case link(String?)
    /// A Finder alias: carries what it points at, when that can be told.
    case alias(String?)
    case otherVolume
    case readOnly
    case needsAdmin
    case notInApplications
    /// Inside another app's bundle.
    case nested(String)
    /// Different from what was approved (path, identity or bundle id).
    case changed

    /// For the card and the kerb, plainly.
    public var reason: String {
        switch self {
        case .gone: "It isn't there any more."
        case .notABundle: "It isn't a proper app: there's no Info.plist with an identifier, or no program inside."
        case .apple: "It's one of Apple's own apps, part of macOS."
        case .binMan: "That's Bin Man itself."
        case .kept(let name): "\(name) is on your keep list."
        case .link(let target): target.map { "It's a link to \($0), not the app itself." } ?? "It's a link, not the app itself."
        case .alias(let target): target.map { "It's an alias of \($0), not the app itself." } ?? "It's an alias, not the app itself."
        case .otherVolume: "It's on another disk. Only apps in this Mac's Applications folders can be uninstalled here."
        case .readOnly: "Its disk is read-only."
        case .needsAdmin: "Moving it needs an administrator's password, which only Finder can ask for."
        case .notInApplications: "It isn't in an Applications folder."
        case .nested(let outer): "It's inside \(outer)."
        case .changed: "It's changed since it was put out (updated or replaced)."
        }
    }

    /// What he says.
    public var line: String {
        switch self {
        case .gone: Voice.Uninstall.gone
        case .notABundle: Voice.Uninstall.notABundle
        case .apple: Voice.Uninstall.apple
        case .binMan: Voice.Uninstall.itsMe
        case .kept(let name): Voice.Uninstall.kept(name)
        case .link(let target), .alias(let target): Voice.Uninstall.link(to: target)
        case .otherVolume: Voice.Uninstall.otherVolume
        case .readOnly: Voice.Uninstall.readOnly
        case .needsAdmin: Voice.Uninstall.needsAdmin
        case .notInApplications: Voice.Uninstall.notInApplications
        case .nested(let outer): Voice.Uninstall.nested(in: outer)
        case .changed: Voice.Uninstall.changed
        }
    }
}

/// The one exception to "nothing outside the home folder": a whole app bundle in an Applications
/// folder, for uninstalling. A separate, narrow permission. `PathPolicy.mayBin` is untouched and
/// still refuses everything outside home; only this type can say yes to an app, and only these
/// call it: the uninstall card (to approve), `KerbStore.putOutUninstall` and `validate`,
/// `Collector.trashApp` (again, immediately before the move) and `PutBack` (the mirror image).
///
/// An app passes when all of these hold:
/// - the path given is not a link or alias, has no `.`/`..` parts, and resolves to itself
///   (so no link or `..` anywhere on the way can smuggle another folder in);
/// - it's a direct child of an Applications root, or one level down in a plain folder there
///   (vendor folders: `/Applications/Adobe Photoshop 2025/Adobe Photoshop 2025.app`). Not deeper,
///   and never inside another bundle;
/// - it's on the same disk as its root and that disk is writable;
/// - it's a real app: a folder with a readable Info.plist naming an identifier, package type
///   `APPL` if it says, and the program its Info.plist names inside `Contents/MacOS`;
/// - it isn't Apple's (an identifier starting `com.apple.` or a signature satisfying `anchor
///   apple`), isn't Bin Man, isn't kept;
/// - the user may move it without an administrator (write access to it and to its folder).
///
/// `Utilities` is treated like any other folder one level down: it's where some third-party
/// utilities install themselves, and Apple's own apps in it are refused by the Apple check (on
/// current macOS they live under /System/Applications/Utilities anyway, outside every root).
public struct AppBundlePolicy: Sendable {
    /// Canonical paths of the Applications folders apps may be uninstalled from.
    public let roots: [String]
    public let keep: KeepList
    public let signing: SigningReader
    /// This copy of Bin Man's bundle, when it's running from one.
    public let ownBundlePath: String?
    /// Disks and permissions, injectable so tests can put an app on "another disk".
    public let volumes: any VolumeFacts

    public init(roots: [URL], keep: KeepList = KeepList(), signing: SigningReader = SystemSigningReader(),
                ownBundlePath: String? = nil, volumes: any VolumeFacts = SystemVolumeFacts()) {
        self.roots = roots.compactMap { ProjectFinder.canonicalPath($0.path) }
        self.keep = keep
        self.signing = signing
        self.ownBundlePath = ownBundlePath.flatMap { ProjectFinder.canonicalPath($0) }
        self.volumes = volumes
    }

    /// The real Mac's Applications folders. An isolated run (`--data-dir`) only ever gets its
    /// stand-in home's own `Applications` (the smoke run's fake one), and none at all without a
    /// stand-in home, so a test instance can never reach a real app.
    public static var liveRoots: [URL] {
        if let isolation = AppPaths.isolation {
            guard let home = isolation.home else { return [] }
            return [home.appendingPathComponent("Applications", isDirectory: true)]
        }
        return [URL(fileURLWithPath: "/Applications", isDirectory: true),
                AppPaths.realHome.appendingPathComponent("Applications", isDirectory: true)]
    }

    public static func live(keep: KeepList = KeepList()) -> AppBundlePolicy {
        let own = Bundle.main.bundlePath.lowercased().hasSuffix(".app") ? Bundle.main.bundlePath : nil
        return AppBundlePolicy(roots: liveRoots, keep: keep, ownBundlePath: own)
    }

    // MARK: Where apps go

    /// Whether a path, by its spelling alone, is where an app may be: `X.app` in an Applications
    /// folder or one folder down in it. Nothing is looked at, so it says nothing about what's there.
    public func isPlaceForApps(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard path.hasPrefix("/"), !parts.contains("."), !parts.contains(".."),
              parts.last?.lowercased().hasSuffix(".app") == true else { return false }
        let parent = (path as NSString).deletingLastPathComponent
        let grandparent = (parent as NSString).deletingLastPathComponent
        return roots.contains { PathPolicy.samePath($0, parent) || PathPolicy.samePath($0, grandparent) }
    }

    // MARK: Approving

    /// May this app be uninstalled? On success, what it says about itself.
    public func check(_ url: URL) -> Result<AppBundleInfo, UninstallRefusal> {
        switch inspect(url) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let found): return found.movable ? .success(found.info) : .failure(.needsAdmin)
        }
    }

    /// Everything `check` does, but an app that passes every check except "the user may move it"
    /// comes back with `movable: false` instead of a refusal. Only for the leftovers-only tidy:
    /// such an app never goes on the kerb (`check`, `revalidate` and the collector all refuse it).
    public func inspect(_ url: URL) -> Result<(info: AppBundleInfo, movable: Bool), UninstallRefusal> {
        let raw = url.path
        var st = stat()
        guard lstat(raw, &st) == 0 else { return .failure(.gone) }
        if (st.st_mode & S_IFMT) == S_IFLNK {
            return .failure(.link(PathPolicy.realPath(raw)))
        }
        if (st.st_mode & S_IFMT) == S_IFREG {
            if let alias = try? url.resourceValues(forKeys: [.isAliasFileKey]), alias.isAliasFile == true {
                let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
                return .failure(.alias(target?.path))
            }
            return .failure(.notABundle)
        }
        let parts = raw.split(separator: "/")
        if parts.contains(".") || parts.contains("..") {
            return .failure(.link(PathPolicy.realPath(raw)))
        }
        guard let canonical = ProjectFinder.canonicalPath(raw) else { return .failure(.gone) }
        // Anything on the way that's a link (or a firmlink-style alias of another place) makes
        // the canonical path differ from the one given, beyond case and /private.
        guard PathPolicy.samePath(canonical, raw) else { return .failure(.link(canonical)) }

        let components = canonical.split(separator: "/").map(String.init)
        if canonical.hasPrefix("/System/") { return .failure(.apple) }
        if let outer = components.dropLast().first(where: { $0.lowercased().hasSuffix(".app") }) {
            return .failure(.nested((outer as NSString).deletingPathExtension))
        }
        guard components.last?.lowercased().hasSuffix(".app") == true else { return .failure(.notABundle) }

        let parent = (canonical as NSString).deletingLastPathComponent
        let grandparent = (parent as NSString).deletingLastPathComponent
        func isRoot(_ p: String) -> String? { roots.first { $0.lowercased() == p.lowercased() } }
        let root: String
        if let direct = isRoot(parent) {
            root = direct
        } else if let outer = isRoot(grandparent) {
            let folder = (parent as NSString).lastPathComponent
            var pst = stat()
            guard !folder.hasPrefix("."), lstat(parent, &pst) == 0, (pst.st_mode & S_IFMT) == S_IFDIR,
                  !FileWalker.isPackage(path: parent) else { return .failure(.notInApplications) }
            root = outer
        } else {
            return .failure(canonical.hasPrefix("/Volumes/") ? .otherVolume : .notInApplications)
        }

        guard let rootDevice = volumes.device(of: root) else { return .failure(.notInApplications) }
        // The app, and a vendor folder it's in, must be on the root's own disk.
        if volumes.device(of: canonical) != rootDevice || volumes.device(of: parent) != rootDevice { return .failure(.otherVolume) }
        if volumes.isReadOnly(canonical) { return .failure(.readOnly) }

        let info: AppBundleInfo
        switch AppBundleReader.read(canonical, signing: signing) {
        case .failure(.gone): return .failure(.gone)
        case .failure(.notABundle): return .failure(.notABundle)
        case .success(let read): info = read
        }
        if info.bundleID.lowercased().hasPrefix(MemoryExclusions.ownBundleIDPrefix)
            || ownBundlePath.map({ $0.lowercased() == canonical.lowercased() }) == true {
            return .failure(.binMan)
        }
        // Apple's namespace however the id is spelled (`com.apple` alone, `COM.Apple.`, `com..apple`):
        // an app calling itself that would otherwise claim Apple's own things in ~/Library.
        if AppLeftovers.isAppleID(info.bundleID) || info.signing.isApple { return .failure(.apple) }
        if keep.entry(coveringResolved: canonical) != nil { return .failure(.kept(info.name)) }
        if let entry = keep.entry(insideResolved: canonical) { return .failure(.kept(entry.name)) }
        // Moving a folder to another folder needs write access to where it is and to the folder
        // itself (its `..` changes). Without both, Finder would ask for an administrator.
        let movable = volumes.isWritable(parent) && volumes.isWritable(canonical)
        return .success((info, movable))
    }

    /// The same checks again, and the app must be exactly the one approved: same place, same
    /// folder (device and inode), same bundle id. Run immediately before it's moved.
    public func revalidate(_ approved: ApprovedApp) -> Result<AppBundleInfo, UninstallRefusal> {
        switch check(URL(fileURLWithPath: approved.path)) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let info):
            guard info.bundleID == approved.bundleID, info.device == approved.device, info.inode == approved.inode,
                  PathPolicy.samePath(info.path, approved.path) else { return .failure(.changed) }
            return .success(info)
        }
    }

    // MARK: Putting back

    /// The mirror image, for put-back: only back to where it was approved from (a root or a
    /// vendor folder in one, which must still be there), never over anything, only out of a
    /// Trash, and only the same app (its Info.plist still names the approved identifier).
    /// Nil when allowed; otherwise why not.
    public func mayPutBack(original: String, bundleID: String, from trashPath: String) -> String? {
        guard PutBack.isInTrash(trashPath) else { return "The record says it's somewhere other than the Trash." }
        let parts = original.split(separator: "/")
        guard !parts.contains("."), !parts.contains(".."), original.lowercased().hasSuffix(".app") else {
            return "That isn't where an app goes."
        }
        let parent = (original as NSString).deletingLastPathComponent
        guard let realParent = ProjectFinder.canonicalPath(parent), PathPolicy.samePath(realParent, parent) else {
            return "The folder it came from isn't there any more."
        }
        let grandparent = (realParent as NSString).deletingLastPathComponent
        let inRoot = roots.contains { $0.lowercased() == realParent.lowercased() }
            || (roots.contains { $0.lowercased() == grandparent.lowercased() } && !FileWalker.isPackage(path: realParent))
        guard inRoot else { return "It can only go back into an Applications folder." }
        guard AppBundleReader.infoPlist(trashPath)?["CFBundleIdentifier"] as? String == bundleID else {
            return "What's in the Trash isn't the same app any more."
        }
        return nil
    }
}

/// What the policy asks of the file system about disks and permissions.
public protocol VolumeFacts: Sendable {
    /// The device a path is on (`stat`'s `st_dev`), or nil if it can't be read.
    func device(of path: String) -> Int64?
    /// On a read-only volume (`statfs`'s `MNT_RDONLY`).
    func isReadOnly(_ path: String) -> Bool
    /// This user may write to it (`access(W_OK)`).
    func isWritable(_ path: String) -> Bool
}

public struct SystemVolumeFacts: VolumeFacts {
    public init() {}
    public func device(of path: String) -> Int64? {
        var st = stat()
        return lstat(path, &st) == 0 ? Int64(st.st_dev) : nil
    }
    public func isReadOnly(_ path: String) -> Bool {
        var fs = statfs()
        return statfs(path, &fs) == 0 && (fs.f_flags & UInt32(MNT_RDONLY)) != 0
    }
    public func isWritable(_ path: String) -> Bool { access(path, W_OK) == 0 }
}

/// Which processes are running from inside an app bundle (the app, its helpers, its login item).
public protocol RunningAppProbe: Sendable {
    func processes(inside bundlePath: String) -> [Int32]
    /// Processes whose program is this very file, or anything inside this folder.
    func processes(runningFrom path: String) -> [Int32]
}

/// From the process table: the user's processes whose program lives inside the bundle.
public struct ProcessTableProbe: RunningAppProbe {
    let table: ProcessTable
    public init(table: ProcessTable = SystemProcessTable()) { self.table = table }

    public func processes(inside bundlePath: String) -> [Int32] {
        let prefix = bundlePath.lowercased() + "/"
        // The app's own program first, so a polite quit asks the app rather than a helper.
        let inside = table.processes().filter { ($0.path?.lowercased().hasPrefix(prefix)) == true }
        let main = inside.filter { ($0.path?.lowercased().dropFirst(prefix.count).hasPrefix("contents/macos/")) == true }
        return (main + inside.filter { !main.contains($0) }).map(\.pid)
    }

    public func processes(runningFrom path: String) -> [Int32] {
        let own = path.lowercased(), prefix = own + "/"
        return table.processes().filter { record in
            guard let program = record.path?.lowercased() else { return false }
            return program == own || program.hasPrefix(prefix)
        }.map(\.pid)
    }
}

/// Never sees anything running. For tests that don't care.
public struct NothingRunning: RunningAppProbe {
    public init() {}
    public func processes(inside bundlePath: String) -> [Int32] { [] }
    public func processes(runningFrom path: String) -> [Int32] { [] }
}
