import Foundation
import MachO

/// Which build of Bin Man this process is, as one string. Head office's endpoint and the relay
/// `claude` starts each say theirs, and a relay whose string isn't the app's is turned away: an
/// update can replace the app on disk while a chat turn is running, and a relay started from the
/// new copy would then be talking to the old app. Both sides are the same program, so a signature
/// can't tell them apart; this can.
///
/// A built app: its version and build number from Info.plist ("0.16.0 (0.16.0)"). A bare binary
/// from `swift build` has no Info.plist, so it's "development" and the binary's own build UUID,
/// which changes with every build: rebuilding while the app runs is the same kind of swap.
public enum AppVersion {
    /// Worked out once, the first time it's asked for. The app asks early (see `HeadOfficeTransport`)
    /// so that it's the copy that was launched, not one an update put there since.
    public static let current: String = describe(info: Bundle.main.infoDictionary, binaryID: mainBinaryUUID())

    static func describe(info: [String: Any]?, binaryID: String?) -> String {
        if let short = info?["CFBundleShortVersionString"] as? String, !short.isEmpty {
            let build = info?["CFBundleVersion"] as? String
            return build.map { "\(short) (\($0))" } ?? short
        }
        return "development " + (binaryID ?? "unknown")
    }

    /// The LC_UUID of the main executable, which the linker makes fresh for every build.
    static func mainBinaryUUID() -> String? {
        guard let header = _dyld_get_image_header(0) else { return nil }
        guard header.pointee.magic == MH_MAGIC_64 else { return nil }
        var command = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0..<header.pointee.ncmds {
            let load = command.load(as: load_command.self)
            if load.cmd == UInt32(LC_UUID) {
                let uuid = command.load(as: uuid_command.self).uuid
                return UUID(uuid: uuid).uuidString
            }
            command = command.advanced(by: Int(load.cmdsize))
        }
        return nil
    }
}
