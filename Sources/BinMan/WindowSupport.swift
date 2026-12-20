import AppKit
import BinManCore
import SwiftUI

/// The same question wherever "Collect now" is pressed (window or menu bar).
enum CollectConfirmation {
    static func title(_ kerb: KerbStore) -> String {
        "Collect \(kerb.count) item\(kerb.count == 1 ? "" : "s") (\(kerb.totalBytes.bytesString))?"
    }
    static let message = "Everything on the kerb goes to the Trash. You can put it back from Hauls until the Trash is emptied."
    static let confirm = "Move to Trash"
}

/// Hands the hosting `NSWindow` to `onWindow` once the view is in one.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Probe(onWindow: onWindow) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        let onWindow: (NSWindow) -> Void
        init(onWindow: @escaping (NSWindow) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow(window) }
        }
    }
}

/// Lends SwiftUI's `openWindow` and `openSettings` to `AppModel`, so notifications and AppKit
/// callbacks can bring the window or Settings forward. Put it in any view that's around.
struct ActionBridge: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                let openWindow = openWindow, openSettings = openSettings
                app.openMainWindowAction = { openWindow(id: "main") }
                app.openSettingsAction = { openSettings() }
                app.openWhatsNewAction = { openWindow(id: "whatsNew") }
            }
            .accessibilityHidden(true)
    }
}
