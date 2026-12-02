import Foundation

/// Whether this run of Bin Man may check for updates, decided once at launch from facts the app
/// gathers (where it's running from, its Info.plist, its arguments, whether it's isolated).
///
/// Updates are for the released app someone installed, and nothing else. They stay completely off
/// (Sparkle isn't even loaded) for `swift run` and the bare binary, a development bundle without a
/// feed, any isolated run (`--data-dir`), the smoke run, the renders and other developer flags,
/// and the command-line modes (`--mcp`, `--chat-probe`), which never reach the app anyway.
///
/// One exception, for the end-to-end update test only: a bundle built with
/// `scripts/build-app.sh --update-test-feed URL` carries `testFeedKey` in its (signed) Info.plist
/// and a bundle id of its own. It checks that feed, and only while isolated. A release build can't
/// carry the key: `scripts/release.sh` refuses a bundle that has it.
public enum UpdatePolicy {
    public static let testFeedKey = "BinManUpdateTestFeed"
    public static let testBundleIDSuffix = ".updatetest"

    public enum Decision: Equatable, Sendable {
        /// Check for updates; `testFeed` replaces the Info.plist feed (developer test only).
        case active(testFeed: String?)
        /// Leave Sparkle unloaded, for this reason (shown in Settings and the log).
        case inert(String)

        public var isActive: Bool { if case .active = self { true } else { false } }
    }

    /// Flags that mean "a developer is running this", whatever else is going on.
    static let developerFlags: Set<String> = [
        "--ui-smoke", "--mcp", "--chat-probe", "--stream-check", "--fake-chat", "--debug-binday", "--data-dir", "--home",
    ]

    public static func decide(bundlePath: String, bundleID: String?, info: [String: Any], arguments: [String],
                              isolated: Bool) -> Decision {
        guard bundlePath.hasSuffix(".app") || bundlePath.hasSuffix(".app/") else {
            return .inert("Not a built app (running the bare binary)")
        }
        // A development build ("Bin Man Dev") never checks, even if a feed found its way in: an
        // update would replace it with the released app.
        if BundleIdentity.isDevelopment(bundleID) {
            return .inert("Development build")
        }
        let feed = (info["SUFeedURL"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let key = (info["SUPublicEDKey"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard feed != nil, key != nil else {
            return .inert("Development build: no update feed")
        }
        let flags = arguments.dropFirst()
        if let testFeed = info[testFeedKey] as? String, !testFeed.isEmpty {
            // The update test: its own bundle id (so Sparkle's own preferences never land in the
            // real app's), isolated, and only ever a local server.
            guard bundleID?.hasSuffix(testBundleIDSuffix) == true else { return .inert("Test feed in a real bundle") }
            guard isolated else { return .inert("The update test build only runs isolated") }
            guard let url = URL(string: testFeed), let host = url.host, ["127.0.0.1", "localhost"].contains(host) else {
                return .inert("The update test feed must be on this Mac")
            }
            return .active(testFeed: testFeed)
        }
        if isolated { return .inert("Isolated run (--data-dir)") }
        if let flag = flags.first(where: { developerFlags.contains($0) || $0.hasPrefix("--render-") }) {
            return .inert("Developer run (\(flag))")
        }
        return .active(testFeed: nil)
    }
}
