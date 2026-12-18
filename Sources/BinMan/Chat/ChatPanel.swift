import AppKit
import BinManCore
import SwiftUI

/// The chat pane: header, then the conversation (or the empty state, or how to set head office
/// up), then the composer.
struct ChatPanel: View {
    @Environment(ChatStore.self) private var chat
    @Environment(BinManModel.self) private var model
    @Environment(\.chatSnowOverride) private var snowOverride
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = ""
    /// Renders: start with this already typed.
    var initialDraft = ""
    @State private var focusToken = 0

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(focusComposer: { focusToken += 1 })
            Rectangle().fill(ChatTheme.hairline).frame(height: 1)
            if !chat.isAvailable {
                NotAvailableView()
            } else {
                Group {
                    if chat.messages.isEmpty {
                        ChatEmptyState(focusComposer: { focusToken += 1 })
                    } else {
                        TranscriptView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Only while there's nothing to read: flakes never drift behind a conversation.
                .background {
                    if snowing, chat.messages.isEmpty, !reduceMotion { Snowfall() }
                }
                Composer(draft: $draft, focusToken: $focusToken)
                    .snowCap(snowing, cornerRadius: ChatTheme.Radius.l)
                    .padding(.horizontal, ChatTheme.Space.l)
                    .padding(.top, ChatTheme.Space.xs)
                    .padding(.bottom, ChatTheme.Space.l)
            }
        }
        .background(ChatTheme.pane)
        .onChange(of: chat.revealCount) { focusToken += 1 }
        .onAppear {
            if draft.isEmpty { draft = initialDraft }
            focusToken += 1
        }
    }

    /// Christmas, with snow on the street: the same days, so the two always agree.
    private var snowing: Bool { snowOverride ?? model.almanac.snowLies }
}

struct ChatHeader: View {
    @Environment(ChatStore.self) private var chat
    @Environment(BinManModel.self) private var model
    @Environment(AppModel.self) private var app
    var focusComposer: () -> Void = {}

    var body: some View {
        @Bindable var chat = chat
        HStack(spacing: ChatTheme.Space.m) {
            CrabView(mood: chat.isRunning ? .thinking : model.mood == .worried ? .worried : .idle, still: !chat.isRunning, roomForProps: false)
                .frame(width: 30, height: 20)
                .contentShape(Rectangle())
                .onTapGesture { model.poke() }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Bin Man")
                    .font(ChatTheme.Typo.proseStrong)
                Text(Voice.chatStatus(running: chat.isRunning, available: chat.isAvailable))
                    .font(ChatTheme.Typo.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: ChatTheme.Space.s)
            ChatIconButton(systemImage: "square.and.pencil", label: "New chat") {
                chat.newChat()
                focusComposer()
            }
            .disabled(chat.messages.isEmpty && !chat.isRunning)
            .opacity(chat.messages.isEmpty && !chat.isRunning ? 0.4 : 1)
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Menu {
                Picker("Head office model", selection: $chat.headOfficeModel) {
                    ForEach(HeadOfficeModel.allCases, id: \.self) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Copy conversation") { copy(chat.transcriptText) }
                    .disabled(chat.messages.isEmpty)
                Button("New chat") { chat.newChat() }
                    .disabled(chat.messages.isEmpty)
                Divider()
                Button("Head office settings…") { app.showSettings(.headOffice) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(.secondary)
            .help("More")
            .accessibilityLabel("More options")
        }
        .padding(.leading, ChatTheme.gutter - 2)
        .padding(.trailing, ChatTheme.Space.m)
        .frame(height: 48)
    }
}

/// An empty conversation: the crab, a line in his voice, and questions to start with.
struct ChatEmptyState: View {
    @Environment(ChatStore.self) private var chat
    var focusComposer: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
        ScrollView {
            VStack(alignment: .leading, spacing: ChatTheme.Space.l) {
                // Still: the street's crab, right next to it, is the one that moves.
                CrabView(mood: .idle, still: true, roomForProps: false)
                    .frame(width: 48, height: 32)
                    .padding(.leading, -3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ChatTheme.Space.xs + 1) {
                    Text(Voice.chatEmptyTitle)
                        .font(.system(size: 15, weight: .semibold))
                    Text(Voice.chatEmptyBody)
                        .font(ChatTheme.Typo.secondary)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: ChatTheme.Space.s) {
                    ForEach(chat.suggestions) { suggestion in
                        SuggestionChip(title: suggestion.title) { chat.ask(suggestion) }
                    }
                }
                .padding(.top, ChatTheme.Space.xs)
            }
            .padding(.horizontal, ChatTheme.gutter + 4)
            .padding(.top, ChatTheme.Space.xxxl)
            .padding(.bottom, ChatTheme.Space.xl)
            // Sits just above the composer, where the eye already is.
            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .bottomLeading)
        }
        }
    }
}

struct SuggestionChip: View {
    let title: String
    var hint = "Asks the Bin Man"
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: ChatTheme.Space.s) {
                Text(title)
                    .font(ChatTheme.Typo.secondary)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, ChatTheme.Space.l - 1)
            .padding(.vertical, ChatTheme.Space.s)
            .background(hovering ? ChatTheme.hover : ChatTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(hovering ? ChatTheme.strongHairline : ChatTheme.hairline))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(hint)
    }
}

