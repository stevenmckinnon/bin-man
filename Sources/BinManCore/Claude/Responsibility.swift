import Darwin
import Foundation

/// macOS decides what a process may open in private places (Full Disk Access, Documents, Desktop
/// and the rest) by its "responsible process", which a child takes from whoever started it. Left
/// alone, `claude` and everything it starts would count as Bin Man, holding whatever the user has
/// granted Bin Man. Started "disclaimed", it's responsible for itself, and macOS judges it as the
/// program it is: Anthropic's `claude`, which the user has granted nothing (or whatever they have
/// granted it themselves).
///
/// The call that does that, `responsibility_spawnattrs_setdisclaim`, has no header in the SDK and
/// isn't documented; it's exported by the system's libquarantine, and other shipping software
/// (Chromium, LLDB, Firefox, Electron apps) uses it for the same purpose. So it's looked up when it's
/// needed, never linked: on a macOS without it, nothing fails to load, and `claude` is started the
/// old way. Its partner `responsibility_get_pid_responsible_for_pid` is looked up the same way, to
/// confirm what macOS made of the child.
struct Responsibility: Sendable {
    /// Sets the disclaim attribute on spawn attributes. 0 is success. Nil where this macOS doesn't
    /// have the call.
    var setDisclaim: (@Sendable (UnsafeMutablePointer<posix_spawnattr_t?>) -> Int32)?
    /// The pid macOS holds responsible for a process. Nil where it can't be asked.
    var responsiblePID: (@Sendable (pid_t) -> pid_t)?

    private typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    private typealias ResponsibleFor = @convention(c) (pid_t) -> pid_t

    /// What this Mac offers, looked up once. A symbol only counts if it comes from a system library
    /// (`/usr/lib/system/`), not from something else loaded into the app under the same name.
    static let live: Responsibility = {
        // `RTLD_DEFAULT`, which Swift doesn't import: search everything already loaded.
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        func systemSymbol(_ name: String) -> UnsafeMutableRawPointer? {
            guard let symbol = dlsym(everywhere, name) else { return nil }
            var info = Dl_info()
            guard dladdr(symbol, &info) != 0, let file = info.dli_fname,
                  String(cString: file).hasPrefix("/usr/lib/system/") else { return nil }
            return symbol
        }
        var found = Responsibility(setDisclaim: nil, responsiblePID: nil)
        if let symbol = systemSymbol("responsibility_spawnattrs_setdisclaim") {
            let call = unsafeBitCast(symbol, to: SetDisclaim.self)
            found.setDisclaim = { attributes in call(attributes, 1) }
        }
        if let symbol = systemSymbol("responsibility_get_pid_responsible_for_pid") {
            let call = unsafeBitCast(symbol, to: ResponsibleFor.self)
            found.responsiblePID = { pid in call(pid) }
        }
        return found
    }()

    /// A macOS without the call: `claude` is started as it always was.
    static let unavailable = Responsibility(setDisclaim: nil, responsiblePID: nil)
}

/// Whether head office's `claude` holds any of the access the user has given Bin Man, as it
/// turned out when it was last started. Decided from what happened, not from what was asked for:
/// it's only `onItsOwn` when the attribute was set, the start succeeded, and macOS (where it can be
/// asked) names the child as responsible for itself. It falls back to the old way only for what
/// another program can't cause; a start that fails is an error, not a fallback.
public enum HeadOfficeIsolation: Sendable, Equatable, CustomStringConvertible {
    /// macOS counts `claude` as itself: it holds none of Bin Man's access.
    case onItsOwn
    /// `claude` runs as it did before, counted as Bin Man, with whatever access Bin Man has.
    case withBinMansAccess(Reason)

    public enum Reason: Sendable, Equatable {
        /// This macOS doesn't have the call.
        case unavailable
        /// The call was there but turned the request down (its result).
        case refused(Int32)
        /// It started, but macOS named another process responsible for it (that pid), or couldn't
        /// say (-1), so it was ended while still suspended and started the old way.
        case notConfirmed(pid_t)
    }

    /// What this macOS can be expected to do, before anything has been started.
    static func expected(_ responsibility: Responsibility = .live) -> HeadOfficeIsolation {
        responsibility.setDisclaim == nil ? .withBinMansAccess(.unavailable) : .onItsOwn
    }

    /// What this Mac can be expected to do, before head office has been asked anything.
    public static var expected: HeadOfficeIsolation { expected(.live) }

    /// For the log.
    public var description: String {
        switch self {
        case .onItsOwn: "on its own (holds none of Bin Man's access)"
        case .withBinMansAccess(.unavailable): "with Bin Man's access (this macOS has no way to start it on its own)"
        case .withBinMansAccess(.refused(let code)): "with Bin Man's access (macOS turned down starting it on its own: \(code))"
        case .withBinMansAccess(.notConfirmed(let pid)) where pid < 0:
            "with Bin Man's access (macOS couldn't confirm it was responsible for itself)"
        case .withBinMansAccess(.notConfirmed(let pid)): "with Bin Man's access (macOS held \(pid) responsible for it)"
        }
    }

    /// One plain line for Settings. `started` is false until head office has been asked something
    /// since the app opened, when it says what to expect instead.
    public func settingsLine(started: Bool) -> String {
        switch (self, started) {
        case (.onItsOwn, true):
            "Claude Code runs on its own: macOS doesn't give it any of the access you've given Bin Man."
        case (.onItsOwn, false):
            "Claude Code will run on its own: macOS won't give it any of the access you've given Bin Man."
        case (.withBinMansAccess(.unavailable), _):
            "Claude Code runs with the access you've given Bin Man: this version of macOS has no way to start it on its own."
        case (.withBinMansAccess, _):
            "Claude Code ran with the access you've given Bin Man last time: macOS didn't let Bin Man start it on its own."
        }
    }
}
