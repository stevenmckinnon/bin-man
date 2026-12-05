import Foundation

/// What a run of head office produces, in the order it happens. `ClaudeSession.send` yields these.
public enum ChatEvent: Sendable, Equatable {
    /// The CLI is up and the conversation has an id (the same one on every follow-up turn).
    case started(sessionID: String)
    /// More of the reply. Concatenate in order; text after a tool call belongs in a new paragraph.
    case textDelta(String)
    /// Claude called one of our tools. `name` is the bare tool name (`list_folder`), `input` the
    /// complete arguments.
    case toolStarted(id: String, name: String, input: JSONValue)
    /// A tool came back. `summary` is a short line in his voice ("Had a look in ~/Downloads · 42 items");
    /// `result` is what the tool returned, parsed (nil when it wasn't JSON), for the expanded row.
    case toolFinished(id: String, summary: String, isError: Bool, result: JSONValue? = nil)
    /// A `propose_cleanup` call was validated by the tool. Sizes and verdicts come from the tool's
    /// result, never from what Claude asked for.
    case proposal(Proposal)
    /// An `offer_choices` call was checked by the tool: buttons to show under his message. Built
    /// from the tool's result, never from what Claude asked for.
    case choices(ChoiceOffer)
    /// The turn is over.
    case finished(ChatUsage)
}

/// What a turn cost. Tokens are for the main model; `costUSD` is the CLI's own estimate across
/// every model it used (it is list price, not what a subscription is charged).
public struct ChatUsage: Sendable, Equatable {
    public var sessionID: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var costUSD: Double
    public var durationMs: Int
    public var turns: Int

    public init(sessionID: String = "", inputTokens: Int = 0, outputTokens: Int = 0, cacheReadTokens: Int = 0,
                cacheWriteTokens: Int = 0, costUSD: Double = 0, durationMs: Int = 0, turns: Int = 0) {
        self.sessionID = sessionID
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
        self.durationMs = durationMs
        self.turns = turns
    }
}

/// Why a run ended without finishing. Thrown by the stream `ClaudeSession.send` returns.
public enum ChatFailure: Error, Sendable, Equatable {
    /// No `claude` command anywhere we looked.
    case notInstalled
    /// There's a `claude` command here, but it isn't signed by Anthropic, so it isn't started.
    case notTrusted(String)
    /// The CLI is there but nobody's signed in (or the sign-in expired).
    case notSignedIn
    /// Usage limit or rate limit. `resetsAt` when the CLI said.
    case rateLimited(resetsAt: Date?)
    /// The user stopped it.
    case cancelled
    /// The CLI doesn't understand a flag we rely on. Carries its own words.
    case cliTooOld(String)
    /// A run is already going in this session.
    case busy
    /// The app couldn't set up its end of head office's tools (the socket the relay connects to),
    /// so the turn wasn't started. Carries the reason, for the details.
    case toolsUnavailable(String)
    /// A guard (turn or budget cap) stopped the turn part-way.
    case capped(String)
    /// Anything else: network, API error, the CLI crashing.
    case cliError(String)

    /// The raw reason, for the "show details" part of an error row.
    public var detail: String {
        switch self {
        case .notTrusted(let path): "\(path) isn't signed by Anthropic, so Bin Man didn't start it."
        case .notInstalled: "The claude command wasn't found."
        case .notSignedIn: "Claude Code isn't signed in."
        case .rateLimited(let date):
            date.map { "Rate limited until \(ISO8601DateFormatter().string(from: $0))." } ?? "Rate limited."
        case .cancelled: "Stopped."
        case .cliTooOld(let message): message
        case .busy: "Already running."
        case .toolsUnavailable(let reason): "Head office's tools couldn't be set up: \(reason)"
        case .capped(let message): message
        case .cliError(let message): message
        }
    }
}

/// A cleanup head office recommends. Built from the `propose_cleanup` tool's *result*: every path
/// has been checked by `PathPolicy` and measured by us.
public struct Proposal: Sendable, Equatable, Identifiable {
    public enum Confidence: String, Sendable, Equatable, CaseIterable {
        case high, medium, low
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public enum Status: Sendable, Equatable {
            case accepted
            case rejected(String)
        }

        public var id: String { path }
        /// Absolute and resolved, as the tool checked it.
        public let path: String
        /// Claude's reason for suggesting it.
        public let reason: String
        /// Measured by the tool. Nil when rejected, or when measuring ran out of time.
        public let bytes: Int64?
        public let status: Status

