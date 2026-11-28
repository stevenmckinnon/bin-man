import BinManCore
import SwiftUI

/// Offscreen render of the kerb UI with made-up contents. Nothing here touches the disk except
/// the PNG it writes.
@MainActor
enum KerbRender {
    static func write(to url: URL) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func item(_ path: String, _ bytes: Int64, _ bin: String, _ source: String,
                  _ origin: KerbItem.Origin = .scan) -> KerbItem {
            KerbItem(path: home + "/" + path, bytes: bytes, binID: bin, sourceID: source, added: Date(), origin: origin)
        }
        let kerb = KerbStore(items: [
            item("Library/Caches/com.spotify.client", 2_400_000_000, "caches", "caches.library"),
            item("Library/Caches/Google", 610_000_000, "caches", "caches.library"),
            item("Library/Logs/DiagnosticReports", 42_000_000, "logs", "logs.library"),
            item("Library/Developer/Xcode/DerivedData/BinMan-abc", 1_100_000_000, "xcode", "xcode.deriveddata",
                 .proposal(title: "Old project rubble")),
            item("Projects/old-app/build", 730_000_000, CleanupCategory.droppedID, CleanupCategory.droppedSourceID, .dropped),
        ] + uninstallSample(home: home).kerb)
        let hauls = [
            Haul(date: Date().addingTimeInterval(-86_400 * 7), trigger: .binDay, items: [
                Haul.Item(originalPath: home + "/Library/Caches/x", bytes: 3_000_000_000, trashPath: nil, binID: "caches", restored: true),
            ]),
            Haul(date: Date().addingTimeInterval(-3_600), trigger: .manual, items: (0..<12).map {
                Haul.Item(originalPath: home + "/Library/Caches/i\($0)", bytes: 350_000_000, trashPath: "/x", binID: "caches")
            } + uninstallSample(home: home).haul),
        ]

        let fullApp = AppModel(persist: false)
        fullApp.settings.binDay.enabled = true
        let full = fullApp.model
        full.kerb.loadSample(kerb: kerb, hauls: hauls, restorable: [hauls[1].id])
        let emptyApp = AppModel(persist: false)
        let empty = emptyApp.model

        let sheet = VStack(alignment: .leading, spacing: 16) {
            KerbBar(confirm: .constant(false)).environment(full).environment(fullApp).frame(width: 900)
            KerbBar(confirm: .constant(false)).environment(empty).environment(emptyApp).frame(width: 900)
            HStack(alignment: .top, spacing: 16) {
                KerbReview().environment(full)
                HaulsList().environment(full)
            }
        }
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor))

        Snapshot.write(sheet, to: url)
    }

    /// An uninstall on the kerb, and one in a haul, for the renders.
    static func uninstallSample(home: String) -> (kerb: [KerbItem], haul: [Haul.Item]) {
        let group = "render-group"
        func tag(_ role: UninstallTag.Role, _ kind: LeftoverKind? = nil) -> UninstallTag {
            UninstallTag(group: group, app: "Figma", bundleID: "com.figma.Desktop", role: role,
                         approved: role == .app ? ApprovedApp(path: "/Applications/Figma.app", bundleID: "com.figma.Desktop", device: 1, inode: 1) : nil,
                         kind: kind)
        }
        let kerb = [
            KerbItem(path: "/Applications/Figma.app", bytes: 480_000_000, binID: KerbStore.uninstallBinID,
                     sourceID: KerbStore.uninstallAppSource, added: Date(), origin: .uninstall(tag(.app))),
            KerbItem(path: home + "/Library/Application Support/Figma", bytes: 1_200_000_000, binID: KerbStore.uninstallBinID,
                     sourceID: KerbStore.uninstallLeftoverSource, added: Date(), origin: .uninstall(tag(.leftover, .applicationSupport))),
            KerbItem(path: home + "/Library/Caches/com.figma.Desktop", bytes: 210_000_000, binID: KerbStore.uninstallBinID,
                     sourceID: KerbStore.uninstallLeftoverSource, added: Date(), origin: .uninstall(tag(.leftover, .caches))),
        ]
        let u = Haul.Uninstall(group: "render-haul", app: "Slack", bundleID: "com.tinyspeck.slackmacgap", role: .app,
                               leftBehind: [home + "/Library/Application Support/Slack"], leftBehindBytes: 1_400_000_000)
        let l = Haul.Uninstall(group: "render-haul", app: "Slack", bundleID: "com.tinyspeck.slackmacgap", role: .leftover)
        let haul = [
            Haul.Item(originalPath: "/Applications/Slack.app", bytes: 520_000_000, trashPath: "/x", binID: KerbStore.uninstallBinID, uninstall: u),
            Haul.Item(originalPath: home + "/Library/Caches/com.tinyspeck.slackmacgap", bytes: 300_000_000, trashPath: "/x",
                      binID: KerbStore.uninstallBinID, uninstall: l),
        ]
        return (kerb, haul)
    }

    /// Sample kerb contents, shared with the other renders.
    static func sampleKerb() -> (KerbStore, [Haul]) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func item(_ path: String, _ bytes: Int64, _ bin: String, _ source: String,
                  _ origin: KerbItem.Origin = .scan) -> KerbItem {
            KerbItem(path: home + "/" + path, bytes: bytes, binID: bin, sourceID: source, added: Date(), origin: origin)
        }
        let kerb = KerbStore(items: [
            item("Library/Caches/com.spotify.client", 2_400_000_000, "caches", "caches.library"),
            item("Library/Logs/DiagnosticReports", 42_000_000, "logs", "logs.library"),
            item("Projects/old-app/build", 730_000_000, CleanupCategory.droppedID, CleanupCategory.droppedSourceID, .dropped),
        ])
        let hauls = [
            Haul(date: Date().addingTimeInterval(-86_400 * 2), trigger: .binDay, items: [
                Haul.Item(originalPath: home + "/Library/Caches/x", bytes: 3_100_000_000, trashPath: "/x", binID: "caches"),
            ]),
        ]
        return (kerb, hauls)
    }
}

/// Draws a view offscreen into a PNG, AppKit controls and all (`ImageRenderer` leaves those out).
@MainActor
enum Snapshot {
    static func write(_ view: some View, to url: URL, appearance: NSAppearance.Name? = nil) {
        let host = NSHostingView(rootView: view)
        if let appearance { host.appearance = NSAppearance(named: appearance) }
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        // Lists only load their rows inside a window, so give it one off screen and let it settle.
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        if let appearance { window.appearance = NSAppearance(named: appearance) }
        window.contentView = host
        window.orderBack(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
