import AppKit
import BinManCore
import SwiftUI

/// The menu bar glance: the crab, free space, the kerb, bin day and the last haul, with one main
/// action that follows what's going on. Files dropped on it go on the kerb.
struct MenuBarView: View {
    @Environment(AppModel.self) private var app
    @Environment(BinManModel.self) private var model
    @Environment(MemoryStore.self) private var memory
    @State private var confirming: Bool
    @State private var dropTargeted: Bool
    @AccessibilityFocusState private var questionFocused: Bool
    private let pretend: Pretend?

    /// Renders: a state the sample models can't be put in, and nothing looked up when it appears.
    struct Pretend {
        var confirming = false
        var dropTargeted = false
        var work: Work?
        var now: Date?
        /// A version waiting to be installed (the footer's pill).
        var updateWaiting: String?
    }

    /// What he's busy with. One thing at a time.
    enum Work: Equatable {
        case scanning(done: Int, of: Int)
        case collecting
        case emptying
        case puttingBack

        /// Things are moving, so nothing else may be started.
        var isMoving: Bool {
            if case .scanning = self { return false }
            return true
        }
    }

    init(pretend: Pretend? = nil) {
        self.pretend = pretend
        _confirming = State(initialValue: pretend?.confirming ?? false)
        _dropTargeted = State(initialValue: pretend?.dropTargeted ?? false)
    }

    private var work: Work? {
        if let work = pretend?.work { return work }
        if model.kerb.isCollecting { return .collecting }
        if model.isEmptyingTrash { return .emptying }
        if model.kerb.isPuttingBack { return .puttingBack }
        guard model.isScanning else { return nil }
        // Every bin starts at once, so the ones still being measured are the ones left.
        let left = model.scanningBins.count, total = model.bins.count
        return .scanning(done: left == 0 ? 0 : max(0, total - left), of: total)
    }

    var body: some View {
        let kerb = model.kerb.kerb
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                CrabView(mood: model.mood)
                    .frame(width: 66, height: 44)
                    .contentShape(Rectangle())
                    .onTapGesture { model.poke() }
                    .accessibilityLabel("The Bin Man")
                    .accessibilityAddTraits(.isButton)
                Text(model.speech)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let disk = model.disk {
                FreeSpaceBar(disk: disk, kerbBytes: kerb.totalBytes)
            }

            rows

            Divider()

            if confirming, work?.isMoving != true {
                question
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let work { WorkRow(work: work, count: kerb.count) }
                    actions
                }
            }

