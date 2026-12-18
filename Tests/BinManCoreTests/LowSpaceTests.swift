import Foundation
import Testing
@testable import BinManCore

@Suite struct LowSpaceTests {
    static let gb: Int64 = 1_000_000_000
    func disk(_ free: Int64, of total: Int64 = 500) -> DiskStats { DiskStats(total: total * Self.gb, available: free * Self.gb) }

    @Test func theLineIsTwentyGigabytesOrATenthOfASmallDisk() {
        #expect(LowSpace.line(total: 500 * Self.gb) == 20 * Self.gb)
        #expect(LowSpace.line(total: 120 * Self.gb) == 12 * Self.gb)
    }

    @Test func heSaysItOnceUntilTheresProperlyRoomAgain() {
        var told = false
        var said = 0
        // Plenty, low, lower, a little back (not recovered), low again, properly recovered, low again.
        for free in [80, 19, 5, 25, 18, 31, 10] as [Int64] {
            let step = LowSpace.step(told: told, disk: disk(free))
            told = step.told
            if step.notify { said += 1 }
        }
        #expect(said == 2)
        #expect(told)
    }

    @Test func aDiskItCantReadSaysNothing() {
        let step = LowSpace.step(told: false, disk: DiskStats(total: 0, available: 0))
        #expect(!step.notify && !step.told)
    }

    @Test func theNoteNamesWhatsReadyToGo() {
        let free = 9 * Self.gb
        let lines = Lines.capturing {
            _ = Voice.lowSpaceNote(free: free, kerbCount: 3, kerbBytes: 2 * Self.gb, greenBytes: 5 * Self.gb)
            _ = Voice.lowSpaceNote(free: free, kerbCount: 0, kerbBytes: 0, greenBytes: 5 * Self.gb)
            _ = Voice.lowSpaceNote(free: free, kerbCount: 0, kerbBytes: 0, greenBytes: 0)
        }.map(\.options)
        #expect(lines.count == 3)
        for body in lines[0] { #expect(body.contains("3 things") && body.lowercased().contains("kerb")) }
        for body in lines[1] { #expect(body.contains("green bins") && body.contains((5 * Self.gb).bytesString)) }
        for body in lines[2] { #expect(!body.contains("green") && !body.lowercased().contains("kerb")) }
        for body in lines.flatMap({ $0 }) {
            #expect(body.contains(free.bytesString))
            #expect(body.count <= Voice.noteLimit, "\(body.count) “\(body)”")
            #expect(!body.contains("—"))
        }
    }

    @Test func theSettingIsOnAndOldPreferencesStillLoad() throws {
        #expect(GeneralSettings().notifyLowSpace)
        let old = try JSONDecoder().decode(GeneralSettings.self, from: Data(#"{"soundsOn":false}"#.utf8))
        #expect(old.notifyLowSpace && !old.soundsOn)
        let state = try JSONDecoder().decode(CharacterState.self, from: Data(#"{"onboarded":true}"#.utf8))
        #expect(!state.lowSpaceTold)
    }
}
