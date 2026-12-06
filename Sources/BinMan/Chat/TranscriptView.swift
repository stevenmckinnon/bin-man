import AppKit
import BinManCore
import SwiftUI

/// The conversation, newest at the bottom. Follows new text down while the user is at the
/// bottom; once they scroll up it stays put and a "Jump to latest" pill appears.
struct TranscriptView: View {
    @Environment(ChatStore.self) private var chat
    @State private var ownScroller = TranscriptScroller()
    /// `--stream-check` watches the scroller from outside.
    @Environment(\.transcriptScroller) private var injected
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scroller: TranscriptScroller { injected ?? ownScroller }

    var body: some View {
        let messages = chat.messages
        ScrollView(.vertical) {
            TranscriptStack(messages: messages)
                .background(ScrollViewFinder { scroller.attach($0) })
        }
        .scrollIndicators(.automatic)
        // Whatever has scrolled up fades out under the header, so a half-scrolled card reads
        // as scrolled, not cut off. The stack's top padding keeps the first message clear of it.
        .overlay(alignment: .top) {
            LinearGradient(colors: [ChatTheme.pane, ChatTheme.pane.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: ChatTheme.Space.l)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            if scroller.showsJump {
                JumpPill(unseen: scroller.hasUnseen) { scroller.jumpToLatest(animated: !reduceMotion) }
                    .padding(.bottom, ChatTheme.Space.m)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(ChatTheme.motion(reduceMotion, duration: 0.18), value: scroller.showsJump)
        .onChange(of: messages.count) { old, new in
            // A message the user just sent: back to the bottom, whatever they were reading.
            if new > old, messages.contains(where: { $0.role == .user }), messages.suffix(new - old).contains(where: { $0.role == .user }) {
                scroller.jumpToLatest(animated: false)
            }
        }
        .onChange(of: chat.revealCount) { scroller.jumpToLatest(animated: false) }
    }
}

/// The messages themselves, top to bottom.
struct TranscriptStack: View {
    let messages: [ChatStore.Message]

    var body: some View {
        let latestAnswer = messages.last(where: { $0.role == .binMan })?.id
        VStack(alignment: .leading, spacing: ChatTheme.turnGap) {
            ForEach(messages) { message in
                MessageRow(message: message, isLatestAnswer: message.id == latestAnswer)
            }
        }
        .padding(.horizontal, ChatTheme.gutter)
        .padding(.top, ChatTheme.Space.xl)
        .padding(.bottom, ChatTheme.Space.xxxl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension EnvironmentValues {
    @Entry var transcriptScroller: TranscriptScroller? = nil
    /// Renders: tool clusters start open, with their first row's details showing.
    @Entry var chatExpandActivity = false
}

struct JumpPill: View {
    let unseen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                Text("Jump to latest")
                    .font(ChatTheme.Typo.metaStrong)
                if unseen {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, ChatTheme.Space.m + 2)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(ChatTheme.strongHairline))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .foregroundStyle(hovering ? .primary : .secondary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(.downArrow, modifiers: [.command])
        .help("Jump to the newest message (⌘↓)")
        .accessibilityLabel("Jump to latest")
    }
}

/// Watches the transcript's `NSScrollView`: tells the user's own scrolling apart from ours,
/// keeps the bottom in view while pinned, and drives the pill.
@MainActor
@Observable
final class TranscriptScroller {
    private(set) var showsJump = false
    private(set) var hasUnseen = false

    @ObservationIgnored private var pin = ScrollPin()
    @ObservationIgnored private weak var scrollView: NSScrollView?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var scrollingOurselves = false
    @ObservationIgnored private var ignoreUntil = Date.distantPast

    var attachedScrollView: NSScrollView? { scrollView }
    var isPinned: Bool { pin.isPinned }

    /// The transcript on screen, for `--ui-smoke`.
    @ObservationIgnored static weak var current: TranscriptScroller?

    func attach(_ scrollView: NSScrollView) {
        Self.current = self
        guard scrollView !== self.scrollView else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        self.scrollView = scrollView
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.boundsChanged() }
        })
        if let document = scrollView.documentView {
            document.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.contentChanged() }
            })
        }
        // Live scrolling (trackpad, wheel, scroller) is always the user.
        observers.append(NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scrollView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ignoreUntil = .distantPast }
        })
        scrollToBottom()
    }

    var distanceFromBottom: CGFloat {
        guard let scrollView, let document = scrollView.documentView else { return 0 }
        let visible = scrollView.contentView.bounds
        if document.isFlipped {
            return max(0, document.frame.height - visible.maxY)
        }
        return max(0, visible.minY)
    }

    private func boundsChanged() {
        guard !scrollingOurselves, Date() >= ignoreUntil else { return }
        pin.userScrolled(distanceFromBottom: distanceFromBottom)
        publish()
    }

    private func contentChanged() {
        if pin.contentChanged() { scrollToBottom() }
        publish()
    }

    func jumpToLatest(animated: Bool) {
        pin.pin()
        publish()
        scrollToBottom(animated: animated)
    }

    private func scrollToBottom(animated: Bool = false) {
        guard let scrollView, let document = scrollView.documentView else { return }
        scrollView.layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        let y = document.isFlipped ? max(0, document.frame.height - clip.bounds.height) : 0
        let target = NSPoint(x: clip.bounds.origin.x, y: y)
        guard target != clip.bounds.origin else { return }
        let onScreen = scrollView.window?.occlusionState.contains(.visible) ?? false
        if animated, onScreen {
            // Our own animation moves the bounds for a while; none of that is the user.
            ignoreUntil = Date().addingTimeInterval(0.35)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(target)
            } completionHandler: { [weak self] in
                // The animation doesn't always land (or run at all, in a window that isn't on
                // screen); make sure it ends at the bottom.
                MainActor.assumeIsolated {
                    guard let self, let scrollView = self.scrollView, let document = scrollView.documentView else { return }
                    let clip = scrollView.contentView
                    let y = document.isFlipped ? max(0, document.frame.height - clip.bounds.height) : 0
                    self.scrollingOurselves = true
                    clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
                    scrollView.reflectScrolledClipView(clip)
                    self.scrollingOurselves = false
                }
            }
            scrollView.reflectScrolledClipView(clip)
            // And if the animation never finishes (the window went behind another), land anyway.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.pin.isPinned else { return }
                self.scrollToBottom(animated: false)
            }
        } else {
            scrollingOurselves = true
            clip.scroll(to: target)
            scrollView.reflectScrolledClipView(clip)
            scrollingOurselves = false
        }
    }

    private func publish() {
        if showsJump != pin.showsJumpButton { showsJump = pin.showsJumpButton }
        if hasUnseen != pin.hasUnseen { hasUnseen = pin.hasUnseen }
    }
}

/// Hands over the `NSScrollView` a SwiftUI `ScrollView` is drawn with.
struct ScrollViewFinder: NSViewRepresentable {
    let found: (NSScrollView) -> Void

    func makeNSView(context: Context) -> NSView { Probe(found: found) }
    func updateNSView(_ nsView: NSView, context: Context) {
        if let scrollView = nsView.enclosingScrollView { found(scrollView) }
    }

    private final class Probe: NSView {
        let found: (NSScrollView) -> Void
        init(found: @escaping (NSScrollView) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let scrollView = enclosingScrollView {
                DispatchQueue.main.async { [found] in found(scrollView) }
            }
        }
    }
}
