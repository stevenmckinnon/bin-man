import Foundation
import LightweightCodeRequirements
import Security

/// Whose `claude` Bin Man will start. macOS counts whatever he starts as him, folder access and all,
/// so it has to be Anthropic's own program and not just something with its name in a folder anyone
/// running as the user can write to.
public enum CLITrust: Sendable, Equatable {
    /// Signed by Anthropic with its Developer ID, as Claude Code.
    case anthropic
    /// Anything. Only for tests, whose `claude` is a script.
    case any

    static let requirement = """
    identifier "com.anthropic.claude-code" and anchor apple generic \
    and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
    and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
    and certificate leaf[subject.OU] = "Q6L2SF6YDW"
    """

    private static func compiled() -> SecRequirement? {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(Self.requirement as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// Quick, for choosing which `claude` to start and saying why none will do: the signature says
    /// it's theirs. Not the decision; the file can change before it's started.
    func looksRight(_ path: String) -> Bool {
        guard self == .anthropic else { return true }
        guard let requirement = Self.compiled() else { return false }
        // Claude Code now ships as an app bundle, with `claude` a link to the program inside it. Its
        // signature seals the bundle's Info.plist, which is only found from the program's real place:
        // checked through the link, it fails as if the plist had been changed.
        guard let real = realpath(path, nil) else { return false }
        defer { free(real) }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: String(cString: real)) as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// The same for the kernel, which ends anything else before it runs a single instruction.
    @available(macOS 14.4, *)
    static func launchRequirement() throws -> LaunchCodeRequirement {
        try .allOf {
            SigningIdentifier("com.anthropic.claude-code")
            TeamIdentifier("Q6L2SF6YDW")
            ValidationCategory(.developerID)
        }
    }

    /// Whether the process that was started is what was asked for: Anthropic's program, with exactly
    /// these arguments. A script can name Anthropic's program as its interpreter, which makes the
    /// process theirs but puts the script's own arguments before ours; the arguments show it.
    func allows(process pid: pid_t, arguments: [String]) -> Bool {
        guard self == .anthropic else { return true }
        // Its name is its path, which Foundation may spell without `/private`. The rest is exact.
        guard let name = arguments.first, let started = Self.arguments(of: pid), let startedAs = started.first,
              PathPolicy.samePath(startedAs, name), started.dropFirst().elementsEqual(arguments.dropFirst()) else { return false }
        return isAnthropic(process: pid)
    }

    /// What the kernel started a process with, its name first. Nil when it's gone or can't be asked.
    static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        // The count, the program's path, padding, then each argument ended by a zero.
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var i = 4
        while i < size, bytes[i] != 0 { i += 1 }
        while i < size, bytes[i] == 0 { i += 1 }
        var out: [String] = []
        while out.count < count, i < size {
            let start = i
            while i < size, bytes[i] != 0 { i += 1 }
            out.append(String(decoding: bytes[start..<i], as: UTF8.self))
            i += 1
        }
        return out.count == count ? out : nil
    }

    private func isAnthropic(process pid: pid_t) -> Bool {
        guard let requirement = Self.compiled() else { return false }
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