            footer
        }
        .padding(14)
        .frame(width: 320)
        .overlay { if dropTargeted { DropHint(loading: work == .collecting) } }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            FileDrop.load(providers) { urls in Task { await model.drop(urls) } }
            return true
        }
        .background(ActionBridge())
        .onChange(of: kerb.isEmpty) { if kerb.isEmpty { confirming = false } }
        .onChange(of: work?.isMoving) { if work?.isMoving == true { confirming = false } }
        // Counted only while it's showing: the glance is the other place memory is looked at.
        .onAppear { memory.glanceOpen = true }
        .onDisappear {
            memory.glanceOpen = false
            // Never come back to a question someone walked away from.
            confirming = false
        }
        .task {
            guard pretend == nil else { return }
            // It may be hours since the window last looked: the disk and the Trash move on without us.
            let disk = await Task.detached(priority: .userInitiated) { DiskStats.current() }.value
            if let disk { model.disk = disk }
            await model.kerb.refreshRestorable()
        }
    }

    // MARK: Rows

    private var rows: some View {
        let kerb = model.kerb.kerb
        // Redrawn each minute so "today" becomes "tomorrow", and "just now" doesn't stay that way.
        return TimelineView(.everyMinute) { context in
            let now = pretend?.now ?? context.date
            VStack(alignment: .leading, spacing: 0) {
                if kerb.isEmpty {
                    GlanceRow(label: "On the kerb", value: "Nothing. Drop files here", symbol: "bag")
                } else {
                    GlanceRow(label: "On the kerb", value: "\(kerb.count) item\(kerb.count == 1 ? "" : "s") · \(kerb.totalBytes.bytesString)",
                              symbol: "bag.fill", tint: AnyShapeStyle(KerbBagStyle()), hint: "Reviews what's on the kerb") {
                        app.showMainWindow(route: .kerb)
                    }
                }
                GlanceRow(label: "Bin day", value: binDay(now), symbol: "calendar", hint: "Opens the bin day settings") {
                    app.showSettings(.binDay)
                }
                lastHaul(now)
                MemoryGlanceRows()
            }
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.horizontal, -GlanceMetrics.inset)
    }

    private func binDay(_ now: Date) -> String {
        if Glance.binDayWaiting(app.settings.binDay, state: app.settings.binDayState,
                                kerbSince: model.kerb.kerb.items.map(\.added), now: now, calendar: app.settings.calendar) {
            return "Today, when you're ready"
        }
        return app.settings.nextCollectionWords()?.capitalizedFirstLetter ?? "Set one…"
    }

    @ViewBuilder private func lastHaul(_ now: Date) -> some View {
        let haul = model.kerb.latestHaul
        let words = Glance.lastHaul(haul, now: now)
        if let haul {
            GlanceRow(label: "Last haul", value: words, symbol: "clock.arrow.circlepath", hint: "Shows what's been collected") {
                app.showMainWindow(route: .hauls)
            }
            if Glance.offersPutBack(haul, restorable: model.kerb.canPutBackLatest, now: now) {
                HStack(spacing: 6) {
                    Text(Glance.whatWent(haul) { model.names.name(ofPath: $0.originalPath)?.title ?? $0.name })
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button("Put it back") { Task { await model.putBack(haul.id) } }
                        .controlSize(.small)
                        .disabled(work?.isMoving == true)
                        .help("Move the last haul (\(haul.totalBytes.bytesString)) out of the Trash, back where it was")
                }
                .glanceDetail()
            }
        } else {
            GlanceRow(label: "Last haul", value: words, symbol: "clock.arrow.circlepath")
        }
    }

    // MARK: Actions

    /// One main action: collecting when there's something to collect, otherwise the window.
    private var actions: some View {
        let moving = work?.isMoving == true
        let canCollect = !model.kerb.kerb.isEmpty && !moving
        return HStack(spacing: 8) {
            Button("Scan") { Task { await model.scan() } }
                .disabled(work != nil)
            Spacer(minLength: 0)
            if canCollect {
                Button("Open Bin Man") { app.showMainWindow() }
                Button("Collect now") {
                    confirming = true
                    questionFocused = true
                }
                .buttonStyle(.borderedProminent)
                .help("Take everything on the kerb to the Trash")
            } else {
                Button("Open Bin Man") { app.showMainWindow() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var question: some View {
        let kerb = model.kerb.kerb
        return VStack(alignment: .leading, spacing: 8) {
            Text(CollectConfirmation.title(kerb))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($questionFocused)
            Text(CollectConfirmation.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { confirming = false }
                    .keyboardShortcut(.cancelAction)
                Button(CollectConfirmation.confirm) {
                    confirming = false
                    Task { await model.collect() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(kerb.isEmpty || model.isBinning)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            Button { app.showSettings() } label: { Image(systemName: "gearshape") }
                .help("Settings")
                .accessibilityLabel("Settings")
            Button("Shelf") { app.showMainWindow(route: .shelf) }
                .help("The trophy shelf")
            if let version = updateWaiting {
                Button { Updater.shared.checkNow() } label: { Text("\(version) is out").lineLimit(1) }
                    .buttonStyle(UpdatePill())
                    .help("Version \(version) is available. See what's changed and install it.")
                    .accessibilityLabel("Version \(version) is available. Show the update.")
                    .padding(.leading, 4)
            } else if Updater.shared.isAvailable {
                Button("Updates") { Updater.shared.checkNow() }
                    .disabled(!Updater.shared.canCheck)
                    .help("Check for Updates…")
                    .accessibilityLabel("Check for Updates")
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .help("Quit Bin Man")
                .accessibilityLabel("Quit Bin Man")
        }
        .buttonStyle(GlanceFooterButton())
        .padding(.horizontal, -GlanceFooterButton.inset)
        .padding(.bottom, -4)
    }

    private var updateWaiting: String? {
        if let pretend { return pretend.updateWaiting }
        return Updater.shared.waitingVersion
    }
}

// MARK: - Pieces

extension EnvironmentValues {
    /// Renders: pretend Increase Contrast is on (SwiftUI only takes it from the system).
    @Entry var pretendContrast = false
}

/// The bags out on the kerb, in the glance's bar and beside its row. Dark enough in light mode to tell
/// from the panel (better than 3:1).
struct KerbBagStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        let strong = environment.pretendContrast || environment.colorSchemeContrast == .increased
        return switch (environment.colorScheme == .dark, strong) {
        case (true, false): Color(red: 1, green: 0.62, blue: 0.2)
        case (true, true): Color(red: 1, green: 0.68, blue: 0.15)
        case (false, false): Color(red: 0.83, green: 0.4, blue: 0)
        case (false, true): Color(red: 0.76, green: 0.33, blue: 0)
        }
    }
}

/// "119 GB free", over a thin bar of the disk with the kerb's share marked in what's used.
private struct FreeSpaceBar: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pretendContrast) private var pretendContrast
    private var strong: Bool { pretendContrast || contrast == .increased }
    let disk: DiskStats
    let kerbBytes: Int64

    private static let height = 7.0

    var body: some View {
        let bar = Glance.Bar(disk: disk, kerbBytes: kerbBytes)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Glance.roughly(disk.available)) free").font(.headline)
                Spacer()
                Text("of \(Glance.roughly(disk.total))").font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            GeometryReader { geo in
                let width = Double(geo.size.width)
                // A sliver would vanish: anything out is at least a few points wide, and set apart by gaps
                // (the panel showing through) as well as by its colour.
                let gap = 1.5
                let kerb = bar.kerb > 0 ? max(bar.kerb * width - gap * 2, 5) : 0
                let room = kerb > 0 ? kerb + gap * 2 : 0
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.primary.opacity(strong ? 0.6 : 0.4))
                        .frame(width: max(0, min(bar.staying * width, width - room)))
                    if kerb > 0 {
                        Rectangle().fill(KerbBagStyle()).frame(width: kerb).padding(.horizontal, gap)
                    }
                    Rectangle().fill(Color.primary.opacity(strong ? 0.15 : 0.1))
                }
                .clipShape(Capsule())
                .overlay {
                    if strong { Capsule().strokeBorder(Color.primary.opacity(0.7)) }
                }
            }
            .frame(height: Self.height)
        }
        .help("\(disk.available.bytesString) free of \(disk.total.bytesString)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Free space")
        .accessibilityValue("\(Glance.roughly(disk.available)) free of \(Glance.roughly(disk.total))"
            + (kerbBytes > 0 ? ". On the kerb, \(kerbBytes.bytesString)" : ""))
    }
}

