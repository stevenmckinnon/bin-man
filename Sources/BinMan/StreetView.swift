import BinManCore
import SwiftUI

/// The Bin Man's street: one wheelie bin per cleanup spot, filled according to how much is in it.
/// Click a bin and he scuttles over, stands beside it and holds it while you look inside. The sky
/// follows the real time of day, the street follows the season, and now and then something passes
/// by. The lorry does a proper round when the kerb is collected.
///
/// It stays cheap: frames come quickly only while something is moving (a walk, the lorry, a line
/// being typed), slowly otherwise, and not at all when the window can't be seen. Reduce Motion
/// freezes it and turns the passers-by off.
struct StreetView: View {
    @Environment(BinManModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var walk = Walk()
    @State private var speechAt = Date()
    @State private var dropTargeted = false
    @State private var keys = StreetKeyTarget()

    static let sceneHeight: Double = 236
    static let labelHeight: Double = 38

    var body: some View {
        GeometryReader { geo in
            let categories = model.bins
            let layout = StreetLayout(width: geo.size.width, binCount: categories.count)
            // Replies: the bubble keeps room for them from the moment the line starts, and holds still
            // over where he's going while they're up, so the buttons beside it never drift.
            let plan = model.offersReplies ? model.replyPlan : []
            let gameUp = model.game.isUp
            let replies = model.offersReplies && model.find == nil && !gameUp ? model.replies : []
            let anchor = plan.isEmpty ? nil : Int(walk.to.rounded())

            // Read here, so a still street (Reduce Motion) redraws at midnight too.
            let _ = model.almanac
            // What's on his head, settled once here rather than every frame.
            let wearing = model.wearingNow

            VStack(spacing: 0) {
                // Drawn by a plain view on its own clock: a SwiftUI redraw here would make the
                // whole window lay out again, every frame.
                let frames = frameInterval(layout: layout)
                PixelCanvas(draw: { surface, _, now in
                    makeScene(layout: layout, categories: categories, now: now, wearing: wearing).draw(on: surface, speech: false)
                }, interval: frames.street)
                .background(StreetKeys(target: keys) { key in
                    switch key {
                    case .space:
                        return model.spaceOnStreet()
                    case .secret:
                        model.startGame(.typed)
                        return true
                    case .reply, .escape:
                        guard !model.replies.isEmpty else { return false }
                        if case .reply(let index) = key { model.pickReply(at: index) } else { model.dismissReplies() }
                        return true
                    }
                })
                .overlay {
                    // The speech bubble at full resolution, on its own layer: it only redraws while
                    // a line is typing or he's on the move.
                    PixelCanvas(draw: { surface, _, now in
                        makeScene(layout: layout, categories: categories, now: now, replies: plan, anchor: anchor).drawSpeech(surface)
                    }, interval: frames.bubble)
                }
                .frame(height: Self.sceneHeight)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    handleTap(at: tap.location, layout: layout, categories: categories)
                })
                // One element for the whole picture: what it is, and what he's saying. The bins
                // themselves are operated through the labels underneath.
                .accessibilityElement()
                .accessibilityLabel("The Bin Man's street")
                .accessibilityValue(model.speech)
                .accessibilityAddTraits(.isImage)
                .accessibilityAction(named: "Poke the Bin Man") { model.poke() }
                .accessibilityActions {
                    if let parcel = model.parcel, parcel.arrived != nil, parcel.opened == nil {
                        Button("Open the parcel: version \(parcel.version) is out") { model.openParcel() }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if !replies.isEmpty {
                        let speech = SpeechLayout(layout: layout, anchorX: anchor ?? Int(walk.to.rounded()),
                                                  speech: model.speech, replies: plan)
                        ReplyColumn(replies: replies, frames: speech.replies, cell: layout.cell) { model.pick($0) }
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: replies)
                // Bin Run, over the street. The street below stops drawing while it's up.
                .overlay {
                    if gameUp { BinRunView(game: model.game) }
                }

                labels(layout: layout, categories: categories)
                    .disabled(gameUp)
                    .opacity(gameUp ? 0.4 : 1)
            }
            .onAppear {
                let x = target(layout: layout, categories: categories)
                walk = Walk(from: x, to: x, start: .now, patrol: false)
            }
            .onChange(of: model.selectedCategoryID) { retarget(layout, categories) }
            .onChange(of: model.isScanning) { retarget(layout, categories) }
            .onChange(of: geo.size.width) { retarget(layout, categories) }
            .onChange(of: model.speech) { speechAt = .now }
            .onChange(of: model.bins.count) { retarget(layout, categories) }
            .onChange(of: model.replies) { if !model.replies.isEmpty { keys.focus() } }
            // Back from the game: the street has the keyboard again.
            .onChange(of: model.game.isUp) { if !model.game.isUp { keys.focus() } }
        }
        .frame(height: Self.sceneHeight + Self.labelHeight)
        .overlay {
            if dropTargeted && !model.game.isUp {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    .padding(3)
                    .allowsHitTesting(false)
            }
        }
        // Drag files or folders from Finder onto the street to put them on the kerb.
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            // Nothing goes on the kerb mid-game.
            guard !model.game.isUp else { return false }
            FileDrop.load(providers) { urls in Task { await model.drop(urls) } }
            return true
        }
    }

    // MARK: Frames

    /// 30 frames a second while something moves (a walk, the lorry, a line being typed), 5 when
    /// he's just standing about (enough for a bob, a blink and a passing cat), none when frozen. The
    /// canvas stops by itself while the window is hidden.
    private func frameInterval(layout: StreetLayout) -> (street: (Date) -> Double?, bubble: (Date) -> Double?) {
        let typingEnds = speechAt.addingTimeInterval(Double(model.speech.count) * 0.022 + 0.1)
        let lorryEnds = model.lorryStart?.addingTimeInterval(LorryRoute.budget + 0.2) ?? .distantPast
        let walkEnds = walk.arrival(layout: layout)
        let parcelEnds = max(model.parcel?.arrived?.addingTimeInterval(ParcelDrop(streetCols: layout.cols).duration + 0.2) ?? .distantPast,
                             model.parcel?.opened?.addingTimeInterval(2) ?? .distantPast)
        let busyUntil = walk.patrol ? .distantFuture
            : max(walkEnds, typingEnds, lorryEnds, parcelEnds, model.actingUntil ?? .distantPast, model.seagullUntil ?? .distantPast)
        let bubbleBusyUntil = walk.patrol ? .distantFuture : max(walkEnds, typingEnds)
        // Frozen with Reduce Motion, and while Bin Run is over the top of it.
        let frozen = reduceMotion || model.game.isUp
        return ({ now in frozen ? nil : now < busyUntil ? 1.0 / 30 : 1.0 / 5 },
                { now in frozen || now >= bubbleBusyUntil ? nil : 1.0 / 30 })
    }

    // MARK: Scene assembly

    private func makeScene(layout: StreetLayout, categories: [CleanupCategory], now: Date,
                           replies: [String] = [], anchor: Int? = nil, wearing: Wearing = .nothing) -> StreetScene {
        let position = walk.position(at: now, layout: layout, instant: reduceMotion)
        let arrived = !walk.patrol && abs(position - walk.to) < 0.5
        let selectedIndex = categories.firstIndex { $0.id == model.selectedCategoryID }
        let onKerb = model.streetKerb, lorryKerb = model.lorryKerb
        let visit = arrived ? selectedIndex.map { (index: $0, side: layout.stand(forBin: $0).side) } : nil

        let crateGroups = model.kerb.kerb.uninstallGroups.count
        let bins = categories.enumerated().map { index, category -> StreetScene.Bin in
            let result = model.results.first { $0.id == category.id }
            let bytes = result?.totalBytes ?? 0
            return StreetScene.Bin(
                safety: category.safety,
                level: StreetScene.level(for: bytes),
                open: index == selectedIndex && arrived,
                selected: index == selectedIndex,
                bags: StreetKerb.bags(onKerb.pile(category.id)),
                bagsAwaitingLorry: StreetKerb.bags(lorryKerb.pile(category.id)),
                crabSide: visit?.index == index ? visit?.side ?? 0 : 0)
        }

        let typed = reduceMotion ? model.speech.count : Int(now.timeIntervalSince(speechAt) / 0.022)
        let calendar = Calendar.current
        return StreetScene(
            layout: layout,
            t: reduceMotion ? 0.4 : now.timeIntervalSinceReferenceDate,
            frozen: reduceMotion,
            hour: calendar.component(.hour, from: now),
            minute: calendar.component(.minute, from: now),
            almanac: model.almanac,
            life: !reduceMotion,
            bins: bins,
            crabX: Int(position.rounded()),
            crabMood: model.mood,
            crabWalking: !arrived,
            crabSide: visit?.side ?? 0,
            speech: model.speech,
            typed: typed,
            lorryElapsed: model.lorryStart.map { now.timeIntervalSince($0) },
            seagullOnHead: (model.seagullUntil ?? .distantPast) > now,
            wearing: wearing,
            replyLabels: replies,
            speechAnchorX: anchor,
            crate: onKerb.uninstalls.isEmpty ? 0 : min(2, max(1, crateGroups)),
            crateAwaitingLorry: lorryKerb.uninstalls.isEmpty ? 0 : 1,
            extras: StreetKerb.extraBags(onKerb.extras),
            extrasAwaitingLorry: StreetKerb.extraBags(lorryKerb.extras),
            parcelElapsed: model.parcel?.arrived.map { now.timeIntervalSince($0) },
            parcelOpen: model.parcel?.opened != nil)
    }

    // MARK: Walking

    private func target(layout: StreetLayout, categories: [CleanupCategory]) -> Double {
        if let index = categories.firstIndex(where: { $0.id == model.selectedCategoryID }) {
            return Double(layout.stand(forBin: index).x)
        }
        return Double((layout.cols - layout.crabCols) / 2)
    }

    private func retarget(_ layout: StreetLayout, _ categories: [CleanupCategory]) {
        let now = Date()
        let here = walk.position(at: now, layout: layout, instant: reduceMotion)
        walk = Walk(from: here, to: target(layout: layout, categories: categories),
                    start: now, patrol: model.isScanning)
    }

    /// The parcel's on the wall (delivered, the van gone or the street frozen).
    private func parcelLanded(layout: StreetLayout) -> Bool {
        guard let arrived = model.parcel?.arrived else { return false }
        return reduceMotion || Date().timeIntervalSince(arrived) >= ParcelDrop(streetCols: layout.cols).duration
    }

