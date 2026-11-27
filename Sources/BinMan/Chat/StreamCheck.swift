import AppKit
import BinManCore
import SwiftUI

/// `BinMan --stream-check`: a scripted turn (about 250 text deltas a second, faster than the CLI
/// sends them) played through `ChatStore` into an offscreen chat pane. Checks that streamed text is
/// applied at about 30 updates a second, that the transcript stays pinned to the bottom while it
/// grows, that scrolling up stops the following and shows the pill, and that the pill pins again.
/// No network, nothing saved.
@MainActor
enum StreamCheck {
    static func run() -> Int32 {
        let app = AppModel(persist: false)
        app.model.skipLaunch()
        let chat = ChatStore(model: app.model, settings: app.settings, live: false, transport: FakeHeadOffice.transport())
        let scroller = TranscriptScroller()
        let view = ChatPanel()
            .environment(app).environment(app.model).environment(app.settings).environment(chat)
            .environment(\.transcriptScroller, scroller)
            .frame(width: 400, height: 400)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 400, height: 400),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let start = Date()
        chat.send("What's eating my disk?")
        var worstWhilePinned: CGFloat = 0
        var samplesPinned = 0
        var phase = 0 // 0 following, 1 scrolled up, 2 jumped back
        var heldOffset: CGFloat?
        var heldStill = true
        var pillShown = false
        var pillWhileFollowing = false
        var unpinnedGrowth = false
        let expected = ChatSamples.fullMarkdown.count

        while chat.isRunning, Date().timeIntervalSince(start) < 40 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.016))
            host.layoutSubtreeIfNeeded()
            let answer = chat.messages.last
            let shown = answer?.plainText.count ?? 0
            guard let sv = scroller.attachedScrollView else { continue }
            let clip = sv.contentView
            let docHeight = sv.documentView?.frame.height ?? 0
            switch phase {
            case 0:
                if docHeight > clip.bounds.height + 40 {
                    worstWhilePinned = max(worstWhilePinned, scroller.distanceFromBottom)
                    samplesPinned += 1
                    if scroller.showsJump { pillWhileFollowing = true }
                }
                if shown > expected * 2 / 5, docHeight > clip.bounds.height + 350 {
                    // The user scrolls up by 300 points.
                    clip.scroll(to: NSPoint(x: 0, y: max(0, clip.bounds.origin.y - 300)))
                    sv.reflectScrolledClipView(clip)
                    heldOffset = clip.bounds.origin.y
                    phase = 1
                }
            case 1:
                if let held = heldOffset, abs(clip.bounds.origin.y - held) > 0.5 { heldStill = false }
                if scroller.showsJump { pillShown = true }
                if scroller.distanceFromBottom > 340 { unpinnedGrowth = true }
                if shown > expected * 4 / 5 {
                    scroller.jumpToLatest(animated: false)
                    phase = 2
                }
            default:
                if docHeight > clip.bounds.height {
                    worstWhilePinned = max(worstWhilePinned, scroller.distanceFromBottom)
                }
            }
        }
        // Let the end of the turn land.
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let finalDistance = scroller.distanceFromBottom
        let elapsed = Date().timeIntervalSince(start)
        let text = chat.messages.last?.plainText ?? ""
        let textOK = text.hasPrefix(ChatSamples.fullMarkdown) && text.hasSuffix("Tick what you agree with.")
        let streamSeconds = Double(ChatSamples.fullMarkdown.count) / 3.5 * 0.004
        let rate = Double(chat.textApplications) / max(streamSeconds, 0.001)
        let blocks = chat.messages.last?.blocks.map { b -> String in
            switch b { case .text: "text"; case .tool(let t): "tool:\(t.name)"; case .proposal: "proposal"; case .error: "error" }
        } ?? []

        func line(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
        line("turn: \(String(format: "%.1f", elapsed))s, blocks: \(blocks.joined(separator: ", "))")
        line("deltas received: \(chat.deltasReceived), text applications: \(chat.textApplications) (≈\(Int(rate))/s while streaming)")
        line("text complete and in order: \(textOK)")
        line("pinned: worst distance from bottom while following: \(Int(worstWhilePinned)) pt over \(samplesPinned) samples; pill while following: \(pillWhileFollowing)")
        line("scrolled up: view held still: \(heldStill), pill shown: \(pillShown), content kept growing below: \(unpinnedGrowth)")
        line("after jump: pinned \(scroller.isPinned), pill \(scroller.showsJump), final distance \(Int(finalDistance)) pt")
        let ok = textOK && worstWhilePinned <= 2 && !pillWhileFollowing && heldStill && pillShown && unpinnedGrowth
            && scroller.isPinned && !scroller.showsJump && finalDistance <= 2
            // Coalescing: fewer screen updates than deltas, and never more than the 30-a-second cap
            // (with a little slack). Measured against the clock, not as a fixed ratio, because a
            // slow machine spreads the same deltas over more time and so over more batches.
            && chat.textApplications < chat.deltasReceived
            && Double(chat.textApplications) <= elapsed * 32
        line(ok ? "PASS" : "FAIL")
        return ok ? 0 : 1
    }
}
