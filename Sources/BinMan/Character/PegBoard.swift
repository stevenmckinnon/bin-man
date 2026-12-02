import BinManCore
import SwiftUI

/// Lost property: a row of pegs under the shelf, each with something he can wear hanging on it.
/// Click one and it goes on him, there and then (he looks up at it); click it again and it comes
/// off. Whatever he's wearing stays on its peg, faded, so the board still says what's where. Locked ones are an empty peg with a hint, the
/// way locked trophies are. A box has an honesty box beside it (`HonestyBox`): a link and
/// "I have", nothing more, and never anywhere else in the app.
struct PegBoard: View {
    let won: [Trophy: TrophyAward]
    @Binding var picked: Kit?

    @Environment(BinManModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glancing = false
    @State private var glance: Task<Void, Never>?

    var body: some View {
        let almanac = model.almanac
        let onHead = model.hat
        let found = LostProperty.all.filter { if case .box = $0.source { false } else { true } }
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Voice.pegsTitle).font(.headline).help(Voice.pegsHint)
                Spacer()
                whateverHeLikes
            }
            HStack(alignment: .bottom, spacing: 8) {
                // Him, in whatever's on: the change is seen at once.
                CrabView(mood: .idle, glanceUp: glancing)
                    .environment(\.wornHat, onHead)
                    .frame(width: 78, height: 64)
                    .accessibilityLabel(onHead.map { "Bin Man the crab, wearing the \($0.name.lowercased())" } ?? "Bin Man the crab")
                // Three rows, so every rail hangs at the same height: a box's name above its
                // rail, the rails, then a box's honesty box below.
                Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 2) {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        ForEach(LostProperty.boxes) { box in
                            Text(box.name)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.7))
                                .lineLimit(1)
                                .padding(.leading, 4)
                                .help(box.line)
                        }
                    }
                    GridRow {
                        rail(found, almanac: almanac, onHead: onHead)
                        ForEach(LostProperty.boxes) { box in
                            rail(box.items, almanac: almanac, onHead: onHead)
                        }
                    }
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        ForEach(LostProperty.boxes) { box in
                            honestyBox(box)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(Color(hex: 0x3B2A20), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Voice.pegsTitle)
        .onDisappear { glance?.cancel() }
    }

    /// Back to what he'd pick: the Santa hat at Christmas, nothing otherwise.
    private var whateverHeLikes: some View {
        let chosen = model.wearing == .whateverHeLikes
        return Button {
            model.letHimChoose()
            lookUp()
        } label: {
            Label(Voice.whateverHeLikes, systemImage: chosen ? "checkmark.circle.fill" : "circle")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .help(Voice.whateverHeLikesHelp)
        .accessibilityValue(chosen ? "Chosen" : "")
        .accessibilityHint(Voice.whateverHeLikesHelp)
    }

    private func rail(_ kits: [Kit], almanac: Almanac, onHead: Kit?) -> some View {
        HStack(alignment: .top, spacing: 2) {
            ForEach(kits) { kit in
                peg(kit, available: LostProperty.isAvailable(kit, earned: { won[$0] != nil }, almanac: almanac), worn: kit == onHead)
            }
        }
        .background(alignment: .top) {
            // The rail the pegs are in.
            Rectangle().fill(Color(hex: 0x9A6A3A)).frame(height: 3).padding(.top, 3)
        }
    }

    private func peg(_ kit: Kit, available: Bool, worn: Bool) -> some View {
        let caption = worn ? Voice.onHisHead : available ? kit.name : kit.trophy == nil ? kit.name : "?"
        return Button {
            picked = kit
            guard available else { return }
            model.toggle(kit)
            if model.hat == kit { lookUp() }
        } label: {
            VStack(spacing: 2) {
                ZStack(alignment: .top) {
                    PegSprite(kit: kit, hanging: available, dim: !available)
                        .opacity(worn ? 0.4 : 1)
                        .frame(width: 48, height: 30)
                }
                .padding(.vertical, 2)
                .background(picked == kit ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 4))
                Text(caption)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(worn ? Color(hex: 0xF2C14E) : Color.white.opacity(available ? 0.85 : 0.4))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 54, height: 24, alignment: .top)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help(kit, available: available, worn: worn))
        .accessibilityLabel(kit.name)
        .accessibilityValue(value(kit, available: available, worn: worn))
        .accessibilityHint(available ? (worn ? "Takes it off him" : "Puts it on him") : "")
        .accessibilityAddTraits(worn ? .isSelected : [])
    }

    private func value(_ kit: Kit, available: Bool, worn: Bool) -> String {
        if worn { return "Wearing it." }
        if available { return "On the peg." }
        if let trophy = kit.trophy { return "Not found yet: \(trophy.hint)" }
        return "Back at Christmas."
    }

    private func help(_ kit: Kit, available: Bool, worn: Bool) -> String {
        if worn { return "\(kit.name): on his head. Click to take it off." }
        if available { return "\(kit.name): click to put it on him." }
        return value(kit, available: false, worn: false)
    }

    /// He looks up at what's just gone on, for a moment. Not with Reduce Motion.
    private func lookUp() {
        guard !reduceMotion, model.hat != nil else { return }
        glance?.cancel()
        glancing = true
        glance = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { glancing = false }
        }
    }

    /// The honesty box: a link that opens in the browser, and what you tell him afterwards.
    @ViewBuilder private func honestyBox(_ box: KitBox) -> some View {
        if let offer = HonestyBox.offer(for: box, paidUp: model.paidUp) {
            HStack(spacing: 6) {
                if offer.paidUp {
                    Text(offer.thanks)
                        .foregroundStyle(Color(hex: 0xF2C14E))
                } else {
                    // The board is dark in both appearances, so these say their own colours.
                    Link(destination: offer.url) {
                        Text(offer.button).underline().foregroundStyle(Color(hex: 0xF2C14E))
                    }
                    .accessibilityHint("Opens ko-fi.com in your browser.")
                    Button { model.markPaidUp(box) } label: {
                        Text("I have").foregroundStyle(Color.white.opacity(0.75))
                    }
                        .buttonStyle(.borderless)
                        .help("Tell him you put something in. He'll only ever know what you tell him, and it stays on this Mac.")
                }
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .help(offer.prompt)
            .padding(.leading, 4)
            .padding(.top, 3)
        }
    }
}