    private func handleTap(at point: CGPoint, layout: StreetLayout, categories: [CleanupCategory]) {
        guard !model.game.isUp else { return }
        // The street takes the keyboard (1, 2, 3 and Esc for replies) when you click it, unless
        // you're typing somewhere (Esc in the composer hands it back).
        keys.focus()
        // A tap anywhere while the lorry's out skips its little show.
        if model.lorryStart != nil {
            model.skipLorry()
            return
        }
        let col = Int(point.x / layout.cell), row = Int(point.y / layout.cell)
        if parcelLanded(layout: layout) {
            let box = StreetScene(layout: layout, t: 0, frozen: true, hour: 12, bins: [], crabX: 0, crabMood: .idle,
                                  crabWalking: false, speech: "", typed: 0, lorryElapsed: nil).parcelHitBox
            if box.cols.contains(col), box.rows.contains(row) {
                model.openParcel()
                return
            }
        }
        let crabX = Int(walk.position(at: .now, layout: layout, instant: reduceMotion).rounded())
        if (crabX + 6..<crabX + layout.crabCols - 6).contains(col), row >= layout.crabY {
            model.poke()
            return
        }
        // The extras belong to no bin: the kerb review is where they're looked over.
        if !model.streetKerb.extras.isEmpty, col >= layout.extrasX, (layout.binY...layout.kerbRow).contains(row) {
            model.route = .kerb
            return
        }
        for index in categories.indices {
            let x = layout.binX(index)
            if (x - 1..<x + StreetLayout.binWidth + 1).contains(col), row >= layout.binY - 4, row < layout.kerbRow {
                model.choose(categories[index].id)
                return
            }
        }
    }

    // MARK: Labels

    private func labels(layout: StreetLayout, categories: [CleanupCategory]) -> some View {
        let extras = model.streetKerb.extras
        // Ten or more bins on the narrowest street: every label a little smaller, rather than just the long ones.
        let tight = layout.pitch * layout.cell < 62
        // Eleven: the long names would touch their neighbours, so every label is a size smaller again, with a gap.
        let gap: Double = layout.pitch * layout.cell < 48 ? 4 : 0
        return ZStack(alignment: .topLeading) {
            Color.clear
            if !extras.isEmpty { extrasLabel(extras, layout: layout) }
            ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                let result = model.results.first { $0.id == category.id }
                let bytes = result?.totalBytes ?? 0
                let isSelected = category.id == model.selectedCategoryID
                Button {
                    model.choose(category.id)
                } label: {
                    VStack(spacing: 1) {
                        Text(category.shortName).fontWeight(.semibold)
                        // A bin still being measured for the first time shows dots, not "empty".
                        let measuring = result == nil && model.scanningBins.contains(category.id)
                        Text(bytes > 0 ? bytes.bytesString : measuring ? "…" : "–")
                            .foregroundStyle(isSelected ? .primary : .secondary)
                    }
                    .font(.system(size: gap > 0 ? 7 : tight ? 8 : 10, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, tight ? 0 : 4)
                    .padding(.vertical, 3)
                    .frame(width: labelWidth(index, of: categories.count, layout: layout, extras: !extras.isEmpty) - gap)
                    .background(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.3)) : AnyShapeStyle(.clear),
                                in: RoundedRectangle(cornerRadius: 5))
                    .opacity(bytes > 0 || isSelected ? 1 : 0.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(category.name)
                .accessibilityLabel("\(category.name), \(bytes > 0 ? bytes.bytesString : result == nil && model.scanningBins.contains(category.id) ? "measuring" : "empty")")
                .position(x: (Double(layout.binX(index)) + Double(StreetLayout.binWidth) / 2) * layout.cell,
                          y: Self.labelHeight / 2)
            }
        }
        .frame(height: Self.labelHeight)
        .background(.bar)
    }

    /// The last bin's label gives way to the extras' when there are any.
    private func labelWidth(_ index: Int, of count: Int, layout: StreetLayout, extras: Bool) -> Double {
        let full = layout.pitch * layout.cell - 2
        guard extras, index == count - 1 else { return full }
        let middle = Double(layout.binX(index)) + Double(StreetLayout.binWidth) / 2
        return min(full, (Double(layout.extrasX) - middle) * 2 * layout.cell - 2)
    }

