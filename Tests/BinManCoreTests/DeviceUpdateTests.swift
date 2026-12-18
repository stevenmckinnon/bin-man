import Foundation
import Testing
@testable import BinManCore

@Suite struct DeviceUpdateTests {
    let home: TempDir
    init() throws { home = try TempDir() }

    @Test func updateFilesForDevicesGoInBackups() async throws {
        try home.file("Library/iTunes/iPhone Software Updates/iPhone17,1_27.2_Restore.ipsw", bytes: 3_000_000)
        try home.file("Library/iTunes/iPad Software Updates/iPad16,3_27.2_Restore.ipsw", bytes: 2_000_000)
        try home.file("Library/iTunes/iTunes Library.itl", bytes: 1_000_000)
        let bin = CleanupCategory.catalog(home: home.url).first { $0.id == "backups" }!
        let policy = PathPolicy(home: home.url, moveFacts: AlwaysMovable())
        let items = await DiskScanner(bins: [bin], policy: policy, running: NothingRunning()).scan(bin).items
        #expect(Set(items.map(\.name)) == ["iPhone17,1_27.2_Restore.ipsw", "iPad16,3_27.2_Restore.ipsw"])
        for item in items { #expect(policy.mayBin(item.url).isAllowed) }
    }
}
