import BinManCore
import SwiftUI

/// The trophy shelf: everything he's earned on wooden shelves, the rest as silhouettes with a
/// hint. Click one to hear his story about it. All from the haul history. Underneath, the
/// lost-property pegs: what he can wear.
struct ShelfView: View {
    @Environment(BinManModel.self) private var model
    @State private var picked: Trophy?
    @State private var pickedKit: Kit?
    @State private var summary: String?

    /// `pickedKit`: a peg already picked (renders).
    init(pickedKit: Kit? = nil) {
        _pickedKit = State(initialValue: pickedKit)
    }

    var body: some View {
        let awards = model.trophies
        let won = Dictionary(uniqueKeysWithValues: awards.map { ($0.trophy, $0) })
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CrabView(mood: awards.isEmpty ? .idle : .happy, still: true, roomForProps: false)
                    .frame(width: 36, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shelf").font(.headline)
                    Text(summary ?? "")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("\(awards.count) of \(Trophy.allCases.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(12)

            ShelfBoards(won: won, picked: $picked)
                .padding(.horizontal, 12)

            PegBoard(won: won, picked: $pickedKit)
                .padding(.horizontal, 12)
                .padding(.top, 10)

            Divider().padding(.top, 10)
            detail(won: won)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                .padding(12)
        }
        // Eight trophies a shelf, nine on the second (wide enough for all nine since the seventeenth).
        .frame(width: 650)
        .onAppear { summary = Voice.shelfSummary(won: awards.count, of: Trophy.allCases.count) }
        // One thing picked at a time, a trophy or a peg.
        .onChange(of: picked) { if picked != nil { pickedKit = nil } }
        .onChange(of: pickedKit) { if pickedKit != nil { picked = nil } }
        .environment(\.wornHat, model.hat)
    }

    @ViewBuilder private func detail(won: [Trophy: TrophyAward]) -> some View {
        if let kit = pickedKit {
            KitDetail(kit: kit, won: won)
        } else if let picked {
            HStack(alignment: .top, spacing: 12) {
                TrophyView(trophy: picked, locked: won[picked] == nil).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    if let award = won[picked] {
                        HStack(alignment: .firstTextBaseline) {
                            Text(picked.name).font(.headline)
                            Spacer()
                            Text(award.date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Before records began")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("“\(picked.story)”").italic().fixedSize(horizontal: false, vertical: true)
                        if let detail = award.detail {
                            Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    } else {
                        Text("Not yet").font(.headline)
                        Text(picked.hint).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            Text("Click a trophy for its story, or a peg to dress him. Locked ones say how to earn them.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// Two wooden shelves with the trophies standing on them.
private struct ShelfBoards: View {
    let won: [Trophy: TrophyAward]
    @Binding var picked: Trophy?

    var body: some View {
        let all = Trophy.allCases
        let rows = [Array(all.prefix(8)), Array(all.dropFirst(8))]
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(row) { trophy in
                            slot(trophy)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    Plank()
                }
            }
        }
        .background(Color(hex: 0x3B2A20), in: RoundedRectangle(cornerRadius: 3))
    }

    private func slot(_ trophy: Trophy) -> some View {
        let award = won[trophy]
        return Button {
            picked = trophy
        } label: {
            VStack(spacing: 3) {
                TrophyView(trophy: trophy, locked: award == nil)
                    .frame(width: 48, height: 48)
                    .padding(4)
                    .background(picked == trophy ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 4))
                Text(award == nil ? "?" : trophy.name)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(award == nil ? 0.4 : 0.85))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 62, height: 24, alignment: .top)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(award == nil ? trophy.hint : trophy.name)
        .accessibilityLabel(award == nil ? "Locked: \(trophy.hint)" : "\(trophy.name). \(trophy.story)")
    }
}

/// A plank, drawn in pixels: a lit top edge, grain, a shadow underneath.
private struct Plank: View {
    var body: some View {
        Canvas { ctx, size in
            let crisp = FillStyle(antialiased: false)
            func fill(_ y: Double, _ h: Double, _ hex: UInt32) {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: h)), with: .color(Color(hex: hex)), style: crisp)
            }
            fill(0, 3, 0xC08850)
            fill(3, 6, 0x9A6A3A)
            var x = 14.0
            while x < size.width { ctx.fill(Path(CGRect(x: x, y: 5, width: 18, height: 2)), with: .color(Color(hex: 0x8A5A2E)), style: crisp); x += 57 }
            fill(9, 3, 0x2A1D16)
        }
        .frame(height: 12)
    }
}

/// The moment a trophy's earned: it pops up over the street with a bit of sparkle.
struct TrophyToast: View {
    let award: TrophyAward
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: 1.0 / 8, paused: reduceMotion)) { timeline in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    TrophyView(trophy: award.trophy).frame(width: 40, height: 40)
                    Canvas { ctx, size in
                        let crisp = FillStyle(antialiased: false)
                        for (i, (x, y)) in [(2.0, 4.0), (36, 2), (40, 30), (0, 34)].enumerated() where (Int(t * 4) + i) % 3 != 0 {
                            ctx.fill(Path(CGRect(x: x, y: y, width: 3, height: 3)), with: .color(Color(hex: 0xFFD34D)), style: crisp)
                        }
                    }
                    .frame(width: 44, height: 44)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("New on the shelf").font(.caption).foregroundStyle(.secondary)
                Text(award.trophy.name).font(.headline)
                if LostProperty.kit(for: award.trophy) != nil {
                    Text(Voice.canWearIt).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(hex: 0xF2C14E).opacity(0.7), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        .accessibilityElement(children: .combine)
    }
}