    /// Under the extras pile: how much is in it, and the way into the kerb review.
    private func extrasLabel(_ pile: StreetKerb.Pile, layout: StreetLayout) -> some View {
        let width = Double(layout.cols - layout.extrasX) * layout.cell - 4
        return Button {
            model.route = .kerb
        } label: {
            VStack(spacing: 1) {
                Text("Extras").fontWeight(.semibold)
                Text(pile.bytes.sizeLabel).foregroundStyle(.secondary)
            }
            .font(.system(size: layout.pitch * layout.cell < 62 ? 8 : 10, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.vertical, 3)
            .frame(width: width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("On the kerb, but in no bin on the street: \(pile.count) item\(pile.count == 1 ? "" : "s"). Click to review.")
        .accessibilityLabel("Extras on the kerb, \(pile.count) item\(pile.count == 1 ? "" : "s"), \(pile.bytes.sizeLabel). Review")
        .position(x: Double(layout.extrasX) * layout.cell + width / 2, y: Self.labelHeight / 2)
    }
}

// MARK: - Layout

/// Where things sit on the street, in grid cells.
struct StreetLayout {
    static let binWidth = 12
    static let binHeight = 16

    let cell: Double
    let cols: Int
    let rows: Int
    let binCount: Int

    init(width: Double, binCount: Int) {
        cell = width >= 700 ? 4 : 3
        cols = max(40, Int((width / cell).rounded(.up)))
        rows = Int(StreetView.sceneHeight / cell)
        self.binCount = binCount
    }

    /// The crab is drawn bigger than everything else: he's the star.
    static let crabScale = 1.5
    var crabCols: Int { Int(Double(PixelCrab.cols) * Self.crabScale) }
    var crabRows: Int { Int(Double(PixelCrab.rows) * Self.crabScale) }

    /// First row of the road. The pavement sits above it.
    var kerbRow: Int { rows - 14 }
    var paveTop: Int { kerbRow - 12 }
    /// Bins stand at the back of the pavement, against the wall.
    var binY: Int { kerbRow - 9 - Self.binHeight }
    /// Top of the garden wall behind the bins.
    var wallTop: Int { binY + 1 }
    /// He works from the road, in front of the pavement.
    var crabY: Int { rows - 2 - crabRows }

    private var marginLeft: Int { 14 }
    private var marginRight: Int { 14 }

    var pitch: Double {
        Double(cols - marginLeft - marginRight - Self.binWidth) / Double(max(1, binCount - 1))
    }

    /// The extras pile: in the right margin, past the last bin (the crate has the left one).
    var extrasX: Int { cols - 13 }

    func binX(_ index: Int) -> Int { marginLeft + Int((pitch * Double(index)).rounded()) }

    /// Where he stands to work on a bin: beside it, never in front, so the bin and the bags at its
    /// kerb stay in full view. Normally on its right, reaching across with his left claw; on its
    /// left when there's no room on the right (the last bin, or a narrow street).
    /// `side` is which side of the bin he's on: 1 right, -1 left.
    func stand(forBin index: Int) -> (x: Int, side: Int) {
        let bin = binX(index)
        // His reaching claw ends up just touching the bin's edge.
        let right = bin + Self.binWidth + 1
        if right + crabCols <= cols - 1 { return (right, 1) }
        let left = bin - crabCols + 1
        return (max(Int(crabMinX), left), -1)
    }

    var crabMinX: Double { 1 }
    var crabMaxX: Double { Double(cols - crabCols - 1) }
}

/// The crab's journey along the kerb, worked out from the clock so no per-frame state is needed.
struct Walk {
    var from: Double = 0
    var to: Double = 0
    var start: Date = .now
    /// Pacing up and down the street (while scanning) instead of heading somewhere.
    var patrol = false

    static let speed: Double = 42 // cells per second

    func arrival(layout: StreetLayout) -> Date {
        patrol ? .distantFuture : start.addingTimeInterval(abs(to - from) / Self.speed + 0.05)
    }

    func position(at now: Date, layout: StreetLayout, instant: Bool) -> Double {
        let travelled = max(0, now.timeIntervalSince(start)) * Self.speed
        if patrol {
            if instant { return from }
            let length = max(1, layout.crabMaxX - layout.crabMinX)
            let unfolded = (from - layout.crabMinX + travelled).truncatingRemainder(dividingBy: length * 2)
            return layout.crabMinX + (unfolded <= length ? unfolded : length * 2 - unfolded)
        }
        if instant { return to }
        let distance = abs(to - from)
        return travelled >= distance ? to : from + (to > from ? travelled : -travelled)
    }
}

// MARK: - Painting

struct StreetScene {
    struct Bin {
        let safety: Safety
        /// 0 empty … 4 overflowing.
        let level: Int
        let open: Bool
        let selected: Bool
        /// Bin bags on the kerb in front of it: 0 none … 3 a lot.
        let bags: Int
        /// Bags that were out when the lorry set off; they stay until it collects from this bin.
        var bagsAwaitingLorry: Int = 0
        /// Which side of it he's standing (1 right, -1 left, 0 not here), so the overflow bag
        /// goes on the other side.
        var crabSide: Int = 0
    }

    let layout: StreetLayout
    let t: Double
    let frozen: Bool
    let hour: Int
    var minute: Int = 0
    var almanac = Almanac(season: .autumn, occasion: nil, weather: .clear)
    /// Passers-by, weather and the like.
    var life = true
    let bins: [Bin]
    let crabX: Int
    let crabMood: CrabMood
    let crabWalking: Bool
    /// Which side of the bin he's working on he stands (0 when he isn't at one).
    var crabSide: Int = 0
    let speech: String
    let typed: Int
    let lorryElapsed: Double?
    var seagullOnHead = false
    /// What he's been asked to wear. The app passes what's actually on his head (`BinManModel.hat`);
    /// left alone (renders), it goes by the date: the Santa hat at Christmas.
    var wearing: Wearing = .whateverHeLikes
    var hat: Kit? { LostProperty.onHead(wearing, earned: { _ in true }, almanac: almanac) }
    /// Replies he's offering with this line: the bubble makes room for them.
    var replyLabels: [String] = []
    /// Where the bubble is centred, when not on him (it holds still while replies are up).
    var speechAnchorX: Int?
    /// Bin Run: how far the ground (wall, pavement, road) has scrolled, in cells, and the far
    /// rooftops (they move slower: parallax).
    var scroll: Double = 0
    var skylineScroll: Double = 0
    /// Uninstalls on the kerb: they belong to no bin, so they wait in a crate of their own at the
    /// left end of the pavement (0 none, 1 one app, 2 more).
    var crate: Int = 0
    /// Crates the lorry is on its way to collect.
    var crateAwaitingLorry: Int = 0
    /// Bags of things that belong to no bin on the street, at its right end (see `StreetKerb`).
    var extras: Int = 0
    var extrasAwaitingLorry: Int = 0
    /// A new version waiting: seconds since its van set off (nil: no parcel). Past the drop's
    /// length, or with the street frozen, it's simply sat on the wall.
    var parcelElapsed: Double?
    /// He's opened it (Sparkle's window is on its way).
    var parcelOpen = false

    /// Where the crate sits, left of the first bin, against the kerb.
    static let crateX = 2

    static func level(for bytes: Int64) -> Int {
        switch bytes {
        case ..<1: 0
        case ..<100_000_000: 1
        case ..<1_000_000_000: 2
        case ..<5_000_000_000: 3
        default: 4
        }
    }

    static let lorryLength = 46

    /// Where the hopper stops for a bin's bags.
    func lorryStop(forBin index: Int) -> Int { layout.binX(index) + 3 }

    /// The lorry's round, from the bins that had bags out when it set off.
    var lorryRoute: LorryRoute {
        let binStops = bins.indices.filter { bins[$0].bagsAwaitingLorry > 0 }.map(lorryStop(forBin:))
        return LorryRoute(stopColumns: (crateAwaitingLorry > 0 ? [Self.crateX + 2] : []) + binStops
                              + (extrasAwaitingLorry > 0 ? [layout.extrasX + 3] : []),
                          streetCols: layout.cols, lorryLength: Self.lorryLength)
    }

    enum Phase { case dawn, day, dusk, night }
    var phase: Phase {
        switch hour {
        case 5..<8: .dawn
        case 8..<17: .day
        case 17..<20: .dusk
        default: .night
        }
    }
    var dark: Bool { phase == .night || phase == .dusk }

    var f8: Int { Int(t * 8) }

    typealias Px = (Int, Int, Int, Int, Color) -> Void

    func draw(_ context: inout GraphicsContext) {
        draw(on: CanvasSurface(ctx: context))
    }

    func draw(on surface: PixelSurface, speech withSpeech: Bool = true) {
        let ctx = surface
        let cell = layout.cell
        func px(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Color) {
            guard w > 0, h > 0 else { return }
            surface.fill(CGRect(x: Double(x) * cell, y: Double(y) * cell, width: Double(w) * cell, height: Double(h) * cell), color)
        }

        // Evening falls over the street (in the backdrop); lights and the cast stay bright.
        drawBackdrop(px)
        drawLights(ctx, px, columns: lampColumns)

        let lorryState = lorryElapsed.flatMap { frozen ? nil : lorryRoute.state(at: $0) }
        if life { drawCat(px) }
        let drop = parcelElapsed.map { frozen ? ParcelDrop.State.delivered : parcelDrop.state(at: $0) }
        if drop?.parcel == .landed { drawParcel(x: Self.parcelX, bottom: layout.wallTop - 1, px) }
        for (index, bin) in bins.enumerated() {
            drawBin(bin, x: layout.binX(index), px)
            if almanac.isChristmas { drawBinTrim(index, bin, px) }
        }
        drawFrost(px)
        drawOccasionProps(px)
        drawKerbBags(lorryState, px)
        if life && lorryState == nil { drawPassersBy(px) }

        var crab = PixelCrab(t: t, mood: crabMood, frozen: frozen)
        crab.walking = crabWalking
        crab.fixedX = true
        crab.outlined = true
        crab.facing = -crabSide
        // The gull on his head has the hat, not him.
        if let hat, !seagullOnHead { crab.hat = PixelCrab.Hat(kit: hat.id, size: .tall) }
        // He holds the bin while you look inside, unless he's busy with something else.
        if crabSide != 0, [.idle, .glancing, .worried].contains(crabMood) { crab.reach = -crabSide }
        crab.draw(on: surface, cell: cell * StreetLayout.crabScale, origin: CGPoint(x: Double(crabX) * cell, y: Double(layout.crabY) * cell))
        if seagullOnHead { drawGullOnHead(px) }

        if let lorryState { drawLorry(lorryState, px) }
        if let drop { drawDelivery(drop, px) }
        if life { drawBirds(px) }
        drawWeather(px)
        if withSpeech { drawSpeech(ctx) }
    }

    /// Sky, rooftops, wall, pavement and road, and evening falling over them: everything behind
    /// the bins. Shared with Bin Run, which scrolls it.
    func drawBackdrop(on surface: PixelSurface) {
        let cell = layout.cell
        drawBackdrop { x, y, w, h, color in
            guard w > 0, h > 0 else { return }
            surface.fill(CGRect(x: Double(x) * cell, y: Double(y) * cell, width: Double(w) * cell, height: Double(h) * cell), color)
        }
    }

    private func drawBackdrop(_ px: Px) {
        let dim: Color? = switch phase {
        case .day: almanac.weather == .rain ? Color(hex: 0x3A4250).opacity(0.14) : nil
        case .dawn: Color(hex: 0xFFB37A).opacity(0.12)
        case .dusk: Color(hex: 0x3B2E6E).opacity(0.30)
        case .night: Color(hex: 0x0B1030).opacity(0.50)
        }
        drawSky(px)
        drawFireworks(px)
        drawSkyline(px)
        drawSleigh(px)
        // Evening over the wall, pavement and road: blended into their colours rather than laid on
        // top as a see-through sheet, which costs Core Graphics far more (milliseconds a frame).
        guard let dim else {
            drawGround(px)
            if almanac.snowLies { drawLyingSnow(px) { $0 } }
            drawWallDecorations(px)
            drawFairyLights(px) { $0 }
            return
        }
        let dimmed: Px = { x, y, w, h, c in px(x, y, w, h, Self.blend(dim, over: c)) }
        drawGround(dimmed)
        // The small repeated things get their evening colour once, not block by block.
        let evening: (Color) -> Color = { Self.blend(dim, over: $0) }
        if almanac.snowLies { drawLyingSnow(px, evening) }
        drawWallDecorations(dimmed)
        drawFairyLights(px, evening)
    }

    /// `top` (translucent) composited over `base`, as one colour. Remembered, since the same few
    /// colours come round every frame.
    nonisolated(unsafe) private static var blends: [Color: [Color: Color]] = [:]
    static func blend(_ top: Color, over base: Color) -> Color {
        if let known = blends[top]?[base] { return known }
        guard let t = NSColor(top).usingColorSpace(.sRGB), let b = NSColor(base).usingColorSpace(.sRGB) else { return base }
        let a = t.alphaComponent
        func mix(_ x: CGFloat, _ y: CGFloat) -> Double { Double(x * a + y * (1 - a)) }
        let made = Color(.sRGB, red: mix(t.redComponent, b.redComponent), green: mix(t.greenComponent, b.greenComponent),
                         blue: mix(t.blueComponent, b.blueComponent), opacity: Double(b.alphaComponent + a * (1 - b.alphaComponent)))
        if blends.count > 16 { blends = [:] }
        if (blends[top]?.count ?? 0) > 400 { blends[top] = [:] }
        blends[top, default: [:]][base] = made
        return made
    }

    /// Rain, snow, leaves or blossom over everything (Bin Run uses it too).
    func drawWeather(on surface: PixelSurface) {
        let cell = layout.cell
        drawWeather { x, y, w, h, color in
            guard w > 0, h > 0 else { return }
            surface.fill(CGRect(x: Double(x) * cell, y: Double(y) * cell, width: Double(w) * cell, height: Double(h) * cell), color)
        }
    }

    // MARK: Time

    /// 0…1 through a recurring event: it happens for `length` seconds out of every `period`,
    /// `offset` seconds in. Nil when it isn't happening.
    func happening(every period: Double, for length: Double, offset: Double = 0) -> (progress: Double, round: Int)? {
        guard !frozen else { return nil }
        let shifted = t + offset
        let into = shifted.truncatingRemainder(dividingBy: period)
        guard into < length else { return nil }
        return (into / length, Int(shifted / period))
    }

    // MARK: Backdrop

    private func drawSky(_ px: Px) {
        var bands: [UInt32] = switch phase {
        case .day: [0x6EC6F0, 0x86D0F3, 0xA3DDF6, 0xC4EAF9]
        case .dawn: [0x8FB8DE, 0xF2B79A, 0xF9CFA6, 0xFCE6C4]
        case .dusk: [0x3B2E6E, 0x7A4A8C, 0xD9737A, 0xF5A66B]
        case .night: [0x0B1030, 0x111942, 0x182252, 0x212C62]
        }
        if phase == .day, almanac.weather == .rain || almanac.weather == .snow {
            bands = [0x8E9AA8, 0x9DA8B4, 0xADB7C1, 0xBEC6CE] // overcast
        }
        let horizon = layout.wallTop
        let bandHeight = Int((Double(horizon) / Double(bands.count)).rounded(.up))
        for (i, hex) in bands.enumerated() {
            px(0, i * bandHeight, layout.cols, bandHeight, Color(hex: hex))
        }

        if dark {
            for i in 0..<(layout.cols / 6) {
                let x = (i * 7919 + 31) % layout.cols, y = (i * 104_729 + 7) % max(1, horizon - 14)
                let twinkle = frozen ? true : (Int(t * 2) + i) % 5 != 0
                if twinkle { px(x, y, 1, 1, Color.white.opacity(phase == .night ? 0.9 : 0.5)) }
            }
        }

        // Sun or moon, top right.
        let ox = layout.cols - 22, oy = 3
        let orb = Color(hex: phase == .night ? 0xF3F1DC : (phase == .dusk ? 0xFFC46B : 0xFFE36B))
        if !(phase == .day && almanac.weather == .rain) {
            if bigMoon {
                // Christmas Eve's: a proper one, over the low roofs at that end (see the skyline).
                for (row, inset) in Self.moonInsets.enumerated() { px(moonX + inset, Self.moonTop + row, 17 - inset * 2, 1, orb) }
                let crater = Color(hex: 0xE2E0C8)
                px(moonX + 7, Self.moonTop + 2, 3, 1, crater); px(moonX + 5, Self.moonTop + 14, 2, 1, crater)
            } else {
                px(ox + 1, oy, 4, 6, orb); px(ox, oy + 1, 6, 4, orb)
            }
            if !bigMoon, phase == .night { px(ox + 3, oy + 1, 1, 1, Color(hex: 0xCFCDB6)); px(ox + 1, oy + 3, 2, 1, Color(hex: 0xCFCDB6)) }
        }

        if phase == .day || phase == .dawn {
            let grey = almanac.weather == .rain || almanac.weather == .snow
            let cloud = grey ? Color(hex: 0xD4D9DE).opacity(0.95) : Color.white.opacity(0.9)
            // Typed up front: older Swift compilers can't infer the element type through the ternary.
            let speeds: [Double] = grey ? [1.6, 1.0, 1.3] : [1.6, 1.0]
            for (i, speed) in speeds.enumerated() {
                let span = Double(layout.cols + 30)
                let x = Int((t * speed + Double(i) * span * 0.55).truncatingRemainder(dividingBy: span)) - 20
                let y = 4 + i * 6
                px(x + 2, y, 8, 1, cloud); px(x, y + 1, 14, 2, cloud); px(x + 3, y + 3, 9, 1, cloud)
            }
        }
    }

    /// Far-off rooftops in one quiet tone, so they sit back and let the bins do the talking.
    /// At dusk the windows come on one by one; at night most are lit.
    private func drawSkyline(_ px: Px) {
        let (wall, roof, glass): (UInt32, UInt32, UInt32) = switch phase {
        case .day: (0xA8C6DA, 0x97B8CE, 0xB9D3E3)
        case .dawn: (0xE3B79C, 0xD4A388, 0xF1CDB2)
        case .dusk: (0x5F4580, 0x4F376E, 0x735893)
        case .night: (0x1B2452, 0x151C44, 0x263066)
        }
        let snowTone: UInt32 = switch phase {
        case .day: 0xE6EFF5
        case .dawn: 0xF9E9DE
        case .dusk: 0x9A86B4
        case .night: 0x46528A
        }
        // Minutes into the evening, for the windows coming on.
        let evening = phase == .dusk ? (hour - 17) * 60 + minute : phase == .night ? 999 : -1
        let base = layout.wallTop
        let width = 22
        // Scrolled (Bin Run): start from whichever house is at the left edge now.
        let scrolled = max(0, skylineScroll)
        var index = Int(scrolled) / width
        var x = -6 - Int(scrolled) % width
        while x < layout.cols {
            // Only bungalows under Christmas Eve's moon.
            let low = bigMoon && x + width > moonX - 2 && x < moonX + 19
            let height = low ? 2 : 9 + (index * 7) % 3 * 2
            let top = base - height
            px(x, top, width, height, Color(hex: wall))
            for step in 0..<4 { px(x + step * 2 - 1, top - 1 - step, width + 2 - step * 4, 1, Color(hex: roof)) }
            px(x + 15, top - 6, 2, 3, Color(hex: roof))
            if snowy {
                // On the slates: each step of the roof, and the ridge, in the houses' own quiet light.
                let snow = Color(hex: snowTone)
                for step in 0..<3 {
                    px(x + step * 2 - 1, top - 1 - step, 2, 1, snow); px(x + width - 1 - step * 2, top - 1 - step, 2, 1, snow)
                }
                px(x + 5, top - 4, width - 10, 1, snow)
                px(x + 15, top - 7, 2, 1, snow) // and the chimney
            }
            for (slot, wx) in [4, 14].enumerated() where !low {
                let id = index * 2 + slot
                // Each window has its own time to come on, spread over the evening (170 min).
                let comesOn = (id * 53 + 11) % 170
                var on = evening >= comesOn && (index * 5 + slot * 3) % 4 != 0
                // The one that's just come on flickers before it settles.
                if on, !frozen, evening - comesOn < 1, Int(t * 6) % 3 == 0 { on = false }
                px(x + wx, top + 3, 4, 3, Color(hex: on ? 0xFFD76A : glass))
            }
            x += width
            index += 1
        }
    }

    private func drawGround(_ px: Px) {
        let wall = layout.wallTop, pave = layout.paveTop, kerb = layout.kerbRow
        // A plain garden wall: a calm backdrop for the bins.
        px(0, wall, layout.cols, pave - wall, Color(hex: 0xE2DACB))
        px(0, wall, layout.cols, 1, Color(hex: 0xF3EDE1))
        var row = wall + 3
        while row < pave { px(0, row, layout.cols, 1, Color(hex: 0xD8CFBF)); row += 3 }
        let sx = Int(max(0, scroll))
        if scroll > 0 {
            // On the move, the wall's piers and the paving joints show it going by.
            var pier = -(sx % 40)
            while pier < layout.cols {
                px(pier, wall, 3, pave - wall, Color(hex: 0xD3C9B8)); px(pier, wall, 3, 1, Color(hex: 0xF3EDE1))
                pier += 40
            }
            var joint = -(sx % 10)
            while joint < layout.cols { px(joint, pave + 2, 1, kerb - pave - 3, Color(hex: 0xBDC2C7)); joint += 10 }
        }
        // Pavement, kerb, road.
        px(0, pave, layout.cols, kerb - pave, Color(hex: 0xC9CDD1))
        px(0, pave, layout.cols, 1, Color(hex: 0xB4B9BE))
        px(0, kerb - 1, layout.cols, 1, Color(hex: 0x9198A0))
        px(0, kerb, layout.cols, layout.rows - kerb + 1, Color(hex: almanac.weather == .rain ? 0x40434C : 0x4A4D56))
        var x = 2 - sx % 14
        while x < layout.cols { px(x, kerb + 5, 6, 1, Color(hex: 0x6A6E78)); x += 14 }
        if snowy {
            px(0, wall, layout.cols, 1, Color(hex: 0xFAFCFF))
            px(0, pave, layout.cols, 2, Color(hex: 0xEEF2F6))
            px(0, kerb - 1, layout.cols, 1, Color(hex: 0xE4E9EE))
        }
        if almanac.weather == .rain {
            // Puddles that catch the sky.
            for i in 0..<max(1, layout.cols / 60) {
                let px0 = ((i * 97 + 23 - sx) % max(1, layout.cols - 10) + max(1, layout.cols - 10)) % max(1, layout.cols - 10)
                px(px0, kerb + 9, 9, 1, Color(hex: 0x6C7686))
            }
        }
    }

    /// Street lamps in the gaps between bins; they glow once it gets dark.
    func drawLights(_ ctx: PixelSurface, _ px: Px, columns: [Int]) {
        for x in columns {
            let top = layout.wallTop - 9
            let pole = Color(hex: dark ? 0x2E3138 : 0x7D858E)
            px(x, top, 1, layout.paveTop - top + 1, pole)
            px(x - 1, top - 1, 3, 1, pole)
            px(x - 1, top, 3, 1, Color(hex: dark ? 0xFFE9A0 : 0xE6E9EC))
            if snowy { px(x - 1, top - 2, 3, 1, Color(hex: 0xFAFCFF)) }
            if dark {
                let c = layout.cell
                ctx.glow(CGRect(x: (Double(x) - 11) * c, y: (Double(top) - 10) * c, width: 23 * c, height: 23 * c),
                         Color(hex: 0xFFE9A0).opacity(0.35))
            }
        }
    }

    var lampColumns: [Int] {
        guard bins.count > 1 else { return [] }
        return stride(from: 1, to: bins.count - 1, by: 3).map { index in
            let gapStart = layout.binX(index) + StreetLayout.binWidth
            return (gapStart + layout.binX(index + 1)) / 2
        }
    }

    /// Middles of the gaps between bins, for things that sit on the wall.
    var gapColumns: [Int] {
        guard bins.count > 1 else { return [layout.cols / 2] }
        return (0..<(bins.count - 1)).map { (layout.binX($0) + StreetLayout.binWidth + layout.binX($0 + 1)) / 2 }
    }

    // MARK: Bins

    private func drawBin(_ bin: Bin, x: Int, _ px: Px) {
        let y = layout.binY
        let (body, shade, lid): (UInt32, UInt32, UInt32) = switch bin.safety {
        case .safe: (0x3F9A52, 0x2E7A3F, 0x55B869)
        case .review: (0xE09A2B, 0xB87A1C, 0xF2B550)
        case .caution: (0x4A4E58, 0x363941, 0xC9483F)
        }
        let bag = Color(hex: 0x24252B), bagLight = Color(hex: 0x3D3F48)
        let lidOpen = bin.open || bin.level >= 3

        px(x + 1, y + 15, 10, 1, .black.opacity(0.18)) // shadow

        if bin.selected {
            // A bright outline picks out the bin he's working on.
            let glow = Color(hex: 0xFFF8E7)
            if lidOpen {
                px(x, y - 1, 12, 11, glow)
            } else {
                px(x - 1, y + 2, 14, 4, glow); px(x, y + 5, 12, 5, glow)
            }
            px(x + 1, y + 10, 10, 5, glow)
        }

        if lidOpen {
            // Lid flipped up behind the bin.
            px(x + 1, y, 10, 5, Color(hex: shade))
            px(x + 1, y, 10, 1, Color(hex: lid))
            if bin.level == 0 {
                px(x + 2, y + 4, 8, 1, .black.opacity(0.45)) // looking into an empty bin
            }
        }

        // Rubbish.
        if lidOpen && bin.level >= 1 {
            px(x + 2, y + 3, 8, 2, bag); px(x + 3, y + 2, 3, 1, bag); px(x + 7, y + 2, 2, 1, bag)
            px(x + 4, y + 3, 1, 1, bagLight)
        }
        if lidOpen && bin.level >= 3 {
            px(x + 2, y + 1, 4, 2, bag); px(x + 6, y + 1, 3, 1, bag); px(x + 3, y, 2, 1, bag)
            px(x + 3, y + 1, 1, 1, bagLight)
        }
        if bin.level >= 4 {
            px(x + 5, y - 1, 4, 2, bag); px(x + 6, y - 2, 2, 1, bag); px(x + 6, y - 1, 1, 1, bagLight)
            // One that didn't fit, on the pavement, on the side he isn't standing.
            let bx = bin.crabSide > 0 ? x - 1 : x + 10
            px(bx, y + 12, 3, 3, bag); px(bx + 1, y + 11, 1, 1, bag); px(bx, y + 12, 1, 1, bagLight)
            // Flies.
            if !frozen {
                for i in 0..<2 {
                    let a = t * 5 + Double(i) * 2.4
                    px(x + 6 + Int((cos(a) * 4).rounded()), y - 5 + Int((sin(a * 1.3) * 2).rounded()), 1, 1, Color(hex: 0x1B1B1F))
                }
            }
        }

        // Body: wider at the top, like the real thing.
        px(x + 1, y + 5, 10, 5, Color(hex: body))
        px(x + 2, y + 10, 8, 4, Color(hex: body))
        px(x + 1, y + 7, 10, 1, Color(hex: shade))
        px(x + 9, y + 8, 2, 2, Color(hex: shade)); px(x + 8, y + 10, 2, 4, Color(hex: shade))
        px(x + 2, y + 5, 1, 2, Color(hex: lid))
        // Wheels.
        px(x + 2, y + 14, 2, 2, Color(hex: 0x1F2024)); px(x + 8, y + 14, 2, 2, Color(hex: 0x1F2024))

        if !lidOpen {
            let lift = bin.level == 2 ? 1 : 0
            if lift == 1 { px(x + 2, y + 4, 8, 1, bag); px(x + 4, y + 4, 1, 1, bagLight) }
            px(x, y + 4 - lift, 12, 1, Color(hex: lid))
            px(x + 1, y + 3 - lift, 10, 1, Color(hex: lid))
            px(x + 5, y + 2 - lift, 2, 1, Color(hex: shade)) // handle
            if snowy { px(x + 1, y + 2 - lift, 10, 1, Color(hex: 0xFAFCFF)) }
        }
    }

    /// Bags at the kerb, and the ones hopping into the lorry.
    private func drawKerbBags(_ lorry: LorryRoute.State?, _ px: Px) {
        let route = lorry != nil ? lorryRoute : nil
        let stops = bins.indices.filter { bins[$0].bagsAwaitingLorry > 0 }
        // The crate is the first stop when it's going.
        let offset = crateAwaitingLorry > 0 ? 1 : 0
        if let lorry, crateAwaitingLorry > 0 {
            // Still there until the lorry has been and gone from it.
            if lorry.done == 0 && lorry.parkedAt == nil { drawCrate(crateAwaitingLorry, px) }
            else if lorry.parkedAt == 0, lorry.stopProgress < 0.5 { drawCrate(crateAwaitingLorry, px, lift: Int(lorry.stopProgress * 16)) }
            else if crate > 0 { drawCrate(crate, px) }
        } else if crate > 0 {
            drawCrate(crate, px)
        }
        /// One pile: standing, not reached yet, hopping in, or collected.
        func pile(_ bags: Int, awaiting: Int, x: Int, stop: Int?, spots allSpots: [(dx: Int, dy: Int)]) {
            guard let lorry, let route, let stop else {
                drawBags(bags, x: x, spots: allSpots, px)
                return
            }
            let count = max(bags, awaiting)
            if stop > lorry.done || (stop == lorry.done && lorry.parkedAt == nil) {
                drawBags(count, x: x, spots: allSpots, px) // not reached yet
            } else if lorry.parkedAt == stop {
                // Hopping in, one after another.
                let spots = allSpots.prefix(count)
                for (k, spot) in spots.enumerated().reversed() {
                    let local = min(1, max(0, (lorry.stopProgress * 1.4 - Double(k) * 0.18) / 0.8))
                    let ground = layout.kerbRow - 2
                    let fromX = Double(x + spot.dx), fromY = Double(ground + spot.dy)
                    let toX = route.stops[stop], toY = Double(layout.rows - 22 + 8)
                    guard local < 1 else { continue }
                    let bx = fromX + (toX - fromX) * local
                    let by = fromY + (toY - fromY) * local - sin(.pi * local) * 9
                    drawBag(x: Int(bx.rounded()), bottom: Int(by.rounded()), wrap: wrap(x, spot), px)
                }
            } else {
                drawBags(bags, x: x, spots: allSpots, px) // collected; anything put out since stays
            }
        }
        for (index, bin) in bins.enumerated() {
            pile(bin.bags, awaiting: bin.bagsAwaitingLorry, x: layout.binX(index),
                 stop: stops.firstIndex(of: index).map { $0 + offset }, spots: Self.bagSpots)
        }
        // The extras are the last stop.
        pile(extras, awaiting: extrasAwaitingLorry, x: layout.extrasX,
             stop: extrasAwaitingLorry > 0 ? offset + stops.count : nil, spots: Self.extraSpots)
    }

    static let bagSpots: [(dx: Int, dy: Int)] = [(0, 0), (6, 0), (3, -4)]
    /// The extras pile can heap higher: there's no bin behind it.
    static let extraSpots: [(dx: Int, dy: Int)] = [(0, 0), (6, 0), (0, -5), (6, -5), (3, -10)]

    /// A wooden crate with an app's icon peeking out: an uninstall waiting for the lorry. Two
    /// stacked when there's more than one. `lift` raises it as it goes up into the hopper.
    private func drawCrate(_ count: Int, _ px: Px, lift: Int = 0) {
        guard count > 0 else { return }
        let x = Self.crateX, ground = layout.kerbRow - 2 - lift
        let wood = Color(hex: 0xB07A43), dark = Color(hex: 0x7A4E25), light = Color(hex: 0xD6A56B), ink = Color(hex: 0x3A2414)
        func box(_ bx: Int, _ bottom: Int, _ w: Int, _ h: Int) {
            let top = bottom - h + 1
            px(bx, top, w, h, ink)                                    // outline
            px(bx + 1, top + 1, w - 2, h - 2, wood)
            px(bx + 1, top + 1, w - 2, 1, light)                      // top edge catching the light
            var slat = top + 3
            while slat < bottom - 1 { px(bx + 1, slat, w - 2, 1, dark); slat += 3 }
            px(bx + 1, top + 1, 1, h - 2, dark); px(bx + w - 2, top + 1, 1, h - 2, dark) // corner posts
        }
        if lift == 0 { px(x, ground + 1, 10, 1, .black.opacity(0.2)) } // shadow on the kerb
        box(x, ground, 10, 7)
        if count > 1 { box(x + 1, ground - 7, 8, 5) }
        // The app's icon, a rounded tile, peeking out of the top crate.
        let top = count > 1 ? ground - 11 : ground - 6
        let tileTop = top - 3
        px(x + 3, tileTop, 4, 4, Color(hex: 0x3A6FD8))
        px(x + 2, tileTop + 1, 1, 2, Color(hex: 0x2A55AE)); px(x + 7, tileTop + 1, 1, 2, Color(hex: 0x2A55AE))
        px(x + 4, tileTop + 1, 2, 2, Color(hex: 0xF4F4F0))
        px(x + 1, top, 8, 1, ink) // the crate's rim in front of it
    }

    /// Tied bin bags at the kerb edge in front of a bin: what's going out on collection.
    private func drawBags(_ count: Int, x: Int, spots: [(dx: Int, dy: Int)], _ px: Px) {
        guard count > 0 else { return }
        let ground = layout.kerbRow - 2 // last row of pavement before the kerb stone
        // Two side by side, the third on top: 1 bag for a little, 3 for a lot.
        px(x, ground + 1, count > 1 ? 12 : 6, 1, .black.opacity(0.2)) // shadow on the kerb
        for spot in spots.prefix(count) {
            drawBag(x: x + spot.dx, bottom: ground + spot.dy, wrap: wrap(x, spot), px)
        }
    }

    /// At Christmas the odd bag (the same one all day, and all the way into the lorry) is in
    /// wrapping paper. Still a bag: same shape, same knot.
    private func wrap(_ x: Int, _ spot: (dx: Int, dy: Int)) -> Int? {
        guard almanac.isChristmas else { return nil }
        let n = bins.indices.first { layout.binX($0) == x } ?? bins.count
        let roll = (n * 5 + spot.dx / 3 - spot.dy * 2) % 7
        return roll < 2 ? roll : nil
    }

    private func drawBag(x: Int, bottom: Int, wrap: Int?, _ px: Px) {
        var bag = Color(hex: 0x24252B), sheen = Color(hex: 0x50535F), tie = Color(hex: 0xF2C14E)
        let top = bottom - 6
        if let wrap {
            bag = Color(hex: wrap == 0 ? 0xA9202F : 0x1F6B43)
            sheen = Color(hex: wrap == 0 ? 0xD0505C : 0x4A9A6E)
            tie = Color(hex: wrap == 0 ? 0xF2C14E : 0xE5485A)
        }
        px(x + 1, top, 1, 1, bag); px(x + 4, top, 1, 1, bag)     // the knotted ears
        px(x + 2, top + 1, 2, 1, tie)                              // drawstring
        px(x + 1, top + 2, 4, 1, bag)
        px(x, top + 3, 6, 3, bag)                                  // full belly
        px(x + 1, top + 6, 4, 1, bag)                              // sits flat on the pavement
        px(x + 1, top + 3, 1, 2, sheen)                            // light catching the plastic
        if wrap != nil {
            px(x + 3, top + 2, 1, 5, tie)                          // ribbon down the front
            px(x + 1, top, 1, 1, tie); px(x + 4, top, 1, 1, tie)   // and a bow for a knot
        }
    }

    // MARK: Lorry

    /// `top`: Bin Run sends it along the far side of the road instead.
    func drawLorry(_ state: LorryRoute.State, top fixedTop: Int? = nil, _ px: Px) {
        guard !state.finished else { return }
        let x = Int(state.x.rounded())
        let moving = state.parkedAt == nil
        let bounce = moving ? f8 % 2 : 0
        let top = (fixedTop ?? layout.rows - 22) + bounce
        let panel = Color(hex: 0xE9EDF0), dark = Color(hex: 0x2E3138), green = Color(hex: 0x2F7D5B)

        // Hopper at the back; its lid lifts while it's parked and loading.
        let lift = state.parkedAt != nil ? Int((sin(.pi * min(1, state.stopProgress * 1.2)) * 3).rounded()) : 0
        px(x, top + 6, 6, 10, Color(hex: 0x5C616B))
        px(x + 1, top + 8, 4, 5, dark)
        px(x - 1 , top + 5 - lift, 7, 1, Color(hex: 0x7D838D))
        // Body, hi-vis band.
        px(x + 6, top + 2, 24, 14, panel)
        px(x + 6, top + 2, 24, 1, Color(hex: 0xC9CED3))
        px(x + 6, top + 11, 24, 2, Color(hex: 0xCDED33))
        var stripe = x + 7
        while stripe < x + 29 { px(stripe, top + 11, 2, 2, Color(hex: 0xF08A24)); stripe += 5 }
        // A crab on the side, naturally.
        px(x + 15, top + 5, 6, 3, Color(hex: 0xE36140)); px(x + 14, top + 4, 1, 2, Color(hex: 0xE36140)); px(x + 21, top + 4, 1, 2, Color(hex: 0xE36140))
        // Cab, with the driver.
        px(x + 31, top + 5, 13, 11, green)
        px(x + 37, top + 7, 6, 4, Color(hex: 0xA9DDF2))
        px(x + 39, top + 8, 2, 2, Color(hex: 0x6B4A3A)); px(x + 39, top + 10, 2, 1, Color(hex: 0xCDED33))
        px(x + 43, top + 13, 1, 1, Color(hex: 0xFFE36B))
        px(x + 34, top + 3, 2, 2, Color(hex: f8 % 2 == 0 ? 0xFFB02E : 0x9A6A1C)) // beacon
        px(x, top + 16, 44, 1, dark)
        if almanac.isChristmas {
            // Antlers on the cab, and a red nose where the headlamp was.
            let antler = Color(hex: 0x7A4E25)
            for ax in [x + 38, x + 42] {
                px(ax, top + 1, 1, 4, antler); px(ax - 1, top + 2, 1, 1, antler); px(ax + 1, top + 1, 1, 1, antler); px(ax - 2, top + 1, 1, 1, antler)
            }
            px(x + 43, top + 11, 3, 3, Color(hex: 0xE02B36)); px(x + 44, top + 11, 1, 1, Color(hex: 0xFF8A8A))
        }
        // Wheels.
        for wx in [x + 4, x + 11, x + 35] {
            px(wx + 1, top + 15, 3, 1, dark); px(wx, top + 16, 5, 3, dark); px(wx + 1, top + 19, 3, 1, dark)
            px(wx + 2, top + 17, 1, 1, Color(hex: 0x9AA0A8))
        }
        // A puff from the exhaust when it pulls away.
        if moving, state.done > 0 || state.x > Double(-Self.lorryLength + 4) {
            let puff = f8 % 4
            px(x - 3 - puff, top + 14 - puff / 2, 2, 2, Color.white.opacity(0.5 - Double(puff) * 0.1))
        }
    }

    // MARK: The parcel

    /// The parcel's spot: on top of the garden wall at the left end, past the first bin and well
    /// above the crate.
    static let parcelX = 3
    static let parcelWidth = 9
    static let parcelHeight = 6

    var parcelDrop: ParcelDrop { ParcelDrop(streetCols: layout.cols) }
    var vanTop: Int { layout.rows - 19 }

    /// Where it can be clicked, a little generous: columns and rows.
    var parcelHitBox: (cols: Range<Int>, rows: Range<Int>) {
        (Self.parcelX - 2..<Self.parcelX + Self.parcelWidth + 2, layout.wallTop - Self.parcelHeight - 4..<layout.wallTop + 2)
    }

    /// A taped cardboard box with a label. Shut, it glints now and then so it gets noticed; opened,
    /// its flaps stand up and something sparkles out.
    private func drawParcel(x: Int, bottom: Int, _ px: Px) {
        let w = Self.parcelWidth, h = Self.parcelHeight
        let top = bottom - h + 1
        let ink = Color(hex: 0x5A3A1E), card = Color(hex: 0xC8925A), light = Color(hex: 0xE0B47E)
        let shade = Color(hex: 0xA9763F), tape = Color(hex: 0xEEDDB2)
        px(x + 1, bottom + 1, w - 1, 1, .black.opacity(0.18))       // shadow on the wall's top
        px(x, top, w, h, ink)
        px(x + 1, top + 1, w - 2, h - 2, card)
        px(x + 1, top + 1, w - 2, 1, light)
        px(x + w - 2, top + 1, 1, h - 2, shade)
        px(x + w / 2, top, 1, h, tape)                              // tape over the top and down the front
        px(x + 1, top + 3, 3, 2, Color(hex: 0xF7F3EA))              // the label
        px(x + 2, top + 3, 1, 1, Color(hex: 0xE36140))               // a little red crab mark on it
        if parcelOpen {
            let inside = Color(hex: 0x6B4524)
            px(x + 1, top, w - 2, 1, inside)
            // The flaps, folded back from the top corners.
            px(x - 1, top - 1, 3, 1, light); px(x - 2, top - 2, 3, 1, card)
            px(x + w - 2, top - 1, 3, 1, light); px(x + w - 1, top - 2, 3, 1, card)
            if !frozen {
                let s = f8 % 4
                let star = Color(hex: 0xFFE36B)
                px(x + 2 + s, top - 3 - s % 2, 1, 1, star)
                px(x + w - 3 - s, top - 2 - (s + 1) % 2, 1, 1, star)
                px(x + w / 2, top - 4 - s % 3, 1, 1, .white)
            }
        } else {
            if snowy { px(x, top - 1, w, 1, Color(hex: 0xFAFCFF)) }
            // A glint every few seconds.
            if !frozen, Int(t * 2) % 7 == 0 {
                let star = Color(hex: 0xFFF6C8)
                px(x + w, top - 2, 1, 3, star); px(x + w - 1, top - 1, 3, 1, star)
            }
        }
    }

    /// The delivery van and, while it's tossed, the parcel in the air.
    private func drawDelivery(_ state: ParcelDrop.State, _ px: Px) {
        if let vanX = state.vanX { drawVan(x: Int(vanX.rounded()), moving: !state.parked, px) }
        if case .flying(let p) = state.parcel {
            let fromX = Double(parcelDrop.stopX) + 14, fromY = Double(vanTop + 6)
            let toX = Double(Self.parcelX), toY = Double(layout.wallTop - 1)
            let x = fromX + (toX - fromX) * p
            let y = fromY + (toY - fromY) * p - sin(.pi * p) * 10
            drawParcel(x: Int(x.rounded()), bottom: Int(y.rounded()), px)
        }
    }

    /// A small blue van with a yellow band, driving left: cab at the front (left), a parcel on its side.
    private func drawVan(x: Int, moving: Bool, _ px: Px) {
        let top = vanTop + (moving ? f8 % 2 : 0)
        let body = Color(hex: 0x2D4E86), roof = Color(hex: 0x3F66A8), dark = Color(hex: 0x1F2024)
        let band = Color(hex: 0xF2C230)
        px(x + 4, top, 20, 2, roof)                                   // roof over the load space
        px(x + 1, top + 2, 23, 9, body)                               // body
        px(x, top + 4, 1, 7, body)                                    // the nose
        px(x + 1, top + 3, 5, 3, Color(hex: 0xA9DDF2))                // windscreen
        px(x + 3, top + 3, 2, 2, Color(hex: 0x6B4A3A))                // the driver
        px(x + 1, top + 7, 23, 2, band)
        px(x, top + 8, 1, 1, Color(hex: 0xFFE36B))                    // headlamp
        px(x + 7, top + 2, 1, 9, Color(hex: 0x24406E))                // the cab's door line
        px(x + 23, top + 2, 1, 9, Color(hex: 0x24406E))               // the back doors
        // A parcel on the side.
        px(x + 13, top + 3, 5, 3, Color(hex: 0xC8925A)); px(x + 15, top + 3, 1, 3, Color(hex: 0xEEDDB2))
        px(x + 1, top + 11, 23, 1, dark)
        for wx in [x + 3, x + 17] {
            px(wx + 1, top + 10, 3, 1, dark); px(wx, top + 11, 5, 2, dark); px(wx + 1, top + 13, 3, 1, dark)
            px(wx + 2, top + 12, 1, 1, Color(hex: 0x9AA0A8))
        }
        if moving {
            let puff = f8 % 4
            px(x + 25 + puff, top + 10 - puff / 2, 2, 2, Color.white.opacity(0.5 - Double(puff) * 0.1))
        }
    }

    // MARK: Life

    /// A ginger cat who walks the wall now and then, sometimes stopping for a sit.
    private func drawCat(_ px: Px) {
        guard let (p, round) = happening(every: 83, for: 16, offset: 37) else { return }
        let leftToRight = round % 2 == 0
        let span = Double(layout.cols + 20)
        // Walks, sits for a bit in the middle, walks on.
        let walkP: Double
        let sitting: Bool
        switch p {
        case ..<0.45: walkP = p / 0.45 * 0.5; sitting = false
        case ..<0.62: walkP = 0.5; sitting = true
        default: walkP = 0.5 + (p - 0.62) / 0.38 * 0.5; sitting = false
        }
        let x0 = Int(walkP * span) - 10
        let x = leftToRight ? x0 : layout.cols - x0
        let y = layout.wallTop - 5
        let fur = Color(hex: 0xD98A3D), stripe = Color(hex: 0xA8601F), eye = Color(hex: 0x7BD45A)
        let step = f8 % 2
        func at(_ dx: Int, _ dy: Int, _ w: Int, _ h: Int, _ c: Color) {
            let fx = leftToRight ? x + dx : x + 8 - dx - w + 1
            px(fx, y + dy, w, h, c)
        }
        if sitting {
            // Sat up, tail curled round, looking at the street.
            at(3, 0, 1, 1, fur); at(5, 0, 1, 1, fur)
            at(3, 1, 3, 2, fur); at(4, 1, 1, 1, eye)
            at(2, 3, 5, 2, fur); at(3, 3, 1, 1, stripe); at(5, 3, 1, 1, stripe)
            at(0, 4, 2, 1, fur); at(0, 3, 1, 1, fur)
            if Int(t * 2) % 3 == 0 { at(0, 2, 1, 1, fur) } // tail flick
            return
        }
        at(0, 0, 1, 1, fur); at(1, 1, 1, 1, fur)           // tail up
        at(6, 0, 1, 1, fur); at(8, 0, 1, 1, fur)           // ears
        at(6, 1, 3, 2, fur); at(7, 1, 1, 1, eye)          // head
        at(2, 2, 5, 2, fur); at(3, 2, 1, 1, stripe); at(5, 2, 1, 1, stripe)
        if step == 0 { at(2, 4, 1, 1, fur); at(6, 4, 1, 1, fur) } else { at(3, 4, 1, 1, fur); at(5, 4, 1, 1, fur) }
    }

    /// Gulls. One flies over every so often; one sometimes perches on a lamp post, eyeing the bins.
    private func drawBirds(_ px: Px) {
        let white = Color(hex: 0xF7F8FA), grey = Color(hex: 0x8E959E), beak = Color(hex: 0xF2B43A)
        if let (p, round) = happening(every: 41, for: 9, offset: 11) {
            let rtl = round % 2 == 1
            let span = Double(layout.cols + 16)
            let x = rtl ? layout.cols + 8 - Int(p * span) : Int(p * span) - 8
            let y = 9 + (round * 7) % 8 + Int((sin(p * 9) * 1.5).rounded())
            let offsets: [Int] = round % 3 == 0 ? [0, 9] : [0]
            for (i, dx) in offsets.enumerated() {
                let up = (f8 / 2 + i) % 2 == 0
                let bx = x + dx * (rtl ? 1 : -1), by = y + i * 3
                if up {
                    px(bx, by, 1, 1, grey); px(bx + 6, by, 1, 1, grey)
                    px(bx + 1, by + 1, 2, 1, white); px(bx + 4, by + 1, 2, 1, white); px(bx + 3, by + 2, 1, 1, white)
                } else {
                    px(bx, by + 1, 3, 1, white); px(bx + 4, by + 1, 3, 1, white); px(bx + 3, by + 1, 1, 2, white)
                    px(bx, by + 2, 1, 1, grey); px(bx + 6, by + 2, 1, 1, grey)
                }
            }
        }
        if let lamp = lampColumns.first, happening(every: 97, for: 24, offset: 60) != nil {
            let x = lamp - 2, y = layout.wallTop - 15
            let peck = Int(t * 1.5) % 4 == 0
            px(x + 1, y, 2, 2, white); px(x + 3, y + (peck ? 2 : 1), 1, 1, beak)
            px(x, y + 2, 4, 2, white); px(x - 1, y + 2, 2, 2, grey)
            px(x + 1, y + 4, 1, 1, beak); px(x + 2, y + 4, 1, 1, beak)
            if almanac.isChristmas {
                // Somebody's mince pie.
                let py = y + (peck ? 2 : 1)
                px(x + 4, py, 3, 1, Color(hex: 0xE3B261)); px(x + 4, py + 1, 3, 1, Color(hex: 0xB97A35))
            }
        }
    }

    /// The easter egg: a gull on his head, between the eye stalks.
    private func drawGullOnHead(_ px: Px) {
        let white = Color(hex: 0xF7F8FA), grey = Color(hex: 0x8E959E), beak = Color(hex: 0xF2B43A), ink = Color(hex: 0x1C171A)
        let x = crabX + layout.crabCols / 2 - 4, y = layout.crabY - 3
        let shuffle = frozen ? 0 : (Int(t * 2) % 5 == 0 ? 1 : 0)
        px(x + 3 + shuffle, y - 3, 3, 3, white); px(x + 5 + shuffle, y - 2, 1, 1, ink); px(x + 6 + shuffle, y - 1, 2, 1, beak)
        px(x, y, 7, 3, white); px(x - 1, y, 4, 2, grey); px(x - 2, y + 1, 2, 1, grey)
        px(x + 2, y + 3, 1, 1, beak); px(x + 4, y + 3, 1, 1, beak)
        if hat == LostProperty.santa {
            // He's had the hat, too.
            let hx = x + 3 + shuffle, red = Color(hex: 0xCC212B), fur = Color(hex: 0xD6DCE4)
            px(hx - 1, y - 4, 5, 1, fur)
            px(hx - 1, y - 5, 4, 1, red); px(hx, y - 6, 3, 1, red); px(hx + 1, y - 7, 3, 1, red); px(hx + 4, y - 7, 1, 2, fur)
        }
    }

    /// Now and then: the milk float hums by, or a cyclist. Behind him, on the far side of the road.
    private func drawPassersBy(_ px: Px) {
        let road = layout.kerbRow + 8 // wheels' row
        if let (p, _) = happening(every: 211, for: 14, offset: 120) {
            // The milk float, right to left, unhurried.
            let x = layout.cols + 4 - Int(p * Double(layout.cols + 30))
            let y = road - 9
            px(x, y + 2, 5, 6, Color(hex: 0x2F6FB0))                  // cab
            px(x + 1, y + 3, 3, 2, Color(hex: 0xA9DDF2))
            px(x + 5, y + 3, 16, 5, Color(hex: 0xF4F4F0))             // flatbed of crates
            px(x + 4, y, 18, 2, Color(hex: 0x2F6FB0))                 // roof
            for b in stride(from: x + 6, to: x + 20, by: 2) { px(b, y + 3, 1, 2, Color(hex: 0xFFFFFF)); px(b, y + 5, 1, 1, Color(hex: 0xC7CED6)) }
            px(x + 5, y + 6, 16, 1, Color(hex: 0x3BA55C))
            for wx in [x + 2, x + 16] { px(wx, y + 8, 3, 2, Color(hex: 0x1F2024)) }
        } else if let (p, _) = happening(every: 157, for: 6, offset: 40) {
            // A cyclist, left to right, in a hurry.
            let x = Int(p * Double(layout.cols + 20)) - 10
            let y = road - 9
            let pedal = f8 % 2
            let dark = Color(hex: 0x1F2024)
            for wx in [x, x + 6] { px(wx, y + 6, 3, 1, dark); px(wx, y + 8, 3, 1, dark); px(wx - 1, y + 7, 1, 1, dark); px(wx + 3, y + 7, 1, 1, dark) }
            px(x + 2, y + 5, 5, 1, Color(hex: 0xC9483F))             // frame
            px(x + 3, y + 1, 2, 4, Color(hex: 0xCDED33))             // rider in hi-vis
            px(x + 4, y - 1, 2, 2, Color(hex: 0xE8B48C))             // head
            px(x + 4, y - 2, 3, 1, Color(hex: 0x3A6FD8))             // helmet
            px(x + 5, y + 2, 2, 1, Color(hex: 0xCDED33))             // arm to the bars
            px(x + 3 + pedal, y + 5, 1, 2, Color(hex: 0x2E3138))     // leg
        }
    }

    // MARK: Seasons and occasions

    private func drawWeather(_ px: Px) {
        guard life else { return }
        let w = layout.cols, h = layout.rows
        switch almanac.weather {
        case .rain:
            let drop = Color(hex: 0xC9D8E8).opacity(0.55)
            for i in 0..<(w / 4) {
                let speed = 70.0 + Double(i % 5) * 6
                let y = Int((t * speed + Double(i * 37)).truncatingRemainder(dividingBy: Double(h + 6))) - 3
                let x = (i * 53 + Int(Double(y) * 0.25)) % w
                px(x, y, 1, 3, drop)
            }
        case .snow:
            let flake = Color.white.opacity(0.9)
            for i in 0..<(w / 7) {
                let speed = 5.0 + Double(i % 4) * 2
                let y = Int((t * speed + Double(i * 29)).truncatingRemainder(dividingBy: Double(h + 4))) - 2
                let x = (i * 61 + Int((sin(t * 0.8 + Double(i)) * 3).rounded()) + w) % w
                px(x, y, 1, 1, flake)
            }
        case .leaves, .blossom:
            let colours: [UInt32] = almanac.weather == .leaves ? [0xD9822B, 0xB5542B, 0xE8B23A, 0x9A6A2C] : [0xF7B8C8, 0xFAD3DD, 0xF39BB4]
            for i in 0..<max(8, w / 22) {
                let speed = 9.0 + Double(i % 3) * 3
                let p = (t * speed + Double(i * 41)).truncatingRemainder(dividingBy: Double(h + w / 3))
                let y = Int(p) - 4
                let x = (i * 71 + Int(p * 0.8) + Int((sin(t * 1.7 + Double(i)) * 3).rounded())) % w
                let c = Color(hex: colours[i % colours.count])
                // Tumbling: flat, on edge, flat the other way.
                switch (f8 / 2 + i) % 3 {
                case 0: px(x, y, 2, 1, c); px(x + 1, y + 1, 2, 1, c)
                case 1: px(x, y, 1, 2, c); px(x + 1, y + 1, 1, 2, c)
                default: px(x + 1, y, 2, 1, c); px(x, y + 1, 2, 1, c)
                }
            }
        case .clear, .frost:
            break
        }
    }

    /// Frost glitters on the wall top and the lids.
    private func drawFrost(_ px: Px) {
        // (Under the snow, at Christmas.)
        guard almanac.weather == .frost, !almanac.snowLies else { return }
        let ice = Color(hex: 0xEAF4FF)
        var x = 0
        while x < layout.cols { px(x, layout.wallTop, 1, 1, ice); x += 3 }
        for (index, bin) in bins.enumerated() where !(bin.open || bin.level >= 3) {
            let bx = layout.binX(index)
            for dx in stride(from: 1, to: 11, by: 3) { px(bx + dx, layout.binY + 3 - (bin.level == 2 ? 1 : 0), 1, 1, ice) }
        }
    }

    /// Decorations on the garden wall for the obvious days.
    private func drawWallDecorations(_ px: Px) {
        switch almanac.occasion {
        case .newYear?, .midsummer?:
            drawBunting(px)
        case .valentines?:
            // A chalk heart on the wall.
            if let x = gapColumns.dropFirst().first {
                let pink = Color(hex: 0xF07A9A), y = layout.wallTop + 3
                px(x - 3, y, 2, 1, pink); px(x + 1, y, 2, 1, pink)
                px(x - 4, y + 1, 7, 2, pink); px(x - 3, y + 3, 5, 1, pink); px(x - 2, y + 4, 3, 1, pink); px(x - 1, y + 5, 1, 1, pink)
            }
        default:
            break
        }
    }

    /// Snow on things: falling, or lying at Christmas.
    private var snowy: Bool { almanac.weather == .snow || almanac.snowLies }

    /// A drift along the foot of the wall and the kerb, and a cap on the wall that isn't quite
    /// level. The middle of the pavement and the road are trodden and gritted: bins, bags and him
    /// stand on the same greys as ever.
    private func drawLyingSnow(_ px: Px, _ lit: (Color) -> Color) {
        let sx = Int(max(0, scroll))
        let wall = layout.wallTop, pave = layout.paveTop, kerb = layout.kerbRow
        let cap = lit(Color(hex: 0xFAFCFF)), drift = lit(Color(hex: 0xEEF2F6)), edge = lit(Color(hex: 0xDCE3EA))
        // One 26-cell pattern, repeated: a few lumps on the wall, scallops on the pavement.
        var x = -(sx % 26)
        while x < layout.cols {
            px(x + 2, wall - 1, 9, 1, cap); px(x + 17, wall - 1, 6, 1, cap)
            px(x + 4, wall + 1, 3, 1, cap); px(x + 19, wall + 1, 2, 1, cap)
            px(x, pave + 2, 8, 1, drift); px(x + 13, pave + 2, 5, 1, drift); px(x + 2, pave + 3, 3, 1, edge)
            px(x + 5, kerb - 2, 7, 1, drift); px(x + 20, kerb - 2, 4, 1, edge)
            px(x + 9, kerb, 5, 1, edge)
            x += 26
        }
    }

    /// Fairy lights strung along the top of the wall, sagging between hooks. The colours
    /// step along now and then; nothing ever goes dark, and with Reduce Motion nothing changes.
    private func drawFairyLights(_ px: Px, _ lit: (Color) -> Color) {
        guard almanac.isChristmas else { return }
        let wire = lit(Color(hex: 0x2E3A2E)), wall = lit(Color(hex: 0xE2DACB))
        // The bulbs light themselves: evening falls on the wire, not on them. Their little halos
        // are mixed into the wall's colour up front (see-through fills are dear).
        let halos: [Color] = dark ? Self.bulbHalos.map { Self.blend($0, over: wall) } : []
        let sx = Int(max(0, scroll)), y = layout.wallTop + 1
        var x = -(sx % 6), n = sx / 6
        // The colours move along one bulb every two and a half seconds.
        let turn: Int = frozen ? 0 : Int(t * 0.4)
        while x < layout.cols {
            px(x - 1, y, 2, 1, wire); px(x + 1, y + 1, 1, 1, wire); px(x + 2, y + 2, 2, 1, wire); px(x + 4, y + 1, 1, 1, wire)
            let c = (n + turn) % Self.bulbs.count
            if dark { px(x + 2, y + 3, 1, 2, halos[c]); px(x + 4, y + 3, 1, 2, halos[c]) } // a little halo after dark
            px(x + 3, y + 3, 1, 2, Self.bulbs[c])
            x += 6
            n += 1
        }
    }

    private static let bulbs: [Color] = [Color(hex: 0xFF4D4D), Color(hex: 0x5BD45B), Color(hex: 0xFFD34D), Color(hex: 0x4DA6FF)]
    private static let bulbHalos: [Color] = bulbs.map { $0.opacity(0.3) }

    /// A bow on the odd bin and tinsel on another; the rest are left alone, and never on the lid
    /// (its colour says what's in it).
    private func drawBinTrim(_ index: Int, _ bin: StreetScene.Bin, _ px: Px) {
        let x = layout.binX(index), y = layout.binY
        switch index % 3 {
        case 0:
            let ribbon = Color(hex: bin.safety == .caution ? 0xF2C14E : 0xC62D3A)
            let knot = Color(hex: bin.safety == .caution ? 0xC9962B : 0x8E1C28)
            px(x + 3, y + 8, 2, 2, ribbon); px(x + 6, y + 8, 2, 2, ribbon); px(x + 5, y + 8, 1, 2, knot)
            px(x + 4, y + 10, 1, 2, ribbon); px(x + 6, y + 10, 1, 2, ribbon)
        case 1:
            let tinsel = Color(hex: 0xE8EDF2), glint = Color(hex: 0xF7DE7A)
            px(x + 1, y + 6, 2, 1, tinsel); px(x + 3, y + 7, 1, 1, glint); px(x + 4, y + 7, 4, 1, tinsel)
            px(x + 5, y + 8, 2, 1, glint); px(x + 8, y + 7, 1, 1, glint); px(x + 9, y + 6, 2, 1, tinsel)
        default:
            break
        }
    }

    /// Christmas Eve, after dark, once every few minutes: something crosses the moon. Only a shape
    /// against it; off the moon there's nothing to see.
    private func drawSleigh(_ px: Px) {
        guard bigMoon, life, let (p, _) = happening(every: 211, for: 12, offset: 20) else { return }
        let x = moonX - 14 + Int(p * 32), y = Self.moonTop + (p < 0.3 ? 6 : 5)
        let shape = Color(hex: 0x0B1030)
        let picture = f8 / 2 % 2 == 0 ? Self.sleighA : Self.sleighB
        for (row, line) in picture.enumerated() {
            let inset = Self.moonInsets[min(16, y + row - Self.moonTop)]
            for (col, ch) in line.enumerated() where ch == "X" {
                let cx = x + col
                if (moonX + inset..<moonX + 17 - inset).contains(cx) { px(cx, y + row, 1, 1, shape) }
            }
        }
    }

    private static let sleighA: [String] = [
        "..X.......X.X",
        ".XXX.......X.",
        "X.XX.......XX",
        "XXXXXXXXXXXX.",
        "XXXXX..XXXX..",
        ".X.X...X..X..",
        "XXXXX..X..X..",
    ]
    private static let sleighB: [String] = [
        "..X.......X.X",
        ".XXX.......X.",
        "X.XX.......XX",
        "XXXXXXXXXXXX.",
        "XXXXX..XXXX..",
        ".X.X...X..X..",
        "XXXXX...XX...",
    ]

    /// Christmas Eve's moon: 17 cells across, in the same corner as any other night's. (Not in Bin
    /// Run, where the rooftops under it are on the move.)
    private var bigMoon: Bool { almanac.christmasDay == .eve && phase == .night && !bins.isEmpty }
    private var moonX: Int { layout.cols - 26 }
    private static let moonTop = 1
    private static let moonInsets = [6, 4, 3, 2, 1, 1, 0, 0, 0, 0, 0, 1, 1, 2, 3, 4, 6]

    private func drawBunting(_ px: Px) {
        let colours: [UInt32] = [0xE84A4A, 0xF2F2F2, 0x3A6FD8, 0xF2C14E, 0x3BA55C]
        let y = layout.wallTop - 13
        let sx = Int(max(0, scroll))
        for x in 0..<layout.cols {
            let wx = x + sx
            let dip = [0, 0, 1, 1, 1, 0][(wx / 4) % 6]
            px(x, y + dip, 1, 1, Color(hex: 0x6A5A4A))
            if wx % 4 == 0 {
                let c = Color(hex: colours[(wx / 4) % colours.count])
                px(x, y + dip + 1, 3, 1, c); px(x + 1, y + dip + 2, 1, 1, c)
            }
        }
    }

    /// Pumpkins on the wall, an egg by a bin.
    private func drawOccasionProps(_ px: Px) {
        switch almanac.occasion {
        case .halloween?:
            let orange = Color(hex: 0xE8781E), rind = Color(hex: 0xB5541A), stem = Color(hex: 0x4E7A2E)
            let glow = Color(hex: dark ? 0xFFE066 : 0x3A2A1A)
            for x in gapColumns.enumerated().filter({ $0.offset % 3 == 0 }).map(\.element) {
                let y = layout.wallTop - 4
                px(x - 2, y, 5, 4, orange); px(x - 3, y + 1, 7, 2, orange); px(x, y, 1, 4, rind)
                px(x, y - 1, 1, 1, stem)
                px(x - 2, y + 1, 1, 1, glow); px(x + 2, y + 1, 1, 1, glow); px(x - 1, y + 3, 3, 1, glow)
            }
        case .easter?:
            if bins.count > 1 {
                let x = layout.binX(0) + StreetLayout.binWidth + 2, y = layout.kerbRow - 6
                px(x + 1, y, 2, 1, Color(hex: 0xF4D35E)); px(x, y + 1, 4, 3, Color(hex: 0xF4D35E))
                px(x, y + 2, 4, 1, Color(hex: 0x7A5CC7)); px(x + 1, y + 4, 2, 1, Color(hex: 0xF4D35E))
            }
        default:
            break
        }
    }

    /// Bonfire night and new year's eve: the odd firework once it's dark.
    private func drawFireworks(_ px: Px) {
        guard almanac.occasion == .bonfireNight || almanac.occasion == .newYear, dark, !frozen else { return }
        let colours: [UInt32] = [0xFF6B6B, 0xFFD34D, 0x6BD3FF, 0xB86BFF, 0x7BEA7B]
        for i in 0..<2 {
            guard let (p, round) = happening(every: 3.7 + Double(i) * 1.3, for: 1.4, offset: Double(i) * 1.9) else { continue }
            let cx = (round * 47 + i * 101) % max(1, layout.cols - 20) + 10
            let cy = 8 + (round * 13) % 10
            let r = 2 + p * 8
            let c = Color(hex: colours[(round + i) % colours.count]).opacity(1 - p * 0.55)
            for k in 0..<12 {
                let a = Double(k) / 12 * 2 * .pi
                let x = cx + Int((cos(a) * r).rounded()), y = cy + Int((sin(a) * r).rounded()) + Int(p * p * 3)
                px(x, y, 1, 1, c)
                // A short trail behind each spark.
                px(cx + Int((cos(a) * r * 0.65).rounded()), cy + Int((sin(a) * r * 0.65).rounded()), 1, 1, c.opacity(0.5))
            }
            if p < 0.3 { px(cx, cy, 1, 1, .white) }
        }
    }

    // MARK: Speech

    /// Where the bubble and any reply buttons go. Shared by the drawing (here) and the SwiftUI
    /// buttons laid over it (`ReplyColumn`), so the two always agree.
    var speechLayout: SpeechLayout {
        SpeechLayout(layout: layout, anchorX: speechAnchorX ?? crabX, speech: speech, replies: replyLabels)
    }

    func drawSpeech(_ ctx: PixelSurface) {
        guard !speech.isEmpty else { return }
        let cell = layout.cell
        let ink = Color(hex: 0x24252B)
        let geometry = speechLayout
        let rect = geometry.bubble
        let crabCentre = geometry.crabCentre

        let paper = Color(hex: 0xFFF8E7)
        let border = cell / 2
        func block(_ r: CGRect, _ c: Color) { ctx.fill(r, c) }
        // Pixel bubble: a cross of two rectangles gives the nipped corners.
        block(rect.insetBy(dx: border, dy: -border), ink); block(rect.insetBy(dx: -border, dy: border), ink)
        block(rect.insetBy(dx: border, dy: 0), paper); block(rect.insetBy(dx: 0, dy: border), paper)
        // Tail, pointing down at him.
        let tailX = min(max(rect.minX + 10, crabCentre - cell), rect.maxX - 10 - cell * 2)
        block(CGRect(x: tailX - border, y: rect.maxY, width: cell * 2 + border * 2, height: cell), ink)
        block(CGRect(x: tailX, y: rect.maxY - border, width: cell * 2, height: cell), paper)
        block(CGRect(x: tailX + cell / 2 - border, y: rect.maxY + cell, width: cell + border * 2, height: cell), ink)
        block(CGRect(x: tailX + cell / 2, y: rect.maxY + cell - border, width: cell, height: cell), paper)

        // Only the typed part, in the box sized for the whole line.
        let shown = String(speech.prefix(max(0, typed)))
        let padding = SpeechLayout.padding
        ctx.text(shown, size: SpeechLayout.textSize, color: ink,
                 in: CGRect(x: rect.minX + padding, y: rect.minY + padding,
                            width: geometry.text.width + 1, height: geometry.text.height + 1))
    }
}

/// The speech bubble's place in the sky, and the reply buttons beside it. The bubble is centred
/// over him as far as the street allows; replies stack in a column on the open side (towards the
/// middle of the street), top-aligned with the bubble, so neither ever reaches down to the bins or
/// to him. With replies the bubble gives up some width so the column always fits, down to the
/// narrowest street (560 pt, the window at its minimum with the chat open).
struct SpeechLayout: Equatable {
    static let textSize: CGFloat = 12
    static let replyTextSize: CGFloat = 11
    static let padding = 8.0
    static let top = 8.0
    static let margin = 6.0
    static let gap = 8.0
    static let replyHeight = 18.0
    static let replyGap = 4.0
    /// The number badge, its gap to the label, and the button's side padding.
    static let badge = 13.0, badgeGap = 5.0, replyPadding = 6.0

    let bubble: CGRect
    let text: CGSize
    let crabCentre: Double
    let replies: [CGRect]
    let repliesOnLeft: Bool

    init(layout: StreetLayout, anchorX: Int, speech: String, replies labels: [String]) {
        let cell = layout.cell
        let streetWidth = Double(layout.cols) * cell
        let columnWidth = labels.isEmpty ? 0
            : (labels.map { Self.measure($0, size: Self.replyTextSize, maxWidth: 400).width }.max() ?? 0)
                + Self.badge + Self.badgeGap + Self.replyPadding * 2 + 2
        let room = labels.isEmpty ? streetWidth - 24 : streetWidth - Self.margin * 2 - columnWidth - Self.gap
        let maxWidth = max(120, min(360.0, room))
        text = Self.measure(speech, size: Self.textSize, maxWidth: maxWidth - Self.padding * 2)
        let size = CGSize(width: text.width + Self.padding * 2, height: text.height + Self.padding * 2)
        crabCentre = (Double(anchorX) + Double(layout.crabCols) / 2) * cell
        let centred = crabCentre - size.width / 2

        guard !labels.isEmpty else {
            let x = min(max(Self.margin, centred), streetWidth - size.width - Self.margin)
            bubble = CGRect(x: x.rounded(), y: Self.top, width: size.width, height: size.height)
            self.replies = []
            repliesOnLeft = false
            return
        }
        // The column goes towards the middle of the street, where there's room.
        let left = crabCentre > streetWidth / 2
        let x: Double
        if left {
            x = min(max(Self.margin + columnWidth + Self.gap, centred), streetWidth - size.width - Self.margin)
        } else {
            x = min(max(Self.margin, centred), streetWidth - size.width - columnWidth - Self.gap - Self.margin)
        }
        bubble = CGRect(x: x.rounded(), y: Self.top, width: size.width, height: size.height)
        let columnX = (left ? bubble.minX - Self.gap - columnWidth : bubble.maxX + Self.gap).rounded()
        self.replies = labels.indices.map { i in
            CGRect(x: columnX, y: Self.top + Double(i) * (Self.replyHeight + Self.replyGap), width: columnWidth.rounded(.up),
                   height: Self.replyHeight)
        }
        repliesOnLeft = left
    }

    /// The same measurement the live drawing uses (`CGSurface`), so boxes fit their text exactly.
    static func measure(_ text: String, size: CGFloat, maxWidth: Double) -> CGSize {
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium)])
        let bounds = string.boundingRect(with: CGSize(width: maxWidth, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
