import Foundation
import os

/// Why something can't be moved to the Trash by this user, whatever the path rules say.
public enum HoldReason: String, Codable, Sendable, Hashable {
    /// It (or the folder it's in) belongs to the system or another user, or it's locked: moving it
    /// needs an administrator. Finder can, with a password; Bin Man can't.
    case system
    /// macOS guards it: everything directly in `~/Library/Containers` and `~/Library/Group
    /// Containers`. Without Full Disk Access a move is refused with EPERM (see `SystemMoveFacts`).
    case needsFullDiskAccess
    /// Something private is inside it (a Photos library, a keychain): taking the folder would take
    /// that too, so it's left alone.
    case holdsPrivate
    /// Part of it couldn't be looked in, so there's no telling whether something private is inside.
    case cantTell

    /// Plain words, for rows and the kerb.
    public var explanation: String {
        switch self {
        case .system: "It belongs to the system, so moving it needs an administrator's password. Finder can do that; Bin Man can't."
        case .needsFullDiskAccess: "macOS is guarding this: Bin Man needs Full Disk Access to remove another app's container."
        case .holdsPrivate: "There's something private inside, like a Photos library or a keychain. Bin Man leaves the whole folder alone."
        case .cantTell: "Bin Man couldn't look in all of it, so he can't tell what would go with it. He leaves the whole folder alone."
        }
    }
}

/// Whether this user can actually move a path to the Trash. Injectable: tests and the smoke run
/// can say "root owns this" or "macOS guards this" without sudo.
public protocol MoveFacts: Sendable {
    /// Nil when it can be moved. `path` is resolved.
    func hold(for path: String) -> HoldReason?
    /// Whether a refusal to move this path is macOS's container guard (for explaining a failure).
    func isGuarded(_ path: String) -> Bool
    /// Bin Man has Full Disk Access (as far as can be told without trying).
    var hasFullDiskAccess: Bool { get }
}

/// The real thing.
///
/// - **System**: an item with an immutable, append-only, restricted or no-unlink flag; a folder
///   it's in that this user can't write to (`access(W_OK)`, which accounts for ownership, mode and
///   ACLs); a sticky folder where neither it nor the folder is this user's; a folder this user
///   can't write to itself (moving a folder into the Trash rewrites its `..`), or an ACL that
///   denies deleting it or deleting things in its folder. A root-owned folder in `~/Library/Logs`
///   fails the third test.
/// - **Full Disk Access**: on macOS 14 and later (measured on 27.2), a process without Full Disk
///   Access can't rename or delete anything directly inside `~/Library/Containers` or
///   `~/Library/Group Containers`, even a plain folder (`rename` fails with EPERM; `trashItem`
///   with NSCocoaErrorDomain 513 over OSStatus -5000), and can't even list a group container or
///   a team-signed app's `Containers/<id>/Data`. `access()` still says the container itself is
///   writable, so the rule is by place, not by asking. Only the real home's folders are guarded;
///   a stand-in home's aren't.
public struct SystemMoveFacts: MoveFacts {
    public let guardedRoots: [String]
    public let hasFullDiskAccess: Bool

    public init(realHome: URL = AppPaths.realHome, fullDiskAccess: Bool? = nil) {
        let home = PathPolicy.realPath(realHome.path) ?? realHome.path
        guardedRoots = [home + "/Library/Containers", home + "/Library/Group Containers"]
        hasFullDiskAccess = fullDiskAccess ?? FullDiskAccess.isGranted(realHome: URL(fileURLWithPath: home))
    }

    public func isGuarded(_ path: String) -> Bool {
        let lower = path.lowercased()
        return guardedRoots.contains { lower.hasPrefix($0.lowercased() + "/") }
    }

    public func hold(for path: String) -> HoldReason? {
        if isGuarded(path), !hasFullDiskAccess { return .needsFullDiskAccess }
        return Self.systemHold(path) ? .system : nil
    }

    static let lockedFlags = UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND | SF_RESTRICTED | SF_NOUNLINK)

    /// The ownership, mode, flag and ACL tests above. True when it can't be moved.
    public static func systemHold(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false } // not there: someone else's problem
        if st.st_flags & lockedFlags != 0 { return true }
        let parent = (path as NSString).deletingLastPathComponent
        var pst = stat()
        guard stat(parent, &pst) == 0 else { return true }
        if pst.st_flags & lockedFlags != 0 { return true }
        if access(parent, W_OK) != 0 { return true }
        let me = getuid()
        if pst.st_mode & S_ISVTX != 0, st.st_uid != me, pst.st_uid != me { return true }
        if (st.st_mode & S_IFMT) == S_IFDIR, access(path, W_OK) != 0 { return true }
        if aclDenies(path, ACL_DELETE) || aclDenies(parent, ACL_DELETE_CHILD) { return true }
        return false
    }

    /// Whether an extended ACL on the path has a deny entry for this permission. (Any deny entry
    /// counts: matching the entry's subject to this user isn't public API, so err towards "no".)
    static func aclDenies(_ path: String, _ perm: acl_perm_t) -> Bool {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        var id = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(acl, id, &entry) == 0, let e = entry {
            id = ACL_NEXT_ENTRY.rawValue
            var tag = ACL_UNDEFINED_TAG
            guard acl_get_tag_type(e, &tag) == 0, tag == ACL_EXTENDED_DENY else { continue }
            var perms: acl_permset_t?
            guard acl_get_permset(e, &perms) == 0, let perms else { continue }
            if acl_get_perm_np(perms, perm) == 1 { return true }
        }
        return false
    }
}

