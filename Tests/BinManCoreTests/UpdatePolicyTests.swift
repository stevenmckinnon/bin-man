import Foundation
import Testing
@testable import BinManCore

/// Updates must be completely off everywhere except the released app someone installed.
@Suite struct UpdatePolicyTests {
    static let app = "/Applications/Bin Man.app"
    static let id = "uk.co.stevenmckinnon.binman"
    static let release: [String: Any] = [
        "SUFeedURL": "https://raw.githubusercontent.com/stevenmckinnon/bin-man/main/appcast.xml",
        "SUPublicEDKey": "+jvp2GZnicJcJq30ewglzmWw0zbCzAGxLb5/SYHZBVI=",
    ]

    func decide(path: String = app, id: String? = id, info: [String: Any] = release, args: [String] = ["BinMan"],
                isolated: Bool = false) -> UpdatePolicy.Decision {
        UpdatePolicy.decide(bundlePath: path, bundleID: id, info: info, arguments: args, isolated: isolated)
    }

    @Test func theInstalledReleaseChecks() {
        #expect(decide() == .active(testFeed: nil))
        // Launched by Finder or LaunchServices with its usual extra arguments.
        #expect(decide(args: ["BinMan", "-NSDocumentRevisionsDebugMode", "YES"]).isActive)
    }

    @Test func theBareBinaryNeverChecks() {
        #expect(!decide(path: "/repo/.build/debug").isActive)
        #expect(!decide(path: "/repo/.build/release", info: [:]).isActive)
    }

    @Test func aBundleWithoutAFeedOrKeyNeverChecks() {
        #expect(!decide(info: [:]).isActive)
        #expect(!decide(info: ["SUFeedURL": "https://example.com/appcast.xml"]).isActive)
        #expect(!decide(info: ["SUPublicEDKey": "abc"]).isActive)
        #expect(!decide(info: ["SUFeedURL": "", "SUPublicEDKey": ""]).isActive)
    }

    @Test func isolationAndDeveloperFlagsNeverCheck() {
        #expect(!decide(isolated: true).isActive)
        for flag in ["--ui-smoke", "--mcp", "--chat-probe", "--stream-check", "--fake-chat", "--debug-binday", "--data-dir",
                     "--home", "--render-street", "--render-dmg-background", "--render-settings"] {
            #expect(!decide(args: ["BinMan", flag, "x"]).isActive, "\(flag)")
        }
    }

    @Test func theTestFeedOnlyWorksInATestBundleIsolatedAndLocal() {
        var info = Self.release
        info[UpdatePolicy.testFeedKey] = "http://127.0.0.1:8123/appcast.xml"
        let testID = Self.id + UpdatePolicy.testBundleIDSuffix
        #expect(decide(id: testID, info: info, isolated: true) == .active(testFeed: "http://127.0.0.1:8123/appcast.xml"))
        // The real bundle id with a test feed: refused, so a slip can't ship a release that reads it.
        #expect(!decide(info: info, isolated: true).isActive)
        // Not isolated: refused, so the test build never meets the real records.
        #expect(!decide(id: testID, info: info, isolated: false).isActive)
        // Anywhere but this Mac: refused.
        info[UpdatePolicy.testFeedKey] = "https://example.com/appcast.xml"
        #expect(!decide(id: testID, info: info, isolated: true).isActive)
    }
}