private enum GlanceMetrics {
    /// How far a row's highlight reaches past its words.
    static let inset: CGFloat = 6
    /// Where a row's label starts.
    static let detailIndent: CGFloat = 28
}

/// A line of the glance: what it is, how it stands, and (when it leads somewhere) the whole line a
/// button that goes there.
struct GlanceRow<Value: View>: View {
    let label: String
    let symbol: String
    var tint: AnyShapeStyle = AnyShapeStyle(.secondary)
    var hint = ""
    let value: Value
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { line(leads: true) }
                .buttonStyle(GlanceRowButton())
                .help(hint)
                .accessibilityHint(hint)
        } else {
            line(leads: false).accessibilityElement(children: .combine)
        }
    }

    private func line(leads: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(label).fixedSize()
            Spacer(minLength: 8)
            value
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if leads {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, GlanceMetrics.inset)
        .padding(.vertical, 4)
    }
}

extension GlanceRow where Value == Text {
    init(label: String, value: String, symbol: String, tint: AnyShapeStyle = AnyShapeStyle(.secondary), hint: String = "", action: (() -> Void)? = nil) {
        self.init(label: label, symbol: symbol, tint: tint, hint: hint, value: Text(value), action: action)
    }
}

extension View {
    /// A second line under a `GlanceRow`, lined up with its label.
    func glanceDetail() -> some View {
        padding(.leading, GlanceMetrics.detailIndent)
            .padding(.trailing, GlanceMetrics.inset)
            .padding(.bottom, 4)
    }
}

