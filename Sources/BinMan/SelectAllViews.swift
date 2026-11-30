import AppKit
import BinManCore
import SwiftUI

/// A checkbox that can also be half ticked: AppKit's own, so the dash, the disabled and high-contrast
/// looks, Space, and VoiceOver's "mixed" are the system's. It shows `state` and nothing else: a click
/// only calls `action`.
struct TriStateBox: NSViewRepresentable {
    let state: TickTally.State
    let label: String
    var help = ""
    /// What VoiceOver hears besides.
    var note = ""
    let action: () -> Void

    final class Coordinator: NSObject {
        var action: () -> Void = {}
        var state = NSControl.StateValue.off

        @MainActor @objc func clicked(_ sender: NSButton) {
            // AppKit has moved it on to its own next state; what it shows comes from the kerb.
            sender.state = state
            action()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// SwiftUI makes everything in a list's section heading a heading to VoiceOver. This is a checkbox.
    final class Cell: NSButtonCell {
        /// Its own, because a tooltip on the row around it would speak over it.
        var spokenHelp = ""
        override func accessibilityHelp() -> String? { spokenHelp }
        override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    }

    final class Box: NSButton {
        override class var cellClass: AnyClass? {
            get { Cell.self }
            set {}
        }
    }

    func makeNSView(context: Context) -> Box {
        let button = Box(frame: .zero)
        button.setButtonType(.switch)
        button.title = ""
        button.target = context.coordinator
        button.action = #selector(Coordinator.clicked(_:))
        button.allowsMixedState = true
        button.imagePosition = .imageOnly
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        return button
    }

    func updateNSView(_ button: Box, context: Context) {
        let value: NSControl.StateValue = switch state {
        case .none: .off
        case .some: .mixed
        case .all: .on
        }
        context.coordinator.action = action
        context.coordinator.state = value
        if button.state != value { button.state = value }
        button.isEnabled = context.environment.isEnabled
        button.toolTip = help.isEmpty ? nil : help
        // The cell is what VoiceOver meets.
        button.cell?.setAccessibilityLabel(label)
        (button.cell as? Cell)?.spokenHelp = note.isEmpty ? help : "\(note) \(help)"
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Box, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}

/// The first row of a bin's list: "Select all", with how many and how much. Outside the list, so it
/// stays put while the list scrolls.
struct SelectAllRow: View {
    @Environment(BinManModel.self) private var model
    let items: [ScanItem]
    let category: CleanupCategory
    /// How many of `items` are past the end of a capped list.
    let unlisted: Int
    /// "Moved out": it covers the crumbs, never an app's data.
    let crumbs: Bool

    /// Where a list row's checkbox starts, so this one is right above them (`--ui-smoke` checks).
    static let leading: CGFloat = 16

    var body: some View {
        let tally = model.tally(items, in: category)
        if !tally.isEmpty {
            let go = { model.setAll(tally.clickSelects, items: items, in: category) }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    TriStateBox(state: tally.state, label: tally.spoken(crumbs: crumbs), help: Self.help(tally, crumbs: crumbs),
                                note: SelectAllText.note(unlisted: unlisted, crumbs: crumbs), action: go)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tally.title(crumbs: crumbs))
                            .fontWeight(.medium)
                            .monospacedDigit()
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(SelectAllText.note(unlisted: unlisted, crumbs: crumbs))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    // The checkbox says it all.
                    .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .padding(.leading, Self.leading)
                .padding(.trailing, 16)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
                .onTapGesture { if !model.isBinning, !model.isPuttingOut { go() } }
                .contextMenu {
                    Button("Select all") { model.setAll(true, items: items, in: category) }
                        .disabled(tally.state == .all || model.isBinning)
                    Button("Deselect all") { model.setAll(false, items: items, in: category) }
                        .disabled(tally.ticked == 0 || model.isBinning)
                }
                .help(Self.help(tally, crumbs: crumbs))
                Divider()
            }
            .disabled(model.isBinning || model.isPuttingOut)
        }
    }

    static func help(_ tally: TickTally, crumbs: Bool) -> String {
        if !tally.clickSelects { return "Take \(crumbs ? "these crumbs" : "all of these") off the kerb" }
        return "Put \(crumbs ? "all the crumbs" : "all of these") on the kerb. Nothing moves until you collect."
    }
}

/// The same, only the box, in a section's, project's or removed app's heading.
struct SelectAllBox: View {
    @Environment(BinManModel.self) private var model
    let items: [ScanItem]
    let category: CleanupCategory
    let name: String
    var crumbs = false

    var body: some View {
        let tally = model.tally(items, in: category)
        // Its room stays when there's nothing to tick, so headings line up.
        ZStack {
            if !tally.isEmpty {
                TriStateBox(state: tally.state, label: tally.spoken(of: name, crumbs: crumbs),
                            help: SelectAllRow.help(tally, crumbs: crumbs)) {
                    model.setAll(tally.clickSelects, items: items, in: category)
                }
                .disabled(model.isBinning || model.isPuttingOut)
                // Said outright: AppKit gives the heading stuck to the top another size.
                .controlSize(.regular)
            }
        }
        // As wide as a row's checkbox, so they line up.
        .frame(width: 14)
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
    }
}

// MARK: - Keys

/// The bin list's keyboard: which rows the arrow keys have picked, and whether it has the focus. The
/// list itself has no selection (a click ticks), so this keeps its own.
@MainActor
@Observable
final class BinListKeys {
    fileprivate(set) var focused = false
    private(set) var picked: Set<URL> = []
    /// The row to keep in sight.
    private(set) var cursor: URL?
    @ObservationIgnored private var anchor: URL?
    /// Where a shift-click's range starts.
    @ObservationIgnored var lastTicked: URL?

