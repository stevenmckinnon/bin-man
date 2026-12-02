import AppKit
import BinManCore
import SwiftUI

/// Renders for lost property (only reached through `CharacterRender.handle`, which a released copy
/// doesn't compile in).
///
/// - `--render-lost-property out.png`: every hat on him, in the moods that use the rows above his
///   head and Bin Run's poses, full size and menu-bar size, on light and dark; and the two that
///   move (the duck a frame behind, the cone poked) frame by frame.
/// - `--render-pegs out.png`: the shelf with the peg board, light and dark, as someone who's earned
///   nothing, someone who's earned some and has the cone on, and Christmas left to him.
@MainActor
enum LostPropertyRender {
    static let moods: [CrabMood] = [.happy, .worried, .sheepish, .thinking, .onRadio, .clipboard, .whistling, .holdingUp, .poked]
    static let poses: [(PixelCrab.Pose, Int, String)] = [(.run, 0, "run"), (.run, 1, "run 2"), (.jump, 0, "jump"), (.fall, 0, "fall"),
                                                         (.duck, 0, "duck"), (.tumble, 0, "faceplant")]

    static func label(_ text: String, dark: Bool = true) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(dark ? Color.white : Color.black)
    }

    static func source(_ kit: Kit) -> String {
        switch kit.source {
        case .earned(let t): "earned with the \(t.name.lowercased()) trophy"
        case .seasonal: "by itself, at Christmas"
        case .box(let id): LostProperty.boxes.first { $0.id == id }?.name.lowercased() ?? id
        }
    }

    /// One card per hat: him big and in the menu bar, light and dark; every mood that uses the
    /// rows above his head; Bin Run's poses.
    static func card(_ kit: Kit) -> some View {
        func panel(dark: Bool) -> some View {
            let bg = dark ? Color(white: 0.12) : Color(white: 0.97)
            return VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom, spacing: 12) {
                    CrabView(mood: .idle, still: true).frame(width: 156, height: 120)
                    VStack(spacing: 6) {
                        Image(nsImage: CrabIcon.menuBar(wearing: kit))
                        label("menu bar", dark: dark).opacity(0.6)
                    }
                    VStack(spacing: 2) {
                        Image(nsImage: CrabIcon.menuBar(wearing: kit)).interpolation(.none).resizable().frame(width: 96, height: 64)
                        label("same, ×4", dark: dark).opacity(0.6)
                    }
                    ForEach([20.0, 30.0, 48.0], id: \.self) { w in
                        CrabView(mood: .idle, still: true, roomForProps: false).frame(width: w, height: w * 2 / 3)
                    }
                }
                HStack(spacing: 2) {
                    ForEach(Array(moods.enumerated()), id: \.offset) { _, mood in
                        VStack(spacing: 0) {
                            CrabView(mood: mood, still: true).frame(width: 78, height: 60)
                            label(String(describing: mood), dark: dark).opacity(0.6).font(.system(size: 9, design: .monospaced))
                        }
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bg)
        }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kit.name).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(.white)
                Text(source(kit)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.6))
                Text("“\(kit.line)”").font(.system(size: 11, design: .monospaced)).italic().foregroundStyle(.white.opacity(0.85))
            }
            .padding(8)
            panel(dark: false)
            panel(dark: true)
            HStack(spacing: 2) {
                ForEach(Array(poses.enumerated()), id: \.offset) { _, p in
                    VStack(spacing: 0) {
                        Canvas { ctx, _ in
                            var c = PixelCrab(t: 0.4, mood: .idle, frozen: true)
                            c.pose = p.0; c.runFrame = p.1; c.outlined = true
                            c.hat = PixelCrab.Hat(kit: kit.id, size: .tall)
                            c.draw(in: &ctx, cell: 3.5, origin: CGPoint(x: 6, y: 18))
                        }
                        .frame(width: 104, height: 80)
                        label(p.2).opacity(0.7)
                    }
                    .background(Color(hex: 0x4A4D56))
                }
            }
            .padding(8)
        }
        .environment(\.wornHat, kit)
        .frame(width: 720)
        .background(Color(white: 0.2))
    }

    static func sheet(to url: URL) {
        let kits = LostProperty.all
        let rows = stride(from: 0, to: kits.count, by: 2).map { Array(kits[$0..<min($0 + 2, kits.count)]) }
        let sheet = VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(row) { card($0) }
                }
            }
            menuBars
            moving
        }
        .padding(10).background(Color.black)
        Snapshot.write(sheet, to: url)
    }

    /// Every hat in the menu bar, side by side, real size and ×6, on a light and a dark bar.
    static var menuBars: some View {
        let kits: [Kit?] = [nil] + LostProperty.all.map { $0 }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach([false, true], id: \.self) { dark in
                HStack(alignment: .bottom, spacing: 14) {
                    label(dark ? "menu bar, dark" : "menu bar, light", dark: dark).frame(width: 104, alignment: .leading)
                    ForEach(Array(kits.enumerated()), id: \.offset) { _, kit in
                        VStack(spacing: 4) {
                            Image(nsImage: CrabIcon.menuBar(wearing: kit)).interpolation(.none).resizable().frame(width: 144, height: 96)
                            HStack(spacing: 6) {
                                Image(nsImage: CrabIcon.menuBar(wearing: kit))
                                label(kit?.name ?? "nothing", dark: dark)
                            }
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(dark ? Color(white: 0.16) : Color(white: 0.9))
            }
        }
    }

    /// The two that move: the duck a frame behind his bob, and the cone when he's poked.
    static var moving: some View {
        func strip(_ kit: Kit, _ mood: CrabMood, _ caption: String) -> some View {
            HStack(spacing: 4) {
                label(caption).frame(width: 104, alignment: .leading)
                ForEach(0..<10, id: \.self) { i in
                    Canvas { ctx, size in
                        var c = PixelCrab(t: 100 + Double(i) / 8 + 0.01, mood: mood, frozen: false)
                        c.hat = PixelCrab.Hat(kit: kit.id, size: .tall)
                        c.maxLift = 1
                        c.draw(in: &ctx, cell: 3.5, origin: CGPoint(x: 6, y: 18))
                    }
                    .frame(width: 96, height: 80)
                    .background(Color(white: 0.96))
                }
            }
        }
        return VStack(alignment: .leading, spacing: 2) {
            strip(LostProperty.duck, .happy, "duck, happy bob, 1/8 s apart")
            strip(LostProperty.duck, .idle, "duck, idle bob")
            strip(LostProperty.cone, .poked, "cone, poked")
        }
        .padding(.top, 8)
    }

    // MARK: The peg board

    static func pegs(to url: URL) {
        // Early December unless `--almanac` says otherwise (`--almanac 2027-01-06`: the hat's gone back).
        if AlmanacOverride.date == nil, AlmanacOverride.value == nil {
            AlmanacOverride.date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12))
        }
        let cal = Calendar.current
        func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 10))! }
        let home = AppPaths.realHome.path
        let gb: Int64 = 1_000_000_000
        func app(_ hauls: [Haul], wearing: Wearing?) -> AppModel {
            let made = AppModel(persist: false)
            made.model.kerb.loadSample(kerb: KerbStore(items: []), hauls: hauls, restorable: [])
            made.settings.character.wearing = wearing
            return made
        }
        func haul(_ sizes: [Int64], _ date: Date, bin: String = "caches") -> Haul {
            Haul(date: date, trigger: .manual, items: sizes.enumerated().map {
                Haul.Item(originalPath: "\(home)/Library/Caches/i\($0.offset)", bytes: $0.element, trashPath: nil, binID: bin)
            })
        }
        let some = [haul([6 * gb, 2 * gb], day(9, 10)), haul([3 * gb, 3 * gb], day(10, 1), bin: "xcode")]
        let fresh = app([], wearing: nil)
        let cone = app(some, wearing: .kit(LostProperty.cone.id))
        let all = app(some + [haul(Array(repeating: 20_000_000, count: 140), day(10, 8))], wearing: .whateverHeLikes)
        let christmas = fresh.model.almanac.isChristmas
        func panel(_ app: AppModel, _ caption: String, dark: Bool, picked: Kit? = nil) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                label(caption)
                ShelfView(pickedKit: picked).environment(app.model)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .environment(\.colorScheme, dark ? .dark : .light)
            }
        }
        func side(_ dark: Bool) -> some View {
            HStack(alignment: .top, spacing: 14) {
                panel(fresh, christmas ? "nothing earned, Christmas, never chosen: the Santa hat; the cone's peg picked"
                                  : "nothing earned, after Christmas, never chosen; the cone's peg picked", dark: dark,
                      picked: LostProperty.cone)
                panel(cone, "three wearable trophies earned, the cone on, the starfish's peg picked", dark: dark,
                      picked: LostProperty.starfish)
                panel(all, "all four earned, left to him", dark: dark)
            }
        }
        // Light above, dark below, in one picture: each half drawn in its own appearance, then stacked.
        let halves = [(false, NSAppearance.Name.aqua), (true, .darkAqua)].compactMap { dark, appearance -> NSImage? in
            let half = url.deletingLastPathComponent().appendingPathComponent(".pegs-\(dark ? "dark" : "light")-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: half) }
            Snapshot.write(side(dark).padding(14).background(Color(white: 0.3)), to: half, appearance: appearance)
            return NSImage(contentsOf: half)
        }
        Snapshot.write(VStack(spacing: 0) {
            ForEach(Array(halves.enumerated()), id: \.offset) { _, image in
                Image(nsImage: image).interpolation(.none).resizable().frame(width: image.size.width, height: image.size.height)
            }
        }, to: url)
    }
}