/// A peg, with the thing hanging off it (or not): drawn from the same pixels as on him.
struct PegSprite: View {
    let kit: Kit
    var hanging = true
    var dim = false

    var body: some View {
        Canvas { ctx, size in
            let crisp = FillStyle(antialiased: false)
            // The peg: a knob sticking out of the rail.
            let cx = (size.width / 2).rounded()
            ctx.fill(Path(CGRect(x: cx - 3, y: 1, width: 6, height: 5)), with: .color(Color(hex: 0xC08850)), style: crisp)
            ctx.fill(Path(CGRect(x: cx - 3, y: 5, width: 6, height: 1)), with: .color(Color(hex: 0x2A1D16)), style: crisp)
            guard hanging, let sprite = HatArt.sprite(kit.id, .tall) else { return }
            let cell = 5.0
            let width = Double(sprite.width) * cell
            let x0 = (cx - width / 2).rounded(), y0 = 7.0
            for (y, row) in sprite.rows.enumerated() {
                for (x, ch) in row.enumerated() {
                    let tone: PixelCrab.Tone? = ch == "~" ? .fur : PixelCrab.Tone.hat(ch)
                    guard let tone else { continue }
                    let colour = dim ? Color(red: 0.24, green: 0.22, blue: 0.24) : tone.color
                    ctx.fill(Path(CGRect(x: x0 + Double(x) * cell, y: y0 + Double(y) * cell, width: cell, height: cell)),
                             with: .color(colour), style: crisp)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Under the shelf, for a picked peg: what it is and his line about it, or how to find it.
struct KitDetail: View {
    let kit: Kit
    let won: [Trophy: TrophyAward]
    @Environment(BinManModel.self) private var model

    var body: some View {
        let available = LostProperty.isAvailable(kit, earned: { won[$0] != nil }, almanac: model.almanac)
        HStack(alignment: .top, spacing: 12) {
            PegSprite(kit: kit, dim: !available).frame(width: 48, height: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(available ? kit.name : "Not yet").font(.headline)
                    Spacer()
                    Text(source).font(.caption).foregroundStyle(.secondary)
                }
                if available {
                    Text("“\(kit.line)”").italic().fixedSize(horizontal: false, vertical: true)
                } else if let trophy = kit.trophy {
                    Text("Comes with the \(trophy.name.lowercased()). \(trophy.hint)").foregroundStyle(.secondary)
                } else {
                    Text("Back at Christmas.").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var source: String {
        switch kit.source {
        case .earned(let t): "With the \(t.name.lowercased())"
        case .seasonal: "Christmas only"
        case .box(let id): LostProperty.boxes.first { $0.id == id }?.name ?? ""
        }
    }
}