/// Everything movable, never guarded. For tests that don't care.
public struct AlwaysMovable: MoveFacts {
    public init() {}
    public func hold(for path: String) -> HoldReason? { nil }
    public func isGuarded(_ path: String) -> Bool { false }
    public var hasFullDiskAccess: Bool { true }
}

/// Whether this process has Full Disk Access, without trying anything that changes the disk:
/// listing folders only Full Disk Access opens (Safari's, and Safari's own container). Listing
/// fails with EPERM without it. Unknown (neither folder there) counts as not granted.
public enum FullDiskAccess {
    public static func granted() -> Bool { isGranted() }

    public static func isGranted(realHome: URL = AppPaths.realHome) -> Bool {
        // The usual check: only Full Disk Access lets an app open the privacy database (opened for
        // reading and closed at once; nothing is read).
        let db = realHome.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path
        if let handle = FileHandle(forReadingAtPath: db) { try? handle.close(); return true }
        let probes = ["Library/Safari", "Library/Containers/com.apple.Safari/Data"]
        for probe in probes {
            let path = realHome.appendingPathComponent(probe).path
            if (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil { return true }
        }
        return false
    }

    /// System Settings › Privacy & Security › Full Disk Access.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}

/// The smoke run (and only it) swaps the facts every new `PathPolicy` gets.
public enum MoveFactsOverride {
    private static let state = OSAllocatedUnfairLock<(any MoveFacts)?>(initialState: nil)
    public static func set(_ facts: (any MoveFacts)?) { state.withLock { $0 = facts } }
    public static var current: (any MoveFacts)? { state.withLock { $0 } }
}

/// Why a collection left something on the kerb, with a fixed code (logged publicly, for support)
/// and the underlying error as the system gave it.
public struct CollectProblem: Codable, Sendable, Hashable {
    public enum Code: String, Codable, Sendable, CaseIterable {
        case gone, refused, system, needsFullDiskAccess, noPermission, running, changed, waiting, trashFailed, noBin
    }

    public let code: Code
    /// Plain words.
    public let message: String
    public let errorDomain: String?
    public let errorCode: Int?
    public let errorText: String?
    public let underlyingDomain: String?
    public let underlyingCode: Int?
    public let date: Date

    public init(code: Code, message: String, error: NSError? = nil, date: Date = Date()) {
        self.code = code
        self.message = message
        errorDomain = error?.domain
        errorCode = error?.code
        errorText = error?.localizedDescription
        let underlying = error?.userInfo[NSUnderlyingErrorKey] as? NSError
        underlyingDomain = underlying?.domain
        underlyingCode = underlying?.code
        self.date = date
    }

    /// For "Copy details" and the disclosure: the code and the raw error.
    public var technical: String {
        var parts = ["code \(code.rawValue)"]
        if let errorDomain, let errorCode { parts.append("\(errorDomain) \(errorCode)") }
        if let underlyingDomain, let underlyingCode { parts.append("underlying \(underlyingDomain) \(underlyingCode)") }
        if let errorText { parts.append(errorText) }
        return parts.joined(separator: " · ")
    }

    /// What the trash call threw, classified. A permission error in a guarded folder is the
    /// container guard; elsewhere it's plain permission.
    public static func from(error: Error, path: String, facts: any MoveFacts) -> CollectProblem {
        let ns = error as NSError
        let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        let permission = (ns.domain == NSCocoaErrorDomain && [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(ns.code))
            || (ns.domain == NSPOSIXErrorDomain && [Int(EPERM), Int(EACCES)].contains(ns.code))
            || (underlying?.domain == NSPOSIXErrorDomain && [Int(EPERM), Int(EACCES)].contains(underlying?.code ?? 0))
            || (underlying?.domain == NSOSStatusErrorDomain && underlying?.code == -5000)
        if permission, facts.isGuarded(path) {
            return CollectProblem(code: .needsFullDiskAccess, message: HoldReason.needsFullDiskAccess.explanation, error: ns)
        }
        if permission {
            return CollectProblem(code: .noPermission, message: "macOS wouldn't let Bin Man move it. Finder may be able to, with an administrator's password.", error: ns)
        }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileNoSuchFileError {
            return CollectProblem(code: .gone, message: "It isn't there any more.", error: ns)
        }
        return CollectProblem(code: .trashFailed, message: "The Trash wouldn't take it: \(ns.localizedDescription)", error: ns)
    }

    public static func hold(_ reason: HoldReason) -> CollectProblem {
        let code: Code = switch reason {
        case .system: .system
        case .needsFullDiskAccess: .needsFullDiskAccess
        case .holdsPrivate, .cantTell: .refused
        }
        return CollectProblem(code: code, message: reason.explanation)
    }
}
