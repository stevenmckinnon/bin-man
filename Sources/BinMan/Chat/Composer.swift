import AppKit
import BinManCore
import SwiftUI

/// Where the user types. Grows from one line to about eight, then scrolls. Return sends,
/// Shift-Return breaks the line, Esc stops a run (or lets go of focus), Up in an empty composer
/// brings back the last message. The send button becomes Stop while a run is going.
struct Composer: View {
    @Environment(ChatStore.self) private var chat
    @Binding var draft: String
    @Binding var focusToken: Int
    @State private var height: CGFloat = ComposerTextView.lineHeight
    @State private var focused = false
    @State private var mentions = MentionController()

    private var canSend: Bool {
        !chat.isRunning && chat.isAvailable && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: ChatTheme.Space.s) {
            ComposerField(text: $draft, height: $height, focused: $focused, focusToken: focusToken,
                          placeholder: Voice.composerPlaceholder(running: chat.isRunning, emptyConversation: chat.messages.isEmpty),
                          enabled: chat.isAvailable, mentions: mentions,
                          onSubmit: send, onEscape: escape, recall: { chat.lastUserText })
                .frame(height: height)
                .padding(.vertical, 1)
            sendButton
        }
        .padding(.leading, ChatTheme.Space.l)
        .padding(.trailing, ChatTheme.Space.s)
        .padding(.vertical, ChatTheme.Space.s + 1)
        .background(ChatTheme.surface, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ChatTheme.Radius.l, style: .continuous)
                .strokeBorder(focused ? Color.accentColor.opacity(0.55) : ChatTheme.strongHairline, lineWidth: focused ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
        .opacity(chat.isAvailable ? 1 : 0.6)
        .animation(.easeOut(duration: 0.12), value: focused)
        .contentShape(Rectangle())
        .onTapGesture { focusToken += 1 }
        // The `@` list floats just above, the composer's own width.
        .overlay(alignment: .top) {
            // A zero-height anchor on the top edge, with the list growing upwards from it.
            Color.clear.frame(height: 0).overlay(alignment: .bottom) {
                if mentions.isOpen {
                    MentionList(controller: mentions)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, ChatTheme.Space.s)
                        .transition(.opacity)
                }
            }
        }
        .onAppear { mentions.candidates = { [chat] in chat.mentionCandidates } }
    }

    @ViewBuilder private var sendButton: some View {
        if chat.isRunning {
            Button { chat.stop() } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.85), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Stop (Esc)")
            .accessibilityLabel("Stop")
        } else {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .background(canSend ? Color.accentColor : ChatTheme.sunken, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("Send (Return)")
            .accessibilityLabel("Send")
        }
    }

    private func send() {
        guard canSend else { return }
        let text = draft
        draft = ""
        chat.sendTyped(text)
    }

    private func escape() -> Bool {
        if chat.isRunning {
            chat.stop()
            return true
        }
        return false
    }
}