        public init(path: String, reason: String, bytes: Int64?, status: Status) {
            self.path = path
            self.reason = reason
            self.bytes = bytes
            self.status = status
        }

        public var url: URL { URL(fileURLWithPath: path) }
        public var name: String { url.lastPathComponent }
        public var isAccepted: Bool { status == .accepted }
        public var rejection: String? { if case .rejected(let why) = status { why } else { nil } }
    }

    /// The tool call's id, so a proposal can be matched to its activity row.
    public let id: String
    public let title: String
    public let summary: String
    public let confidence: Confidence
    public let items: [Item]

    public init(id: String, title: String, summary: String, confidence: Confidence, items: [Item]) {
        self.id = id
        self.title = title
        self.summary = summary
        self.confidence = confidence
        self.items = items
    }

    public var accepted: [Item] { items.filter(\.isAccepted) }
    public var rejected: [Item] { items.filter { !$0.isAccepted } }
    public var acceptedBytes: Int64 { accepted.reduce(0) { $0 + ($1.bytes ?? 0) } }
}

/// A question head office asks with buttons (`offer_choices`), so the user can answer with a click.
///
/// A label is the model's text sent back as the user's own words: clicking one does exactly what
/// typing it and pressing Return would, and carries no more authority than that. Head office still
/// can't act, and a proposal still needs "Put on the kerb". A label never reaches `Decisions`, the
/// keep list, settings or the street's replies (`Dialogue`). Shown as plain text, never markdown.
public struct ChoiceOffer: Sendable, Equatable, Identifiable {
    /// Characters, after tidying.
    public static let questionLimit = 140
    public static let labelLimit = 40
    public static let choiceCounts = 2...3

    /// The tool call's id.
    public let id: String
    public let question: String
    public let choices: [String]

    /// Why an offer was refused, in words head office can act on.
    public enum Problem: Error, Equatable, Sendable {
        case noQuestion, questionTooLong(Int), wrongCount(Int), notText, emptyChoice, choiceTooLong(String), duplicate(String)

        public var message: String {
            switch self {
            case .noQuestion: "A question is needed: one sentence saying what you're asking."
            case .questionTooLong(let n): "The question is \(n) characters; keep it to \(ChoiceOffer.questionLimit) or fewer, one sentence."
            case .wrongCount(let n): "Offer 2 or 3 choices, not \(n)."
            case .notText: "Each choice must be a piece of text."
            case .emptyChoice: "A choice is empty. Each needs a few words."
            case .choiceTooLong(let label): "\"\(label.prefix(60))\" is too long for a button; keep each choice to \(ChoiceOffer.labelLimit) characters or fewer."
            case .duplicate(let label): "\"\(label)\" is offered twice. Make the choices different."
            }
        }
    }

    init(id: String, question: String, choices: [String]) {
        self.id = id
        self.question = question
        self.choices = choices
    }

    /// Tidies and checks what was asked for: whitespace trimmed, newlines (and runs of spaces) made
    /// one space, then the question 1 to 140 characters, 2 or 3 choices of 1 to 40, no two the same
    /// (ignoring case). The one place these rules live: the tool refuses with the problem, and the
    /// stream parser builds nothing from a result that doesn't pass.
    public static func checked(id: String, question: String?, choices: [JSONValue]?) -> Result<ChoiceOffer, Problem> {
        let question = tidy(question ?? "")
        if question.isEmpty { return .failure(.noQuestion) }
        if question.count > questionLimit { return .failure(.questionTooLong(question.count)) }
        let raw = choices ?? []
        guard choiceCounts.contains(raw.count) else { return .failure(.wrongCount(raw.count)) }
        var labels: [String] = []
        for value in raw {
            guard let text = value.string else { return .failure(.notText) }
            let label = tidy(text)
            if label.isEmpty { return .failure(.emptyChoice) }
            if label.count > labelLimit { return .failure(.choiceTooLong(label)) }
            if labels.contains(where: { $0.lowercased() == label.lowercased() }) { return .failure(.duplicate(label)) }
            labels.append(label)
        }
        return .success(ChoiceOffer(id: id, question: question, choices: labels))
    }

    /// One line: every run of whitespace, newlines included, becomes a single space.
    static func tidy(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
