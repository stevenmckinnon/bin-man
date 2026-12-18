import Foundation

/// Running low on room: one notification when free space drops under the line, and nothing more
/// until it has properly recovered and dropped again. `told` is kept between launches (in
/// `CharacterState`), so quitting and reopening on a full disk doesn't say it twice.
public enum LowSpace {
    /// Low is under 20 GB free, or under a tenth of the disk on a small one.
    public static func line(total: Int64) -> Int64 { min(20_000_000_000, total / 10) }

    /// It has to climb half as much again past the line before a later drop counts as a new one,
    /// so a Mac hovering on the edge hears about it once.
    public static func recovered(total: Int64) -> Int64 { line(total: total) * 3 / 2 }

    /// The free space now, and whether he's already said so. Returns what to remember, and whether
    /// to say it this time.
    public static func step(told: Bool, disk: DiskStats) -> (told: Bool, notify: Bool) {
        guard disk.total > 0 else { return (told, false) }
        if disk.available < line(total: disk.total) { return (true, !told) }
        if disk.available >= recovered(total: disk.total) { return (false, false) }
        return (told, false)
    }
}

extension Voice {
    /// The one low-space notification: how little is left, and what's ready to go (the kerb first,
    /// then the green bins as of the last look round).
    public static func lowSpaceNote(free: Int64, kerbCount: Int, kerbBytes: Int64, greenBytes: Int64) -> Note {
        let left = free.bytesString
        let title = "Running low on room"
        if kerbCount > 0, kerbBytes > 0 {
            let kerb = "\(things(kerbCount)), \(kerbBytes.bytesString)"
            return Note(title: title, body: say([
                "Only \(left) left on your Mac. There's \(kerb) on the kerb already; say the word and I'll take it.",
                "\(left) left, which isn't much. \(kerb.capitalizedFirst) waiting on the kerb whenever you want it gone.",
            ]))
        }
        if greenBytes >= ScanChanges.growthFloor {
            return Note(title: title, body: say([
                "Only \(left) left on your Mac. About \(greenBytes.bytesString) in the green bins is safe to go; nothing moves till you say.",
                "\(left) left, which isn't much. The green bins have about \(greenBytes.bytesString) you won't miss. Have a look when you can.",
            ]))
        }
        return Note(title: title, body: say([
            "Only \(left) left on your Mac. Open Bin Man and I'll have a look round for what can go.",
            "\(left) left, which isn't much. Come and see what's in the bins; I'll find the big stuff.",
        ]))
    }
}
