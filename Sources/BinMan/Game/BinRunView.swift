import AppKit
import BinManCore
import SwiftUI

/// Bin Run over the street: the game's own canvas (60 frames a second while playing, none while
/// paused or over), a view that takes the keyboard and the clicks, and the pause and game-over cards.
struct BinRunView: View {
    let game: BinRunController

    var body: some View {
        let phase = game.phase
        ZStack {
            PixelCanvas(draw: { surface, size, _ in
                game.draw(on: surface, size: size)
            }, interval: { _ in game.frameInterval }, made: { [weak game] view in
                game?.wakeCanvas = { [weak view] in view?.wake() }
            })
            .background(BinRunKeys(game: game))
            .accessibilityElement()
            .accessibilityLabel("Bin Run")
            .accessibilityValue(accessibilityValue(phase))
            .accessibilityAddTraits(.isImage)

            switch phase {
            case .paused:
                BinRunCard(title: "Paused", line: "Having a breather.", detail: nil, trophy: nil,
                           primary: ("Carry on", "Space"), secondary: ("Back to work", "Esc"),
                           onPrimary: { game.resume() }, onSecondary: { game.leave() })
            case .over(let summary):
                BinRunCard(title: summary.verdict == .newBest ? "New best!" : "Ouch",
                           line: summary.line,
                           detail: "Hauled \(BinRun.scoreLabel(summary.score))   Best \(BinRun.scoreLabel(summary.best))",
                           trophy: summary.trophy,
                           primary: ("Again", "Space"), secondary: ("Back to work", "Esc"),
                           onPrimary: { game.again() }, onSecondary: { game.leave() })
            default:
                EmptyView()
            }
        }
    }

    private func accessibilityValue(_ phase: BinRunController.Phase) -> String {
        switch phase {
        case .paused: "Paused. Space to carry on, Escape to go back to work."
        case .over(let s): "\(s.line) Hauled \(BinRun.scoreLabel(s.score)), best \(BinRun.scoreLabel(s.best)). Space for again, Escape to go back to work."
        default: "Space or up to jump, down to duck, P to pause, Escape to stop."
        }
    }
}

/// The card in the game's own style: cream paper, an ink outline with nipped corners, monospaced.
struct BinRunCard: View {
    let title: String
    let line: String
    let detail: String?
    let trophy: Trophy?
    let primary: (label: String, key: String)
    let secondary: (label: String, key: String)
    let onPrimary: () -> Void
    let onSecondary: () -> Void

    static let ink = Color(hex: 0x24252B)

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
            Text(line)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
            }
            if let trophy {
                HStack(spacing: 6) {
                    TrophyView(trophy: trophy).frame(width: 24, height: 24)
                    Text("New on the shelf: \(trophy.name)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 10) {
                button(primary, action: onPrimary)
                button(secondary, action: onSecondary)
            }
            .padding(.top, 2)
        }
        .foregroundStyle(Self.ink)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: 380)
        .background(PixelPanel(border: 2, paper: Color(hex: 0xFFF8E7), ink: Self.ink))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func button(_ b: (label: String, key: String), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(b.key)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(hex: 0xFFF8E7))
                    .padding(.horizontal, 3)
                    .frame(height: 13)
                    .background(Self.ink)
                    .accessibilityHidden(true)
                Text(b.label)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Self.ink)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
        }
        .buttonStyle(PixelReplyStyle(border: 1.5))
        .frame(height: 22)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(b.label)
        .accessibilityHint("Press \(b.key)")
    }
}

// MARK: - Keys and clicks

/// Takes the keyboard while the game is up (Space/Up jump, Down ducks, P pauses, Esc pauses then
/// leaves) and clicks (a click jumps; holding it jumps higher). Pauses when the window stops being
/// the key window.
struct BinRunKeys: NSViewRepresentable {
    let game: BinRunController

    func makeNSView(context: Context) -> BinRunKeyView {
        let view = BinRunKeyView()
        view.game = game
        return view
    }

    func updateNSView(_ view: BinRunKeyView, context: Context) {
        view.game = game
        if game.phase == .playing || game.phase == .paused { view.takeFocus() }
    }
}

final class BinRunKeyView: NSView {
    weak var game: BinRunController?
    private var observers: [NSObjectProtocol] = []

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func takeFocus() {
        guard let window, window.firstResponder !== self else { return }
        window.makeFirstResponder(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else { return }
        // Looking away pauses: another window, another app, the window minimised or covered up.
        observers = [NSWindow.didResignKeyNotification, NSWindow.didMiniaturizeNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.game?.pause() }
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                                object: window, queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let window, !window.occlusionState.contains(.visible) else { return }
                self?.game?.pause()
            }
        })
        DispatchQueue.main.async { [weak self] in self?.takeFocus() }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func key(for event: NSEvent) -> BinRunController.Key? {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return nil }
        if let key = BinRunController.Key(rawValue: Int(event.keyCode)) { return key }
        if event.charactersIgnoringModifiers?.lowercased() == "p" { return .p }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        if let key = key(for: event), game?.keyDown(key, repeat: event.isARepeat) == true { return }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if let key = key(for: event) { game?.keyUp(key) } else { super.keyUp(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        takeFocus()
        game?.keyDown(.mouse)
    }

    override func mouseUp(with event: NSEvent) {
        game?.keyUp(.mouse)
    }
}
