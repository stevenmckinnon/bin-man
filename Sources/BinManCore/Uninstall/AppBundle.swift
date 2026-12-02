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
    /// The signature checks out against Apple's chain for that team (Developer ID, or the App
    /// Store's own signing). Only then are the team and the groups more than the app's own say-so:
    /// anyone can write any team or group into a signature that nothing vouches for.
    public var verified: Bool
    /// The App Store signed it (its certificate carries Apple's App Store marker, under Apple's
    /// chain). Only then are its bundle id and its `group.` names bound to its team: a Developer
    /// ID vouches for the team alone, and a notarised app may call itself, and its groups, anything.
    public var appStore: Bool

    public init(teamID: String? = nil, isApple: Bool = false, appGroups: [String] = [], verified: Bool = false, appStore: Bool = false) {
        self.teamID = teamID
        self.isApple = isApple
        self.appGroups = appGroups
        self.verified = verified
        self.appStore = appStore
    }
}

/// Reads a bundle's signature. Injectable so tests can give fixture apps a team and groups.
public protocol SigningReader: Sendable {
    func signing(ofBundleAt path: String) -> AppSigning
    /// Only the groups a bundle claims, for asking every other app and extension who uses a group.
    /// Nothing is verified: a claim is enough to leave a group alone.
    func appGroups(ofBundleAt path: String) -> [String]
}

extension SigningReader {
    public func appGroups(ofBundleAt path: String) -> [String] { signing(ofBundleAt: path).appGroups }
}

public struct SystemSigningReader: SigningReader {
    public init() {}

    public func signing(ofBundleAt path: String) -> AppSigning {
        var out = AppSigning()
        guard let code = Self.code(path) else { return out }
        if let dict = Self.information(code) {
            out.teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String
            out.appGroups = Self.groups(dict)
        }
        // Only the signature's own structure is checked against the requirement (not every
        // resource file): quick even for a huge app, and enough to tell whose it is.
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable)
        func satisfies(_ text: String) -> Bool {
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
            return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        }
        out.isApple = satisfies("anchor apple")
        // The team only counts when Apple's chain says the certificate is that team's (Developer
        // ID), or the App Store signed it (Apple re-signs what it reviewed, entitlements and all).
        if let team = out.teamID, AppLeftovers.isTeamID(team) {
            out.verified = satisfies("anchor apple generic and (certificate leaf[subject.OU] = \"\(team)\" or certificate leaf[field.1.2.840.113635.100.6.1.9])")
            // The App Store's marker alone (a Developer ID certificate never carries it).
            out.appStore = out.verified && satisfies("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9]")
        }
        return out
    }

    public func appGroups(ofBundleAt path: String) -> [String] {
        guard let code = Self.code(path), let dict = Self.information(code) else { return [] }
        return Self.groups(dict)
    }

    private static func code(_ path: String) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    private static func information(_ code: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return info as? [String: Any]
    }

    private static func groups(_ dict: [String: Any]) -> [String] {
        guard let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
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
        var ids: [String] = []
        for inner in innerBundles(app) where !ids.contains(inner.id) { ids.append(inner.id) }
        return ids
    }

    /// The same bundles, with where each is: asked about every other app too, for the ids and
    /// groups its parts claim. Links inside the app aren't followed.
    static func innerBundles(_ app: String) -> [(path: String, id: String)] {
        let places = ["Contents/Library/LoginItems", "Contents/Library/LaunchServices", "Contents/Helpers",
                      "Contents/PlugIns", "Contents/XPCServices", "Contents/Frameworks", "Contents/Library/SystemExtensions"]
        var out: [(path: String, id: String)] = []
        for place in places {
            let folder = (app as NSString).appendingPathComponent(place)
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for child in children.prefix(200) {
                let ext = (child as NSString).pathExtension.lowercased()
                guard ["app", "appex", "xpc", "systemextension"].contains(ext) else { continue }
                let path = (folder as NSString).appendingPathComponent(child)
                if !KerbStore.isSymlink(path), let id = infoPlist(path)?["CFBundleIdentifier"] as? String, !id.isEmpty { out.append((path, id)) }
            }
        }
        return out
    }

    /// When the app was last opened, as Spotlight recorded it. Nil when it doesn't know.
    public static func lastOpened(_ path: String) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, URL(fileURLWithPath: path) as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