/// The text view itself, so Return/Shift-Return/Esc/Up can be handled exactly.
struct ComposerField: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var focused: Bool
    let focusToken: Int
    let placeholder: String
    let enabled: Bool
    let mentions: MentionController
    let onSubmit: () -> Void
    /// Returns true when it used the key (stopped a run); otherwise focus is let go.
    let onEscape: () -> Bool
    let recall: () -> String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.verticalScrollElasticity = .none
        let view = ComposerTextView()
        view.delegate = context.coordinator
        view.coordinator = context.coordinator
        view.autoresizingMask = [.width]
        scroll.documentView = view
        context.coordinator.view = view
        mentions.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? ComposerTextView else { return }
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            mentions.refresh()
        }
        view.placeholder = placeholder
        view.isEditable = enabled
        view.needsDisplay = true
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            // Not in a window yet (the pane is still appearing): take focus as soon as it is.
            if let window = view.window {
                DispatchQueue.main.async { window.makeFirstResponder(view) }
            } else {
                view.wantsFocus = true
            }
        }
        context.coordinator.measure()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerField
        weak var view: ComposerTextView?
        var lastFocusToken: Int

        init(_ parent: ComposerField) {
            self.parent = parent
            lastFocusToken = parent.focusToken
        }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            parent.text = view.string
            parent.mentions.refresh()
            measure()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            parent.mentions.refresh()
        }

        /// Backspace (or Delete) on any part of a mention takes the whole of it.
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard replacementString?.isEmpty == true, let whole = parent.mentions.wholeToken(around: range), whole != range else {
                return true
            }
            if textView.shouldChangeText(in: whole, replacementString: "") {
                textView.textStorage?.replaceCharacters(in: whole, with: "")
                textView.setSelectedRange(NSRange(location: whole.location, length: 0))
                textView.didChangeText()
            }
            return false
        }

        /// While the `@` list is open, the arrows, Return, Tab and Esc are its.
        private func mentionCommand(_ selector: Selector, in textView: NSTextView) -> Bool {
            let list = parent.mentions
            guard list.isOpen else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                list.move(-1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                list.move(1)
                return true
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                let flags = (textView as? ComposerTextView)?.lastKeyFlags ?? []
                guard !list.rows.isEmpty, !flags.contains(.shift), !flags.contains(.option) else { return false }
                list.accept()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                list.dismiss()
                return true
            default:
                return false
            }
        }

        func measure() {
            guard let view, let layout = view.layoutManager, let container = view.textContainer else { return }
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container).height
            let lines = ComposerTextView.lineHeight
            let h = min(max(lines, ceil(used)), lines * 8)
            if abs(parent.height - h) > 0.5 {
                DispatchQueue.main.async { [parent] in parent.height = h }
            }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if mentionCommand(selector, in: textView) { return true }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                // The key's own modifiers, recorded as it arrived (NSApp.currentEvent can be some other
                // event by now, after an input method has had it).
                let flags = (textView as? ComposerTextView)?.lastKeyFlags ?? NSApp.currentEvent?.modifierFlags ?? []
                if flags.contains(.shift) || flags.contains(.option) {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onSubmit()
                }
                return true
            case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            case #selector(NSResponder.insertTab(_:)):
                // Tab moves on, as in any other text box in a form; a chat message has no use for tabs.
                textView.window?.selectNextKeyView(nil)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                textView.window?.selectPreviousKeyView(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                if !parent.onEscape() { textView.window?.makeFirstResponder(nil) }
                return true
            case #selector(NSResponder.moveUp(_:)):
                if textView.string.isEmpty, let last = parent.recall() {
                    textView.string = last
                    parent.text = last
                    parent.mentions.refresh()
                    measure()
                    return true
                }
                return false
            default:
                return false
            }
        }

        func focusChanged(_ isFocused: Bool) {
            if parent.focused != isFocused {
                DispatchQueue.main.async { [parent] in parent.focused = isFocused }
            }
        }
    }
}

final class ComposerTextView: NSTextView {
    static let font = NSFont.systemFont(ofSize: ChatTheme.Size.prose)
    static var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) + 3 }

    var placeholder = "" { didSet { if placeholder != oldValue { needsDisplay = true } } }
    weak var coordinator: ComposerField.Coordinator?

    init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: Self.lineHeight), textContainer: container)
        font = Self.font
        textColor = .labelColor
        isRichText = false
        allowsUndo = true
        drawsBackground = false
        isVerticallyResizable = true
        isHorizontallyResizable = false
        textContainerInset = NSSize(width: 0, height: 1.5)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        defaultParagraphStyle = style
        typingAttributes = [.font: Self.font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        setAccessibilityLabel("Message the Bin Man")
    }

    required init?(coder: NSCoder) { nil }
    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
    }

    /// The modifiers of the key being handled, for Return vs Shift-Return.
    private(set) var lastKeyFlags: NSEvent.ModifierFlags = []
    /// Focus asked for before the view was in a window; taken as soon as it is.
    var wantsFocus = false

    override func keyDown(with event: NSEvent) {
        lastKeyFlags = event.modifierFlags
        super.keyDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus, let window {
            wantsFocus = false
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { coordinator?.focusChanged(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { coordinator?.focusChanged(false) }
        return ok
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.placeholderTextColor]
        NSAttributedString(string: placeholder, attributes: attrs)
            .draw(at: NSPoint(x: textContainerInset.width, y: textContainerInset.height))
    }

    override func accessibilityPlaceholderValue() -> String? { placeholder }
}
