import AppKit
import BinManCore
import SwiftUI

/// `BinMan --render-chat out.png`: the chat pane drawn offscreen from sample transcripts, in light
/// and dark, at the default and the narrowest pane width. Writes several sheets next to `out.png`
/// (`out-states-light.png`, …). Nothing is sent anywhere and nothing is saved.
@MainActor
enum ChatRender {
    static let width = ChatTheme.paneDefault
    static let narrow = ChatTheme.paneMin
    static let height: CGFloat = 640

    static func write(to url: URL) {
        let base = url.deletingPathExtension().path
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let look = NSAppearance(named: appearance)!
            func out(_ sheet: String) -> URL { URL(fileURLWithPath: "\(base)-\(sheet)-\(name).png") }

            snapshot(row([
                labelled("Empty, with suggestions from a scan", pane(scan: true) { _ in }),
                labelled("Working: nothing back yet", pane { $0.loadSample(ChatSamples.working, running: true) }),
                labelled("Tools running, no text yet", pane { $0.loadSample(ChatSamples.toolsRunning, running: true) }),
                labelled("Mid-stream, unfinished markdown", pane { $0.loadSample(ChatSamples.midStream, running: true) }),
            ]), appearance: look, to: out("states"))

            snapshot(row([
                labelled("Finished answer, every block (400 pt)", transcript(ChatSamples.fullAnswer, width: width)),
                labelled("Same at the narrowest pane (320 pt)", transcript(ChatSamples.fullAnswer, width: narrow)),
            ]), appearance: look, to: out("answer"))

            snapshot(row([
                labelled("Code chips at line ends (400 pt)", transcript(ChatSamples.chips, width: width)),
                labelled("Same at 360 pt", transcript(ChatSamples.chips, width: 360)),
                labelled("Same at 320 pt", transcript(ChatSamples.chips, width: narrow)),
            ]), appearance: look, to: out("chips"))

            snapshot(row([
                labelled("Activity collapsed", transcript(ChatSamples.activity, width: width)),
                labelled("Activity expanded, first row's result", transcript(ChatSamples.activity, width: width, expand: true)),
                labelled("Cards: proposed, on the kerb, collected, set aside", transcript(ChatSamples.cards, width: width)),
                labelled("Stopped, and an error with details", transcript(ChatSamples.errors, width: width)),
            ]), appearance: look, to: out("cards"))

            snapshot(row([
                labelled("He asks with buttons (400 pt)", transcript(ChatSamples.asking, width: width, choices: ChatSamples.offer())),
                labelled("Same at 320 pt", transcript(ChatSamples.asking, width: narrow, choices: ChatSamples.offer())),
                labelled("Still answering: buttons wait", transcript(ChatSamples.askingStillGoing, width: width, running: true,
                                                                  choices: ChatSamples.offer())),
                labelled("Longest labels stack (320 pt)", transcript(ChatSamples.askingLong, width: narrow, choices: ChatSamples.longOffer)),
                labelled("Answered: buttons gone, question's row back", transcript(ChatSamples.answered, width: width)),
            ]), appearance: look, to: out("choices"))

            snapshot(row([
                labelled("Not set up", pane(available: false) { _ in }),
                labelled("Long conversation (pinned to bottom)", pane { $0.loadSample(ChatSamples.long) }),
                labelled("Long conversation at 320 pt", pane(width: narrow) { $0.loadSample(ChatSamples.long) }),
                labelled("Cards at 320 pt", transcript(Array(ChatSamples.cards.prefix(4)), width: narrow)),
            ]), appearance: look, to: out("misc"))

            snapshot(row([
                labelled("Christmas: empty, snow falling", pane(scan: true, snow: true) { _ in }),
                labelled("Christmas: a conversation, cap only", pane(snow: true) { $0.loadSample(ChatSamples.long) }),
                labelled("Christmas at 320 pt", pane(width: narrow, scan: true, snow: true) { _ in }),
                labelled("Christmas, with the @ list open", pane(scan: true, kerb: true, draft: "@ca", snow: true) { _ in }),
                labelled("Any other day", pane(scan: true, snow: false) { _ in }),
            ]), appearance: look, to: out("christmas"))

            snapshot(row([
                labelled("@ typed: the kerb, then bins", pane(scan: true, kerb: true, draft: "@") { _ in }),
                labelled("@ca: matching bins", pane(scan: true, kerb: true, draft: "what's safe in @ca") { _ in }),
                labelled("Picked: tokens in the composer", pane(scan: true, kerb: true,
                                                                draft: "Is anything in @App caches or @Old downloads worth keeping?") { _ in }),
                labelled("Sent: tokens in the message", pane(scan: true) { $0.loadSample(ChatSamples.mentioned) }),
                labelled("No scan yet", pane(draft: "@") { _ in }),
            ]), appearance: look, to: out("mentions"))

            snapshot(window(width: 940, height: 660), appearance: look, to: out("window-940"))
            snapshot(window(width: 1180, height: 760), appearance: look, to: out("window-1180"))
        }
    }

    // MARK: Pieces

    static func app(scan: Bool = false) -> AppModel {
        let app = AppModel(persist: false)
        app.model.skipLaunch()
        if scan { app.model.results = sampleResults() }
        return app
    }

    /// `snow` defaults to off, so the other sheets look the same whatever day they're rendered on.
    static func pane(width: CGFloat = ChatTheme.paneDefault, scan: Bool = false, available: Bool = true, kerb: Bool = false,
                     draft: String = "", snow: Bool = false, _ setUp: (ChatStore) -> Void) -> some View {
        let app = app(scan: scan)
        if kerb { ChatSamples.setUpKerb(app.model.kerb) }
        app.chat.loadSample([], available: available)
        setUp(app.chat)
        return ChatPanel(initialDraft: draft)
            .environment(\.chatSnowOverride, snow)
            .environment(app).environment(app.model).environment(app.settings).environment(app.chat).environment(app.memory)
            .frame(width: width, height: height)
    }

    static func transcript(_ messages: [ChatStore.Message], width: CGFloat, expand: Bool = false, running: Bool = false,
                           choices: ChoiceOffer? = nil) -> some View {
        let app = app()
        ChatSamples.setUpKerb(app.model.kerb)
        app.chat.loadSample(messages, running: running, choices: choices)
        return TranscriptStack(messages: messages)
            .environment(\.chatExpandActivity, expand)
            .environment(app).environment(app.model).environment(app.settings).environment(app.chat).environment(app.memory)
            .frame(width: width)
            .background(ChatTheme.pane)
    }

    static func window(width: CGFloat, height: CGFloat) -> some View {
        let app = app(scan: true)
        app.model.selectedCategoryID = "caches"
        app.chat.loadSample(ChatSamples.fullAnswer)
        return ContentView()
            .environment(\.chatSnowOverride, false)
            .environment(app).environment(app.model).environment(app.settings).environment(app.chat).environment(app.memory).environment(app.survey)
            .frame(width: width, height: height)
    }

    static func labelled(_ title: String, _ view: some View) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            view
                .overlay(Rectangle().strokeBorder(Color.gray.opacity(0.35)))
        })
    }

    static func row(_ views: [AnyView]) -> some View {
        HStack(alignment: .top, spacing: 20) {
            ForEach(views.indices, id: \.self) { views[$0] }
        }
        .padding(20)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    static func sampleResults() -> [ScanResult] {
        let home = AppPaths.realHome
        let sizes: [String: [Int64]] = [
            "caches": [2_400_000_000, 610_000_000, 380_000_000, 220_000_000, 90_000_000],
            "logs": [180_000_000, 42_000_000],
            "xcode": [4_100_000_000, 1_900_000_000],
            "packages": [1_200_000_000],
            "downloads": [1_100_000_000, 640_000_000, 150_000_000],
            "bigfiles": [3_800_000_000],
            "backups": [],
            "trash": [320_000_000],
        ]
        let names = ["com.spotify.client", "Google", "com.apple.Safari", "Homebrew", "pip", "Old thing", "Another"]
        return CleanupCategory.all.map { category in
            let source = category.sources.first
            let items = (sizes[category.id] ?? []).enumerated().map { i, bytes in
                ScanItem(url: (source?.root ?? home).appendingPathComponent(names[i % names.count]), bytes: bytes,
                         modified: Date().addingTimeInterval(-Double(i + 3) * 86_400 * 9), sourceID: source?.id ?? "")
            }
            return ScanResult(category: category, items: items)
        }
    }

    // MARK: Drawing

    /// Draws a view offscreen with the given appearance, AppKit views and all.
    static func snapshot(_ view: some View, appearance: NSAppearance, to url: URL) {
        let host = NSHostingView(rootView: view)
        host.appearance = appearance
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        window.orderBack(nil)
        // Let text views measure, scroll views settle at the bottom and lists load their rows.
        for _ in 0..<4 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
        }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        appearance.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}