    func reset() {
        if !picked.isEmpty { picked = [] }
        if cursor != nil { cursor = nil }
        anchor = nil
        lastTicked = nil
    }

    /// `--render-select`: as if the list had the keyboard.
    func showFocusedForRender() { focused = true }

    /// The arrow keys. `extending` (Shift) keeps the other end where it was.
    func move(by step: Int, extending: Bool, in rows: [ScanItem]) {
        guard !rows.isEmpty else { return }
        let next: Int
        if let here = rows.firstIndex(where: { $0.url == cursor }) {
            next = min(max(here + step, 0), rows.count - 1)
        } else {
            next = step > 0 ? 0 : rows.count - 1
        }
        cursor = rows[next].url
        if extending, let from = rows.firstIndex(where: { $0.url == anchor }) {
            picked = Set(rows[min(from, next)...max(from, next)].map(\.url))
        } else {
            anchor = cursor
            picked = [rows[next].url]
        }
    }
}

/// Takes the keyboard for the bin list: when it's clicked, or when focus lands on it. Clicks go
/// straight through. Its own view because AppKit's list answers Select All itself, to mean its own
/// selection; here it means the checkboxes.
struct BinListKeyCatcher: NSViewRepresentable {
    let model: BinManModel

    func makeNSView(context: Context) -> BinListKeyView {
        let view = BinListKeyView()
        view.model = model
        return view
    }

    func updateNSView(_ view: BinListKeyView, context: Context) { view.model = model }

    static func dismantleNSView(_ view: BinListKeyView, coordinator: ()) { view.stop() }
}

final class BinListKeyView: NSView, NSUserInterfaceValidations {
    weak var model: BinManModel?
    private var watch: NSKeyValueObservation?
    private var clicks: Any?

    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard let window else { return }
        // Focus that lands on the list itself (Tab, or a click AppKit gave it) comes here.
        watch = window.observe(\.firstResponder) { [weak self] window, _ in
            MainActor.assumeIsolated {
                guard let table = window.firstResponder as? NSTableView else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.takeOver(from: table) } }
            }
        }
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.noteClick(event) }
            return event
        }
    }

    func stop() {
        watch = nil
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
    }

    private func takeOver(from table: NSTableView) {
        guard let window, window.firstResponder === table, table.visibleRect.intersects(table.convert(bounds, from: self)) else { return }
        window.makeFirstResponder(self)
    }

    private func noteClick(_ event: NSEvent) {
        guard let window, event.window === window, window.attachedSheet == nil, window.firstResponder !== self,
              bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        // Someone part-way through typing keeps the keyboard, as on the street.
        if let text = window.firstResponder as? NSTextView, !text.string.isEmpty { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
            guard let self, self.window === window else { return }
            window.makeFirstResponder(self)
        } }
    }

    override func becomeFirstResponder() -> Bool {
        model?.listKeys.focused = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        model?.listKeys.focused = false
        return true
    }

    // MARK: Select All

    override func selectAll(_ sender: Any?) { model?.selectAllListed(true) }
    @objc func deselectAll(_ sender: Any?) { model?.selectAllListed(false) }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(selectAll(_:)): model?.canSelectAll(true) ?? false
        case #selector(deselectAll(_:)): model?.canSelectAll(false) ?? false
        default: true
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⇧⌘A, should the menu not have caught up with the focus yet.
        guard window?.firstResponder === self, event.charactersIgnoringModifiers?.lowercased() == "a",
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift] else {
            return super.performKeyEquivalent(with: event)
        }
        deselectAll(nil)
        return true
    }

    // MARK: Arrows and Space

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty, let model, !model.game.isUp else {
            return super.keyDown(with: event)
        }
        let shift = event.modifierFlags.contains(.shift)
        func rows() -> [ScanItem] { model.selectedResult?.listedRows(limit: DetailView.rowLimit) ?? [] }
        switch event.keyCode {
        case 125: model.listKeys.move(by: 1, extending: shift, in: rows())
        case 126: model.listKeys.move(by: -1, extending: shift, in: rows())
        case 49 where !event.isARepeat && !model.listKeys.picked.isEmpty:
            let picked = model.listKeys.picked
            model.toggle(rows: rows().filter { picked.contains($0.url) })
        // Page Up, Page Down, Home and End scroll, as they do in any list.
        case 116, 121, 115, 119:
            if let list { list.keyDown(with: event) } else { super.keyDown(with: event) }
        default: super.keyDown(with: event)
        }
    }

    /// The list this sits behind.
    private var list: NSScrollView? {
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.documentView is NSTableView,
               scroll.convert(scroll.bounds, to: nil).intersects(convert(bounds, to: nil)) { return scroll }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return window?.contentView.flatMap(find)
    }
}

/// Edit › Deselect All, beside the system's Select All. On only while the bin list has the keyboard,
/// so a text field's own keys are left alone.
struct DeselectAllMenuItem: View {
    @FocusedValue(\.binListHasKeyboard) private var on

    var body: some View {
        Button("Deselect All") {
            NSApp.sendAction(#selector(BinListKeyView.deselectAll(_:)), to: nil, from: nil)
        }
        .keyboardShortcut("a", modifiers: [.command, .shift])
        .disabled(on != true)
    }
}

extension FocusedValues {
    /// The window in front has its keyboard in the bin list.
    @Entry var binListHasKeyboard: Bool?
}

extension NSEvent {
    /// Shift was held for the click being handled now.
    @MainActor static var isShiftClick: Bool {
        guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
        return event.modifierFlags.contains(.shift)
    }
}
