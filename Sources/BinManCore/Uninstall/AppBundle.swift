import CoreServices
import Foundation
import Security

/// What an app's code signature says about it. Read through the public Security framework.
public struct AppSigning: Sendable, Equatable {
    /// The developer's team (`EQHXZ8M8AV`). Nil for unsigned or ad-hoc signed apps.
    public var teamID: String?
    /// Signed by Apple as part of macOS or one of Apple's own apps (`anchor apple`). App Store
    /// apps from other developers are not: they satisfy `anchor apple generic` only.
    public var isApple: Bool
    /// The App Groups it's entitled to (`com.apple.security.application-groups`): the names of
    /// its Group Containers.
    public var appGroups: [String]

    public init(teamID: String? = nil, isApple: Bool = false, appGroups: [String] = []) {
        self.teamID = teamID
        self.isApple = isApple
        self.appGroups = appGroups
    }
}

/// Reads a bundle's signature. Injectable so tests can give fixture apps a team and groups.
public protocol SigningReader: Sendable {
    func signing(ofBundleAt path: String) -> AppSigning
}

public struct SystemSigningReader: SigningReader {
    public init() {}

    public func signing(ofBundleAt path: String) -> AppSigning {
        var out = AppSigning()
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return out }
        var info: CFDictionary?
        if SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           let dict = info as? [String: Any] {
            out.teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String
            if let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
               let groups = entitlements["com.apple.security.application-groups"] as? [String] {
                out.appGroups = groups
            }
        }
        // Only the signature's own structure is checked against the requirement (not every
        // resource file): quick even for a huge app, and enough to tell whose it is.
        var requirement: SecRequirement?
        if SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess, let requirement {
            let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable)
            out.isApple = SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        }
        return out
    }
}

/// Never reads a signature: everything unsigned. For tests that don't care.
public struct NoSigningReader: SigningReader {
    public init() {}
    public func signing(ofBundleAt path: String) -> AppSigning { AppSigning() }
}

/// What an app bundle says about itself, read from its Info.plist and signature. Nothing inside
/// the app is run or opened beyond those.
public struct AppBundleInfo: Sendable, Equatable {
    /// Canonical: links resolved and spelled as on disk.
    public let path: String
    public let bundleID: String
    public let name: String
    public let version: String?
    /// `CFBundleExecutable`: also the name crash reports are filed under.
    public let executable: String?
    public let signing: AppSigning
    /// The identity of the folder itself, so a swap after approval is noticed.
    public let device: Int64
    public let inode: UInt64
    /// Bundle ids of apps, helpers, login items and extensions inside it. Their data belongs to it too.
    public let innerBundleIDs: [String]
    /// The names it goes by: Info.plist names and the file name (it may have been renamed).
    public let names: [String]

    public init(path: String, bundleID: String, name: String, version: String?, executable: String?, signing: AppSigning,
                device: Int64, inode: UInt64, innerBundleIDs: [String], names: [String]) {
        self.path = path
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.executable = executable
        self.signing = signing
        self.device = device
        self.inode = inode
        self.innerBundleIDs = innerBundleIDs
        self.names = names
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var fileName: String { (path as NSString).lastPathComponent }
    public var teamID: String? { signing.teamID }
}

public enum AppBundleReader {
    public enum Problem: Error, Sendable, Equatable {
        case gone
        /// No Info.plist, no identifier, or no executable: not an app, whatever its name.
        case notABundle
    }

    /// Reads the bundle at an already-checked canonical path.
    public static func read(_ path: String, signing reader: SigningReader) -> Result<AppBundleInfo, Problem> {
        var st = stat()
        guard lstat(path, &st) == 0 else { return .failure(.gone) }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return .failure(.notABundle) }
        guard let info = infoPlist(path),
              let id = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespaces), !id.isEmpty else {
            return .failure(.notABundle)
        }
        // A real app says it's an application (when it says anything) and has its program inside.
        if let type = info["CFBundlePackageType"] as? String, type != "APPL" { return .failure(.notABundle) }
        guard let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty, !executable.contains("/") else {
            return .failure(.notABundle)
        }
        var exe = stat()
        let exePath = (path as NSString).appendingPathComponent("Contents/MacOS/\(executable)")
        guard lstat(exePath, &exe) == 0, (exe.st_mode & S_IFMT) == S_IFREG else { return .failure(.notABundle) }

        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var names: [String] = []
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = (info[key] as? String)?.trimmingCharacters(in: .whitespaces), !value.isEmpty, !names.contains(value) {
                names.append(value)
            }
        }
        if !names.contains(fileName) { names.append(fileName) }
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String)
        return .success(AppBundleInfo(
            path: path, bundleID: id, name: names.first ?? fileName, version: version, executable: executable,
            signing: reader.signing(ofBundleAt: path), device: Int64(st.st_dev), inode: UInt64(st.st_ino),
            innerBundleIDs: innerIDs(path), names: names))
    }

    public static func infoPlist(_ bundle: String) -> [String: Any]? {
        let plist = (bundle as NSString).appendingPathComponent("Contents/Info.plist")
        var st = stat()
        // Not a link, and not something huge pretending to be a plist.
        guard lstat(plist, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size < 4_000_000,
              let data = FileManager.default.contents(atPath: plist) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// Bundles inside the app that macOS knows by their own ids: login items, helpers, extensions,
    /// XPC services. Bounded: only the conventional places, two levels deep.
    static func innerIDs(_ app: String) -> [String] {
        let places = ["Contents/Library/LoginItems", "Contents/Library/LaunchServices", "Contents/Helpers",
                      "Contents/PlugIns", "Contents/XPCServices", "Contents/Frameworks", "Contents/Library/SystemExtensions"]
        var ids: [String] = []
        for place in places {
            let folder = (app as NSString).appendingPathComponent(place)
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for child in children.prefix(200) {
                let ext = (child as NSString).pathExtension.lowercased()
                guard ["app", "appex", "xpc", "systemextension"].contains(ext) else { continue }
                if let id = infoPlist((folder as NSString).appendingPathComponent(child))?["CFBundleIdentifier"] as? String,
                   !id.isEmpty, !ids.contains(id) {
                    ids.append(id)
                }
            }
        }
        return ids
    }

    /// When the app was last opened, as Spotlight recorded it. Nil when it doesn't know.
    public static func lastOpened(_ path: String) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, URL(fileURLWithPath: path) as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
