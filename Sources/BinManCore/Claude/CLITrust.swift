import Foundation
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
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// The decision, on the process itself, started but not yet let run: nothing can be swapped after it.
    func allows(process pid: pid_t) -> Bool {
        guard self == .anthropic else { return true }
        guard let requirement = Self.compiled() else { return false }
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
