import BinManCore
import Foundation

/// `BinMan --chat-probe "first message" ["follow-up" …] [--cancel-after SECONDS] [--model NAME] [--raw FILE]`
///
/// Runs real turns through `ClaudeSession` exactly as the app does (same CLI flags, the same relay:
/// this very executable with `--mcp <socket> <ticket>`, and an endpoint of its own answering the
/// tools in this process, from its own folders) and prints every event, one per line. Each extra message is
/// a follow-up in the same conversation. `--cancel-after` cancels the *last* turn that many seconds
/// in. For checking head office end to end without a screen. Costs real usage, so keep it short.
enum ChatProbe {
    static func run(arguments: [String]) -> Int32 {
        var prompts: [String] = []
        var cancelAfter: Double?
        var model: String?
        var raw: URL?
        var i = 0
        while i < arguments.count {
            switch arguments[i] {
            case "--cancel-after" where i + 1 < arguments.count:
                cancelAfter = Double(arguments[i + 1]); i += 2
            case "--raw" where i + 1 < arguments.count:
                raw = URL(fileURLWithPath: arguments[i + 1]); i += 2
            case "--model" where i + 1 < arguments.count:
                model = arguments[i + 1]; i += 2
            default:
                prompts.append(arguments[i]); i += 1
            }
        }
        if prompts.first == "--store" {
            prompts.removeFirst()
            guard let prompt = prompts.first else { return 2 }
            return storeProbe(prompt)
        }
        guard !prompts.isEmpty else {
            FileHandle.standardError.write(Data("usage: BinMan --chat-probe \"message\" [\"follow-up\"…] [--cancel-after S] [--model M]\n".utf8))
            return 2
        }
        guard let executable = HeadOfficeLauncher.relayExecutable() else {
            say("! can't find my own executable")
            return 1
        }
        if let cli = ClaudeCLI.locate() {
            say("cli: \(cli.executable.path) version \(cli.version() ?? "?")")
        }
        // This process is the app here: the tools run in it, with whatever isolation it was started with.
        let endpoint = HeadOfficeEndpoint.live()
        defer { endpoint.stop() }
        var config = ClaudeSession.Configuration(relayCommand: executable, tools: endpoint)
        config.model = model
        config.rawTranscript = raw
        let session = ClaudeSession(configuration: config)
        let done = DispatchSemaphore(value: 0)
        let status = LockedStatus()
        Task.detached {
            for (index, prompt) in prompts.enumerated() {
                let isLast = index == prompts.count - 1
                say("\n>>> turn \(index + 1): \(prompt)")
                if isLast, let cancelAfter {
                    Task.detached {
                        try? await Task.sleep(for: .seconds(cancelAfter))
                        say("\n[probe] cancelling after \(cancelAfter)s")
                        let start = Date()
                        let reaped = session.cancelAndWait(timeout: 5)
                        say("[probe] process tree \(reaped ? "gone" : "STILL RUNNING") after \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
                    }
                }
                var text = ""
                do {
                    for try await event in session.send(prompt) {
                        switch event {
                        case .textDelta(let delta):
                            text += delta
                            FileHandle.standardOutput.write(Data(delta.utf8))
                        default:
                            if !text.isEmpty { say(""); text = "" }
                            say("[event] \(describe(event))")
                        }
                    }
                } catch {
                    if !text.isEmpty { say("") }
                    say("[failure] \(error)")
                    status.set(error as? ChatFailure == .cancelled ? 3 : 1)
                    if !isLast { break }
                }
                say("[probe] claude ran \(session.isolation.map(\.description) ?? "(never started)")")
            }
            done.signal()
        }
        done.wait()
        // The cancel task reports once the tree is gone; give it a moment to print.
        if cancelAfter != nil { session.cancelAndWait(timeout: 5); Thread.sleep(forTimeInterval: 0.2) }
        return status.value
    }

    /// `--chat-probe --store "prompt"`: one real turn through `ChatStore` with an in-memory model
    /// (nothing is saved: the kerb, keep list and history live in memory only), then prints the
    /// transcript blocks and puts any proposal on that in-memory kerb.
    static func storeProbe(_ prompt: String) -> Int32 {
        Task { @MainActor in
            let settings = AppSettings(persist: false)
            let model = BinManModel(persist: false, settings: settings)
            let chat = ChatStore(model: model, settings: settings)
            say("available=\(chat.isAvailable)")
            chat.send(prompt)
            say("isRunning=\(chat.isRunning) crab mood=\(model.mood)")
            while chat.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
            say("isRunning=\(chat.isRunning) crab mood=\(model.mood) speech=\"\(model.speech)\"")
            for message in chat.messages {
                say("[\(message.role)] streaming=\(message.isStreaming)")
                for block in message.blocks {
                    switch block {
                    case .text(let t): say("  text: \(t.text.replacingOccurrences(of: "\n", with: " ⏎ "))")
                    case .tool(let t): say("  tool \(t.name) [\(t.state)] \"\(t.summary)\"  detail: \(t.detail.replacingOccurrences(of: "\n", with: " "))")
                    case .proposal(let p): say("  proposal \"\(p.proposal.title)\" status=\(p.status) ticked=\(p.ticked.count) \(p.tickedBytes.bytesString)")
                    case .error(let e): say("  error \"\(e.friendly)\" raw=\(e.raw)")
                    }
                }
            }
            let proposals = chat.messages.flatMap(\.blocks).compactMap { if case .proposal(let p) = $0 { p } else { nil } }
            if let first = proposals.first {
                chat.putOnKerb(first.id)
                if case .proposal(let after)? = chat.messages.last?.blocks.first(where: { $0.id == "proposal-" + first.id }) {
                    say("after putOnKerb: status=\(after.status) notes=\(after.notes)")
                }
                for item in model.kerb.kerb.items {
                    say("in-memory kerb: \(item.path) bin=\(item.binID) origin=\(item.origin) \(item.bytes.bytesString)")
                }
                say("speech=\"\(model.speech)\"")
            }
            exit(0)
        }
        dispatchMain()
    }

    /// Unbuffered, so text deltas and event lines come out in the order they happened.
    static func say(_ line: String = "") {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    static func describe(_ event: ChatEvent) -> String {
        switch event {
        case .started(let id): return "started session=\(id)"
        case .textDelta(let t): return "text \(t)"
        case .toolStarted(let id, let name, let input): return "toolStarted \(name) id=\(id.suffix(8)) input=\(input.compactString)"
        case .toolFinished(let id, let summary, let isError, _): return "toolFinished id=\(id.suffix(8)) error=\(isError) \"\(summary)\""
        case .proposal(let p):
            let items = p.items.map { item in
                "    - \(item.path) [\(item.isAccepted ? "accepted" : "rejected: \(item.rejection ?? "")")] \(item.bytes.map { $0.bytesString } ?? "-") — \(item.reason)"
            }.joined(separator: "\n")
            return "proposal \"\(p.title)\" (\(p.confidence.rawValue)) \(p.accepted.count) accepted, \(p.rejected.count) rejected, \(p.acceptedBytes.bytesString)\n    summary: \(p.summary)\n\(items)"
        case .choices(let c): return "choices \"\(c.question)\" " + c.choices.map { "[\($0)]" }.joined(separator: " ")
        case .finished(let u): return "finished turns=\(u.turns) in=\(u.inputTokens) out=\(u.outputTokens) cacheRead=\(u.cacheReadTokens) cost=$\(String(format: "%.4f", u.costUSD)) \(u.durationMs)ms"
        }
    }

    private final class LockedStatus: @unchecked Sendable {
        private let lock = NSLock()
        private var code: Int32 = 0
        func set(_ c: Int32) { lock.lock(); if code == 0 { code = c }; lock.unlock() }
        var value: Int32 { lock.lock(); defer { lock.unlock() }; return code }
    }
}
