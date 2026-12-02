import Darwin
import Foundation
import Security

/// Why a connection to `MCPEndpoint` was turned away before a word was said to it.
public enum PeerRefusal: Error, Sendable, Equatable {
    /// The kernel wouldn't say who's on the other end.
    case unknownPeer
    /// Its code isn't this app's: a different program, or a copy of this one that's been changed.
    case notOurCode
    /// It wasn't started by the turn's `claude`.
    case wrongParent
    /// The turn's `claude` no longer passes `CLITrust`.
    case claudeNotTrusted
}

/// Decides whether whoever connected to the endpoint is the relay that the turn's `claude` started.
/// A protocol so tests can stand in for the kernel and the signature checks.
public protocol PeerVerifier: Sendable {
    /// Nil to let it in; otherwise why not. `socket` is the accepted connection.
    func verify(socket: Int32, turn: MCPEndpoint.Turn) -> PeerRefusal?
}

/// The real check, from what the kernel and the Security framework say about the other end of the
/// socket, never from anything it sends:
///
/// 1. Its parent is the turn's `claude`. `claude` starts its stdio servers itself, as direct
///    children with no shell in between, so the rule is exactly "parent is this pid", never "has it
///    somewhere above". That pid is the app's own child and isn't reaped until the turn is over, so
///    it can't be handed to another process meanwhile.
/// 2. Its code satisfies this app's own designated requirement. The relay is this same executable,
///    so that holds for a Developer ID, an Apple Development and an ad hoc build alike (an ad hoc
///    requirement is the code's hash, and it's the same file). The check is made against the audit
///    token, which names one process for its whole life, so a pid reused since can't pass.
/// 3. The turn's `claude` still passes `CLITrust.allows`: Anthropic's program, with exactly the
///    arguments the turn started it with.
///
/// The parent is looked up by pid and the code by audit token, in that order on purpose: if the
/// process had gone and its pid been reused before the parent was read, the token check after it
/// fails, because the token no longer names a living process.
public struct SystemPeerVerifier: PeerVerifier {
    /// What the checks need from the system. `live` asks it; tests pass their own.
    public struct Facts: Sendable {
        /// The audit token of the process at the other end of a connected Unix socket.
        public var token: @Sendable (Int32) -> audit_token_t?
        /// A process's parent pid.
        public var parent: @Sendable (pid_t) -> pid_t?
        /// Whether the process the token names is running this app's own code.
        public var isOurCode: @Sendable (audit_token_t) -> Bool
        /// Whether `claude` (pid, its path then arguments, whose it must be) is still what was started.
        public var claudeTrusted: @Sendable (pid_t, [String], CLITrust) -> Bool

        public init(token: @escaping @Sendable (Int32) -> audit_token_t?,
                    parent: @escaping @Sendable (pid_t) -> pid_t?,
                    isOurCode: @escaping @Sendable (audit_token_t) -> Bool,
                    claudeTrusted: @escaping @Sendable (pid_t, [String], CLITrust) -> Bool) {
            self.token = token
            self.parent = parent
            self.isOurCode = isOurCode
            self.claudeTrusted = claudeTrusted
        }

        public static let live = Facts(
            token: { PeerToken.read(socket: $0) },
            parent: { PeerToken.parent(of: $0) },
            isOurCode: { OwnCode.matches($0) },
            claudeTrusted: { pid, arguments, trust in trust.allows(process: pid, arguments: arguments) }
        )
    }

    let facts: Facts

    public init(facts: Facts = .live) {
        self.facts = facts
    }

    public func verify(socket: Int32, turn: MCPEndpoint.Turn) -> PeerRefusal? {
        guard let token = facts.token(socket) else { return .unknownPeer }
        let pid = PeerToken.pid(token)
        guard pid > 0, let parent = facts.parent(pid) else { return .unknownPeer }
        guard parent == turn.claudePID else { return .wrongParent }
        guard facts.isOurCode(token) else { return .notOurCode }
        guard facts.claudeTrusted(turn.claudePID, turn.claudeArguments, turn.trust) else { return .claudeNotTrusted }
        return nil
    }
}

/// The kernel's word on the process at the other end of a Unix socket.
enum PeerToken {
    /// `LOCAL_PEERTOKEN`: the peer's audit token, as it was when it connected.
    static func read(socket: Int32) -> audit_token_t? {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == socklen_t(MemoryLayout<audit_token_t>.size) else { return nil }
        return token
    }

    /// The pid in an audit token. It's the sixth word, which is all `audit_token_to_pid` (in libbsm,
    /// which we don't link) reads.
    static func pid(_ token: audit_token_t) -> pid_t {
        pid_t(bitPattern: token.val.5)
    }

    /// A process's parent, from `proc_pidinfo`. Nil when it's gone or can't be asked.
    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(bitPattern: info.pbi_ppid)
    }
}

/// This process's own designated requirement, and whether another process's code meets it.
enum OwnCode {
    /// Kept as bytes (a `SecRequirement` can't be shared between threads as it is). Nil if this
    /// process has no signature to speak of, and then nothing matches.
    static let requirement: Data? = {
        var me: SecCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me else { return nil }
        var code: SecStaticCode?
        guard SecCodeCopyStaticCode(me, [], &code) == errSecSuccess, let code else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else { return nil }
        var data: CFData?
        guard SecRequirementCopyData(requirement, [], &data) == errSecSuccess, let data else { return nil }
        return data as Data
    }()

    /// Whether the running process `token` names satisfies our designated requirement. Fails if that
    /// process has exited, even if its pid has been given to another.
    static func matches(_ token: audit_token_t) -> Bool {
        guard let bytes = requirement else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithData(bytes as CFData, [], &requirement) == errSecSuccess, let requirement else { return false }
        var token = token
        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        var guest: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: tokenData] as CFDictionary, [], &guest) == errSecSuccess,
              let guest else { return false }
        return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
    }
}