/// Head office isn't reachable: exactly what to do, in his voice, and a way to check again.
struct NotAvailableView: View {
    @Environment(ChatStore.self) private var chat
    @State private var checked = false

    static let installCommand = "curl -fsSL https://claude.ai/install.sh | bash"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ChatTheme.Space.l) {
                CrabView(mood: .worried, still: true, roomForProps: false)
                    .frame(width: 48, height: 32)
                    .padding(.leading, -3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ChatTheme.Space.xs + 1) {
                    Text(Voice.chatUnavailableTitle)
                        .font(.system(size: 15, weight: .semibold))
                    Text(Voice.chatUnavailableBody)
                        .font(ChatTheme.Typo.secondary)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let path = chat.turnedDownCLI {
                    Label("There's a claude command at \((path as NSString).abbreviatingWithTildeInPath), but it isn't signed by Anthropic, so Bin Man won't start it. Claude Code from npm may not be; the installer below is.",
                          systemImage: "exclamationmark.shield")
                        .font(ChatTheme.Typo.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("claude-not-signed")
                }
                VStack(alignment: .leading, spacing: ChatTheme.Space.l) {
                    step(1, "Install Claude Code. In Terminal:", command: Self.installCommand)
                    step(2, "Run it once and sign in with your Claude account:", command: "claude")
                    step(3, "Come back here and check again.", command: nil)
                }
                HStack(spacing: ChatTheme.Space.m) {
                    Button("Check again") {
                        chat.checkAvailability()
                        checked = true
                    }
                    .buttonStyle(.borderedProminent)
                    if checked, !chat.isAvailable {
                        Text(chat.turnedDownCLI == nil ? "Still can't find it." : "Still not one I can start.")
                            .font(ChatTheme.Typo.meta)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Everything else in Bin Man works without head office.")
                    .font(ChatTheme.Typo.meta)
                    .foregroundStyle(.tertiary)
                // The one question he can answer by himself: the weigh-in.
                SuggestionChip(title: "What's eating my disk?", hint: "Opens the weigh-in") {
                    AppModel.shared?.showWeighIn()
                }
            }
            .padding(.horizontal, ChatTheme.gutter + 4)
            .padding(.vertical, ChatTheme.Space.xxxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func step(_ n: Int, _ text: String, command: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ChatTheme.Space.m) {
            Text("\(n)")
                .font(ChatTheme.Typo.metaStrong.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .background(ChatTheme.sunken, in: Circle())
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 5 }
            VStack(alignment: .leading, spacing: ChatTheme.Space.s) {
                Text(text)
                    .font(ChatTheme.Typo.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let command {
                    ShellCommandRow(command: command)
                }
            }
        }
    }
}

/// A shell command with a copy button.
struct ShellCommandRow: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: ChatTheme.Space.s) {
            Text(command)
                .font(ChatTheme.Typo.monoMeta)
                .textSelection(.enabled)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: ChatTheme.Space.xs)
            ChatIconButton(systemImage: copied ? "checkmark" : "doc.on.doc", label: "Copy command") {
                copy(command)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
        }
        .padding(.leading, ChatTheme.Space.m + 2)
        .padding(.trailing, ChatTheme.Space.xs)
        .padding(.vertical, ChatTheme.Space.xs)
        .background(ChatTheme.sunken, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.m, style: .continuous))
    }
}

// MARK: - The split

/// The main window's content with the chat pane on the right: resizable by its edge, remembered
/// width, and never squeezing the street and the list below `ChatTheme.mainMin`.
struct ChatSplit<Main: View, Side: View>: View {
    @Binding var open: Bool
    @ViewBuilder var main: Main
    @ViewBuilder var side: Side
    @AppStorage("chat.paneWidth") private var storedWidth: Double = ChatTheme.paneDefault
    @State private var dragStart: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let available = geo.size.width
            let maxWidth = max(ChatTheme.paneMin, min(ChatTheme.paneMax, available - ChatTheme.mainMin))
            let width = min(max(storedWidth, ChatTheme.paneMin), maxWidth)
            HStack(spacing: 0) {
                main
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if open {
                    side
                        .frame(width: width)
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .leading) {
                            ResizeHandle()
                                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                    .onChanged { value in
                                        let start = dragStart ?? width
                                        dragStart = start
                                        storedWidth = min(max(start - value.translation.width, ChatTheme.paneMin), maxWidth)
                                    }
                                    .onEnded { _ in dragStart = nil })
                                .onTapGesture(count: 2) { storedWidth = ChatTheme.paneDefault }
                        }
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: open)
        }
    }
}

/// The pane's left edge: a hairline you can drag.
private struct ResizeHandle: View {
    @State private var hovering = false

    var body: some View {
        ZStack {
            Rectangle().fill(hovering ? Color.accentColor.opacity(0.5) : Color(nsColor: .separatorColor))
                .frame(width: hovering ? 2 : 1)
        }
        .frame(width: 9)
        .contentShape(Rectangle())
        .offset(x: -4.5)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .help("Drag to resize. Double-click for the usual width.")
        .accessibilityHidden(true)
    }
}