private struct GlanceRowButton: ButtonStyle {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pretendContrast) private var pretendContrast
    private var strong: Bool { pretendContrast || contrast == .increased }

    func makeBody(configuration: Configuration) -> some View {
        Hover { hovering in
            configuration.label
                .contentShape(Rectangle())
                .background {
                    if hovering || configuration.isPressed {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07))
                            .overlay {
                                if strong { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.6)) }
                            }
                    }
                }
        }
    }
}

/// The quiet row at the bottom: there when it's wanted.
private struct GlanceFooterButton: ButtonStyle {
    static let inset = 6.0
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Hover { hovering in
            configuration.label
                .font(.caption)
                .foregroundStyle(enabled && (hovering || configuration.isPressed) ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .opacity(enabled ? 1 : 0.5)
                .padding(.horizontal, Self.inset)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
    }
}

/// The footer's "0.19.0 is out": the one coloured thing down there, so it's seen without shouting.
private struct UpdatePill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hover { hovering in
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                configuration.label
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor.opacity(configuration.isPressed ? 0.75 : hovering ? 0.9 : 1)))
            .contentShape(Capsule())
        }
    }
}

private struct Hover<Content: View>: View {
    @State private var hovering = false
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(hovering).onHover { hovering = $0 }
    }
}

/// What he's busy with, while he is.
private struct WorkRow: View {
    let work: MenuBarView.Work
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(words)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if case .scanning(let done, let total) = work, done > 0, total > 0 {
                ProgressView(value: Double(done), total: Double(total))
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        }
        .controlSize(.small)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var words: String {
        switch work {
        case .scanning(let done, let total): done > 0 ? "Scanning: \(done) of \(total) bins done" : "Scanning…"
        case .collecting: count > 0 ? "Moving \(count.formatted()) item\(count == 1 ? "" : "s") to the Trash…" : "Moving to the Trash…"
        case .emptying: "Emptying the Trash…"
        case .puttingBack: "Putting it back…"
        }
    }
}

/// Over everything while files are dragged over the glance.
private struct DropHint: View {
    let loading: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: loading ? "truck.box" : "bag.badge.plus").font(.title)
            Text(loading ? "The lorry's already loading" : "Drop to put it on the kerb").font(.headline)
            Text(loading ? "Try again in a moment." : "Nothing's moved till you collect.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
        }
        .padding(6)
        .allowsHitTesting(false)
    }
}

/// The status item: the crab, which also lends `openWindow`/`openSettings` to the app so
/// notifications can open the window even when it's never been shown this session.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var app
    private let updater = Updater.shared

    var body: some View {
        let waiting = updater.waitingVersion
        Image(nsImage: CrabIcon.menuBar(wearing: app.model.hat, dot: waiting != nil))
            .accessibilityLabel(waiting.map { "Bin Man, version \($0) is available" } ?? "Bin Man")
            .background(ActionBridge())
    }
}
