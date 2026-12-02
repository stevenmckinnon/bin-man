import Foundation

/// A random value made for one head-office turn, so the connection that arrives at `MCPEndpoint`
/// can be tied to the turn it belongs to.
///
/// The app makes one per turn and registers it with the endpoint (`MCPEndpoint.begin`); `claude`
/// starts the relay with it (`BinMan --mcp <socket> <ticket>`); the relay hands it back in its hello.
///
/// It is not a secret, and nothing relies on it being one. It travels in the arguments `claude`
/// starts the relay with, and any program running as the same user can read another process's
/// arguments and environment, Anthropic's signed `claude` included. Who may connect is decided by
/// what the kernel says about the other end of the socket (`PeerVerifier`); the ticket only says
/// which turn that connection is for, and that it's the first and only one for it.
public struct TurnTicket: Sendable, Hashable, CustomStringConvertible {
    public let value: String

    /// A new one: 128 random bits, base64url without padding (22 characters, safe in argv and JSON).
    /// Never starting with `-`: it's an argument on the relay's command line, and one starting `--`
    /// would read as a flag (which a released copy refuses).
    public init() {
        self.value = Self.fresh()
    }

    // Kept as a plain function with no loop: an optimised build of a `repeat … while` here
    // crashed the compiler in Xcode 26.6 (CI's). A leading `-` is swapped for a letter instead of
    // drawn again; the ticket isn't a secret, so the few bits that costs don't matter.
    private static func fresh() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        let text = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return text.hasPrefix("-") ? "A" + text.dropFirst() : text
    }

    /// One read back, as the relay passes it on.
    public init(value: String) { self.value = value }

    /// Whether `text` has the shape `init()` makes: 22 characters of base64url, not starting with `-`.
    public static func isWellFormed(_ text: String) -> Bool {
        text.utf8.count == 22 && !text.hasPrefix("-")
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    public var description: String { value }
}

/// The first line the relay sends over the socket, before any MCP traffic:
///
/// ```
/// {"binman_relay":1,"ticket":"<TurnTicket>","version":"<app version>"}
/// ```
///
/// One place for the format, so the relay and the endpoint can't drift apart. The version is the
/// app's own: a relay started from a newer copy of the app (an update swapped the bundle while a
/// turn was running) would be the same code identity as far as signing goes, and only the version
/// tells them apart.
public struct RelayHello: Sendable, Equatable {
    /// Which shape of hello this is. Bumped if the relay protocol ever changes.
    public static let revision: Int64 = 1
    /// A hello is a few dozen bytes; anything longer than this isn't one.
    public static let maxLength = 1024

    public var ticket: String
    public var version: String

    public init(ticket: TurnTicket, version: String) {
        self.ticket = ticket.value
        self.version = version
    }

    /// The line to send, newline included.
    public func line() -> Data {
        let value: JSONValue = ["binman_relay": .int(Self.revision), "ticket": .string(ticket), "version": .string(version)]
        var data = value.encoded()
        data.append(0x0A)
        return data
    }

    /// A hello read back, or nil if the line isn't exactly one: an object with these three keys and
    /// no others, of this revision.
    public static func parse(_ line: Data) -> RelayHello? {
        guard line.count <= maxLength, let value = try? JSONValue.parse(line), let fields = value.object,
              fields.count == 3, fields["binman_relay"] == .int(revision),
              let ticket = fields["ticket"]?.string, let version = fields["version"]?.string else { return nil }
        return RelayHello(ticket: TurnTicket(value: ticket), version: version)
    }
}
