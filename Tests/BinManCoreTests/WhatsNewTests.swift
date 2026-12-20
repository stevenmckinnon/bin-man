import Foundation
import Testing
@testable import BinManCore

struct WhatsNewTests {
    @Test func versionsCompareAsNumbers() {
        #expect(ReleaseVersion.isNewer("0.10.0", than: "0.9.0"))
        #expect(ReleaseVersion.isNewer("0.19.0", than: "0.18.1"))
        #expect(ReleaseVersion.isNewer("1.0", than: "0.99.99"))
        #expect(!ReleaseVersion.isNewer("1.0", than: "1.0.0"))
        #expect(!ReleaseVersion.isNewer("0.18.0", than: "0.18.0"))
        #expect(!ReleaseVersion.isNewer("0.17.0", than: "0.18.0"))
        #expect(ReleaseVersion.isNewer("0.19.0-beta.1", than: "0.18.0"))
        #expect(!ReleaseVersion.isNewer("Development build", than: "0.1.0"))
        #expect(!ReleaseVersion.isNewer("0.2.0", than: ""))
        #expect(ReleaseVersion.parts("0.19.0 (0.19.0)") == [0, 19, 0])
        #expect(ReleaseVersion.parts("x.1") == nil)
    }

    @Test func firstRunRemembersQuietly() {
        #expect(WhatsNew.step(lastSeen: nil, running: "0.19.0") == .init(show: false, remember: "0.19.0"))
        #expect(WhatsNew.step(lastSeen: "garbage", running: "0.19.0") == .init(show: false, remember: "0.19.0"))
    }

    @Test func aNewerVersionIsAnnouncedOnce() {
        #expect(WhatsNew.step(lastSeen: "0.18.0", running: "0.19.0") == .init(show: true, remember: "0.19.0"))
        #expect(WhatsNew.step(lastSeen: "0.19.0", running: "0.19.0") == .init(show: false, remember: nil))
    }

    @Test func anOlderCopyNeverLowersIt() {
        // The development build shares the records: running it, then the installed copy again, says nothing.
        #expect(WhatsNew.step(lastSeen: "0.19.0", running: "0.18.0") == .init(show: false, remember: nil))
    }

    @Test func noVersionNoChange() {
        #expect(WhatsNew.step(lastSeen: "0.18.0", running: nil) == .init(show: false, remember: nil))
        #expect(WhatsNew.step(lastSeen: "0.18.0", running: "Development build") == .init(show: false, remember: nil))
    }

    @Test func theNoticeGoesOnceInstalled() {
        #expect(UpdateNotice.stillWaiting("0.19.0", running: "0.18.0") == "0.19.0")
        #expect(UpdateNotice.stillWaiting("0.19.0", running: "0.19.0") == nil)
        #expect(UpdateNotice.stillWaiting("0.19.0", running: "0.20.0") == nil)
        #expect(UpdateNotice.stillWaiting(nil, running: "0.18.0") == nil)
        #expect(UpdateNotice.stillWaiting("", running: "0.18.0") == nil)
        #expect(UpdateNotice.stillWaiting("0.19.0", running: nil) == "0.19.0")
    }

    @Test func parsesReleaseNotes() throws {
        let notes = try #require(ReleaseNotes.parse("""
        A bin for the AI tools.

        - **AI tools, a new green bin.** Claude Code keeps its old builds.
        - **What grew.** Open a bin that's put on weight.
        - A line with no lead-in.

        As always, nothing moves until you say.
        """))
        #expect(notes.headline == "A bin for the AI tools.")
        #expect(notes.items.count == 3)
        #expect(notes.items[0] == .init(title: "AI tools, a new green bin.", body: "Claude Code keeps its old builds."))
        #expect(notes.items[2] == .init(title: "", body: "A line with no lead-in."))
        #expect(notes.closing == "As always, nothing moves until you say.")
    }

    @Test func parsesEveryShippedReleaseNote() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("release-notes")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }
        #expect(!files.isEmpty)
        for file in files {
            let notes = ReleaseNotes.parse(try String(contentsOf: file, encoding: .utf8))
            #expect(notes != nil, "\(file.lastPathComponent)")
            #expect(notes?.headline.isEmpty == false, "\(file.lastPathComponent): no headline")
        }
        #expect(ReleaseNotes.parse("\n\n") == nil)
    }
}
