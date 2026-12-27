import AppKit
import BinManCore
import SwiftUI
import UniformTypeIdentifiers

/// The weigh-in, in place of a bin's list below the street: what's eating the disk, biggest first.
/// Not a bin: it says where the space went and never what should go.
struct SurveyPanel: View {
    @Environment(SurveyStore.self) private var survey
    @Environment(BinManModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SurveyHeader()
                .padding(16)
            Divider()
            if survey.hasResults {
                SurveyCrumbs()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                Divider()
                SurveyList()
            } else {
                SurveyIntro()
            }
        }
        // What may be put out changes as the kerb and the keep list do.
        .onChange(of: model.kerb.kerb.items) { survey.refreshDetails() }
        .onChange(of: model.kerb.keep) { survey.refreshDetails() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("survey-panel")
    }
}

/// Figures at the top: his line, where it goes, and the reckoning.
private struct SurveyHeader: View {
    @Environment(SurveyStore.self) private var survey

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("The weigh-in").font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                status
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if survey.isWalking {
                    Button("Stop") { survey.stop() }
                        .controlSize(.small)
                        .help("Stop here and keep what he's weighed so far")
                } else if survey.hasResults {
                    Button("Weigh again") { survey.start() }
                        .controlSize(.small)
                        .disabled(survey.isBlocked)
                        .help("Start again from scratch")
                }
                Button("Back to the bins") { survey.panelOpen = false }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                    .help("Close the weigh-in (Esc). Results stay until you quit.")
            }
            .fixedSize(horizontal: false, vertical: true)
            Label {
                Text("“\(survey.line)”").italic()
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                // He only moves while he's weighing (a still picture with Reduce Motion).
                CrabView(mood: survey.isWalking ? .scanning : .idle, still: !survey.isWalking, roomForProps: false)
                    .frame(width: 24, height: 16)
                    .accessibilityHidden(true)
            }
            .font(.callout)
            .accessibilityIdentifier("survey-line")
            if survey.isWalking {
                SurveyProgressLine(progress: survey.progress)
            } else if survey.hasResults {
                if let home = survey.folder, home.path.isEmpty, !home.rows.isEmpty {
                    Text(Voice.WeighIn.whereItGoes(total: home.bytes, top: home.rows.filter(\.isItem).prefix(3).map { (survey.title($0), $0.bytes) }))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("survey-where")
                }
                if let reckoning = survey.reckoning, survey.path.isEmpty { ReckoningLine(reckoning: reckoning, partial: survey.progress.isPartial) }
            }
        }
    }

    @ViewBuilder private var status: some View {
        let p = survey.progress
        if p.isWalking {
            Text("Weighing…")
        } else if p.isOver, let ended = p.endedAt {
            HStack(spacing: 5) {
                if p.isPartial {
                    Label { Text("Partial").fontWeight(.medium).foregroundStyle(.primary) } icon: {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    }
                    .labelStyle(.titleAndIcon)
                    Text("·")
                }
                Text("As of \(ended, format: .dateTime.hour().minute())")
                Text("· took \(SurveyText.duration(p.duration ?? 0))")
                if survey.isStale {
                    Text("· the disk's changed since").foregroundStyle(.primary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// How it's going: a count, the running total, and the folder he's in.
private struct SurveyProgressLine: View {
    let progress: SurveyProgress

    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text("\(progress.files.formatted()) files, \(progress.bytes.bytesString) so far")
                .monospacedDigit()
                .fixedSize()
            Text("in \(SurveyText.shown(progress.current))")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.callout)
        .frame(height: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weighing: \(progress.files.formatted()) files, \(progress.bytes.bytesString) so far")
        .accessibilityIdentifier("survey-progress")
    }
}

/// What the disk says against what he found. The rest is split up at the foot of the list
/// (`RestLines`) when macOS gives figures for it, and named here when it doesn't.
private struct ReckoningLine: View {
    @Environment(SurveyStore.self) private var survey
    let reckoning: SurveyReckoning
    let partial: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PixelBar(fraction: reckoning.used > 0 ? Double(min(reckoning.found, reckoning.used)) / Double(reckoning.used) : 0, height: 10)
                .accessibilityHidden(true)
            Text(words)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !reckoning.lines.isEmpty, survey.folder?.rows.isEmpty == false {
                Button("What's the rest?") { survey.showRest() }
                    .buttonStyle(.link)
                    .foregroundStyle(.link)
                    .font(.callout)
                    .help("Go to the foot of the list, where he splits it up")
                    .accessibilityIdentifier("survey-show-rest")
            }
        }
        .help(Voice.WeighIn.upTo)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("survey-reckoning")
    }

    private var words: String {
        let used = "The disk says \(reckoning.used.bytesString) is used. "
        let found = "He \(partial ? "weighed" : "found") up to \(reckoning.found.bytesString) in your home\(partial ? " before stopping" : "")."
        guard let rest = reckoning.rest else {
            return used + found + " That's more than the disk says, because copies that share storage are counted in full."
        }
        if !reckoning.lines.isEmpty { return used + found + " The other \(rest.bytesString) is outside it, or somewhere he didn't \(partial ? "get to" : "look")." }
        return used + found + " The other \(rest.bytesString) is macOS, other users, snapshots, space macOS can clear by itself, and anything he didn't \(partial ? "get to" : "look in")."
    }
}

// MARK: - Before the first one

/// What it does, what macOS might ask, and what he keeps out of: said before anything is walked.
private struct SurveyIntro: View {
    @Environment(SurveyStore.self) private var survey

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(Voice.WeighIn.what)
                    .fixedSize(horizontal: false, vertical: true)
                point("hand.raised", survey.hasFullDiskAccess ? Voice.WeighIn.promptsWithAccess : Voice.WeighIn.promptsWithoutAccess)
                point("lock", Voice.WeighIn.privacy)
                point("scalemass", Voice.WeighIn.upTo)
                HStack(spacing: 10) {
                    Button("Start the weigh-in") { survey.start() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(survey.isBlocked)
                    if !survey.hasFullDiskAccess {
                        Button("Full Disk Access settings…") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                            .help("Optional. Lets him weigh other apps' containers too.")
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("survey-intro")
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

// MARK: - Where you are

/// Home › Library › Developer, each a way back, and this folder's total.
private struct SurveyCrumbs: View {
    @Environment(SurveyStore.self) private var survey

    var body: some View {
        HStack(spacing: 4) {
            Button { survey.goUp() } label: {
                Image(systemName: "chevron.up").frame(width: 14)
            }
            .buttonStyle(.borderless)
            .disabled(survey.path.isEmpty)
            .help("Up one folder (⌘↑)")
            .accessibilityLabel("Up one folder")
            Divider().frame(height: 12).padding(.horizontal, 3)
            crumbs
                .layoutPriority(-1)
            Spacer(minLength: 8)
            if let folder = survey.folder {
                Text(folder.bytes.sizeLabel)
                    .monospacedDigit()
                    .fixedSize()
                    .accessibilityLabel("This folder: \(folder.bytes.sizeLabel)")
            }
        }
        .font(.callout)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("survey-crumbs")
    }

    /// The whole path when it fits, then the last three, then just here.
    private var crumbs: some View {
        ViewThatFits(in: .horizontal) {
            trail(from: 0)
            if survey.path.count > 3 { trail(from: survey.path.count - 3) }
            if survey.path.count > 2 { trail(from: survey.path.count - 2) }
            Text(survey.path.last ?? "Home").fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
        }
    }

    private func trail(from start: Int) -> some View {
        HStack(spacing: 4) {
            crumb("Home", depth: 0)
            if start > 0 {
                separator
                Text("…").foregroundStyle(.tertiary).help(survey.path.prefix(start).joined(separator: " › "))
            }
            ForEach(Array(survey.path.enumerated().dropFirst(start)), id: \.offset) { index, name in
                separator
                crumb(name, depth: index + 1)
            }
        }
        .fixedSize()
    }

    private var separator: some View {
        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).accessibilityHidden(true)
    }

    @ViewBuilder private func crumb(_ name: String, depth: Int) -> some View {
        if depth == survey.path.count {
            Text(name).fontWeight(.semibold)
                .accessibilityLabel("\(name), showing")
        } else {
            Button(name) { survey.open(Array(survey.path.prefix(depth))) }
                .buttonStyle(.link)
                .accessibilityLabel("Back to \(name)")
        }
    }
}

// MARK: - The rows

private struct SurveyList: View {
    @Environment(SurveyStore.self) private var survey
    @FocusState private var focused: Bool

    /// In and out with the arrows. An outline keeps the arrow keys (and ⌘ with them) to itself, so
    /// these are key equivalents, and they only exist while the list has the keyboard: the composer
    /// and the transcript use the same ones.
    private var keys: some View {
        Group {
            Button("Out") { survey.goUp() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Up a folder") { survey.goUp() }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("In") { survey.drillIntoSelection() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Into the folder") { survey.drillIntoSelection() }.keyboardShortcut(.downArrow, modifiers: .command)
        }
        .disabled(!focused)
        .focusable(false)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The arrows work straight away, and carry on after looking inside something. Never taken from
    /// someone typing.
    private func takeFocus() {
        if NSApp.keyWindow?.firstResponder is NSText { return }
        focused = true
    }

    var body: some View {
        @Bindable var survey = survey
        let rows = survey.folder?.rows ?? []
        if rows.isEmpty, !survey.isWalking || survey.folder?.isMeasuring == false {
            ContentUnavailableView {
                Label(survey.path.isEmpty ? "Nothing to weigh" : "Empty", systemImage: "scalemass")
            } description: {
                Text(survey.path.isEmpty ? "Nothing in your home that he can look in takes up any room." : "There's nothing in this folder.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("survey-empty")
        } else if rows.isEmpty {
            ContentUnavailableView {
                Label("Getting the scales out", systemImage: "scalemass")
            } actions: {
                ProgressView().controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let biggest = rows.lazy.filter(\.isItem).map(\.bytes).max() ?? 1
            ScrollViewReader { scroller in
            List(selection: $survey.selection) {
                if survey.path.suffix(1) == ["Devices"], survey.path.contains("CoreSimulator") {
                    SimulatorNote()
                        .selectionDisabled()
                        .listRowSeparator(.hidden)
                }
                ForEach(rows) { row in
                    SurveyRowView(row: row, biggest: biggest, detail: survey.details[row.path])
                        .tag(row.id)
                        .selectionDisabled(!row.isItem)
                }
                if survey.path.isEmpty, let reckoning = survey.reckoning, !reckoning.lines.isEmpty {
                    RestLines(reckoning: reckoning, partial: survey.progress.isPartial)
                        .id(RestLines.id)
                        .selectionDisabled()
                        .listRowSeparator(.hidden)
                }
                if survey.path.isEmpty, survey.progress.isOver {
                    AccessNote(progress: survey.progress)
                        .selectionDisabled()
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.inset)
            .focused($focused)
            .onAppear { takeFocus() }
            .onChange(of: survey.path) { takeFocus() }
            .onKeyPress(.return) { survey.drillIntoSelection(); return .handled }
            .background { keys }
            .accessibilityIdentifier("survey-list")
            .onChange(of: survey.restAsked) { scroller.scrollTo(RestLines.id, anchor: .top) }
            }
        }
    }
}

/// One lump: what it is, how big, and what can be done about it.
struct SurveyRowView: View {
    @Environment(SurveyStore.self) private var survey
    let row: SurveyRow
    let biggest: Int64
    let detail: SurveyStore.Detail?
    @State private var hovering = false

    private var active: Bool { hovering || survey.selection == row.id }

    var body: some View {
        if row.isItem { item } else { SurveyAsideRow(row: row, floor: survey.folder?.floor ?? 1_000_000) }
    }

    private var item: some View {
        HStack(alignment: .top, spacing: 10) {
            icon
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    name
                    if detail?.verdict == .out { tag("On the kerb", "shippingbox") }
                    if detail?.isKept == true { tag("Kept", "hand.raised") }
                    Spacer(minLength: 8)
                    if row.isMeasuring { ProgressView().controlSize(.mini).accessibilityLabel("Still weighing") }
                    Text(size)
                        .monospacedDigit()
                        .foregroundStyle(row.bytes == 0 ? .secondary : .primary)
                        .fixedSize()
                }
                PixelBar(fraction: biggest > 0 ? Double(row.bytes) / Double(biggest) : 0, unsure: row.isMeasuring || row.isPartial)
                    .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    caption
                    Spacer(minLength: 8)
                    actions
                }
                .font(.caption)
                .frame(minHeight: 20)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .opacity(row.canDrillIn ? 1 : 0)
                .padding(.top, 5)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .simultaneousGesture(TapGesture(count: 2).onEnded { survey.drillIn(row) })
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spoken)
        .accessibilityActions { menu }
    }

    /// Folders open with a click on their name; everything else is just called what it's called.
    @ViewBuilder private var name: some View {
        let title = survey.title(row)
        if row.canDrillIn {
            Button { survey.drillIn(row) } label: {
                Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    .underline(hovering, pattern: .solid, color: .secondary)
            }
            .buttonStyle(.plain)
            .help("Look inside \(title)")
            .accessibilityLabel("Look inside \(title), \(row.bytes.sizeLabel)")
        } else {
            Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .accessibilityLabel("\(title), \(row.bytes.sizeLabel)")
        }
    }

    private var size: String {
        // Nothing weighed, only places he keeps out of: not "Empty", which would be a lie.
        if row.bytes == 0, row.isMeasuring { return "Weighing" }
        if row.bytes == 0, row.privateInside + row.notLookedInside > 0 { return "Not measured" }
        return row.bytes.sizeLabel + (row.isMeasuring || row.isPartial || row.notLookedInside > 0 || row.privateInside > 0 ? "+" : "")
    }

    @ViewBuilder private var icon: some View {
        if row.kind == .folder, row.simulator == nil {
            Image(nsImage: NSWorkspace.shared.icon(for: UTType.folder)).resizable()
        } else if row.simulator != nil {
            Image(systemName: deviceSymbol).font(.system(size: 16)).foregroundStyle(.secondary)
        } else {
            // By type, not by looking at the file.
            Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: (row.name as NSString).pathExtension) ?? .data)).resizable()
        }
    }

    private var deviceSymbol: String {
        let name = row.simulator?.name.lowercased() ?? "", runtime = row.simulator?.runtime ?? ""
        if runtime.hasPrefix("visionOS") { return "visionpro" }
        if runtime.hasPrefix("watchOS") { return "applewatch" }
        if runtime.hasPrefix("tvOS") { return "appletv" }
        return name.contains("ipad") ? "ipad" : "iphone"
    }

    private func tag(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption2)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().strokeBorder(.tertiary))
            .fixedSize()
    }

    private var caption: some View {
        HStack(spacing: 5) {
            Text(words)
                .foregroundStyle(survey.noted.contains(row.path) && detail?.verdict == .out ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(words)
            if let bin = detail?.bin {
                Button("Show in \(bin.shortName)") { survey.showBin(bin) }
                    .buttonStyle(.link)
                    .fixedSize()
                    .help("The \(bin.name) bin looks after this")
                    .accessibilityLabel("Show in the \(bin.name) bin")
            }
        }
    }

    private var words: String {
        if survey.noted.contains(row.path), detail?.verdict == .out {
            return "\(Voice.WeighIn.note) Nothing moves until you collect."
        }
        var parts: [String] = []
        if let device = row.simulator {
            if let runtime = device.runtime { parts.append(runtime) }
            parts.append(device.lastBooted.map { "Last started \($0.formatted(.relative(presentation: .named)))" } ?? "No record of being started")
        } else if let place = detail?.place {
            parts.append(place.note)
        } else if row.kind == .file {
            if let modified = row.modified { parts.append("Changed \(modified.formatted(.relative(presentation: .named)))") }
        } else {
            parts.append("\(row.files.formatted()) file\(row.files == 1 ? "" : "s")")
        }
        if row.privateInside > 0 { parts.append("\(row.privateInside) private place\(row.privateInside == 1 ? "" : "s") inside, not looked in") }
        if row.notLookedInside > 0 { parts.append("\(row.notLookedInside) place\(row.notLookedInside == 1 ? "" : "s") inside he couldn't look in") }
        if row.cloudInside > 0 { parts.append("\(row.cloudInside.formatted()) in the cloud, taking no room here") }
        if row.isPartial { parts.append("stopped before it was all weighed") }
        if parts.count > 1, parts[0].hasSuffix(".") { parts[0].removeLast() }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var actions: some View {
        if survey.checking.contains(row.path) {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("Checking…").foregroundStyle(.secondary)
            }
            .fixedSize()
        } else if active {
            HStack(spacing: 6) {
                Button { survey.showInFinder(row) } label: { Label("Show in Finder", systemImage: "folder") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
                if detail?.isKept != true {
                    Button { survey.keep(row) } label: { Label("Keep this", systemImage: "hand.raised") }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(survey.isBlocked)
                        .help("Keep this and never suggest it")
                }
                switch detail?.verdict {
                case .allowed?:
                    Button("Put out") { survey.putOut(row) }
                        .disabled(survey.isBlocked)
                        .help("Put it on the kerb. Nothing moves until you collect.\(detail?.bin == nil ? " \(Voice.WeighIn.note)" : "")")
                case .out?:
                    Button("Take back in") { survey.takeIn(row) }
                        .disabled(survey.isBlocked)
                        .help("Take it off the kerb")
                case .refused(let why)?:
                    // No button; the reason, on hover.
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                        .help(why)
                        .accessibilityLabel("Can't be put out. \(why)")
                case nil:
                    EmptyView()
                }
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    @ViewBuilder private var menu: some View {
        if row.canDrillIn { Button("Look inside") { survey.drillIn(row) } }
        Button("Show in Finder") { survey.showInFinder(row) }
        if let bin = detail?.bin { Button("Show in the \(bin.name) bin") { survey.showBin(bin) } }
        switch detail?.verdict {
        case .allowed?: Button("Put out") { survey.putOut(row) }.disabled(survey.isBlocked)
        case .out?: Button("Take back in off the kerb") { survey.takeIn(row) }.disabled(survey.isBlocked)
        default: EmptyView()
        }
        if detail?.isKept != true { Button("Keep this") { survey.keep(row) }.disabled(survey.isBlocked) }
    }

    private var spoken: String {
        var parts = ["\(survey.title(row)), \(size)"]
        if detail?.verdict == .out { parts.append("on the kerb") }
        if detail?.isKept == true { parts.append("kept") }
        if row.isMeasuring { parts.append("still weighing") }
        parts.append(words)
        if let why = detail?.verdict.reason, !why.isEmpty { parts.append("Can't be put out: \(why)") }
        return parts.joined(separator: ". ")
    }
}

/// The lines that aren't one thing: the small stuff, the cloud, and what he didn't look in.
private struct SurveyAsideRow: View {
    let row: SurveyRow
    let floor: Int64

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(.tertiary)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(size)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            Color.clear.frame(width: 8, height: 1)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch row.kind {
        case .privatePlaces: "lock"
        case .cloudFiles, .notLooked(.cloud): "cloud"
        case .notLooked(.otherVolume): "externaldrive"
        case .notLooked: "lock.shield"
        default: "circle.grid.3x3"
        }
    }

    private var title: String {
        let n = row.files.formatted()
        switch row.kind {
        case .smaller: return "\(n) smaller thing\(row.files == 1 ? "" : "s")"
        case .cloudFiles: return "\(n) file\(row.files == 1 ? "" : "s") kept in the cloud"
        case .privatePlaces: return "Private, not looked in"
        default: return row.name
        }
    }

    private var explanation: String {
        switch row.kind {
        case .smaller: return "Too small for a line each (under \(floor.bytesString)), or too many."
        case .cloudFiles: return "Taking no room here. He doesn't download anything."
        case .privatePlaces: return "\(row.files) place\(row.files == 1 ? "" : "s"). Weighing them would mean listing what's inside."
        case .notLooked(let why): return why.explanation
        default: return ""
        }
    }

    private var size: String {
        switch row.kind {
        case .smaller: row.bytes.sizeLabel
        case .cloudFiles: "Nothing here"
        default: "Not measured"
        }
    }
}

/// Below home's lumps: what the disk holds that isn't in them. Figures for whole volumes, to read and
/// nothing else: there's nothing here to look inside or put out.
struct RestLines: View {
    static let id = "survey-rest"
    let reckoning: SurveyReckoning
    let partial: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("The rest").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text((reckoning.rest ?? 0).bytesString).font(.headline).monospacedDigit()
            }
            ForEach(reckoning.lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Voice.WeighIn.restTitle(line.kind))
                        Text(Voice.WeighIn.restNote(line.kind, partial: partial))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Text(line.bytes.bytesString).monospacedDigit().fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let system = reckoning.system {
                    if system.clearable >= 100_000_000 { Text(Voice.WeighIn.clearable(system.clearable)) }
                    if let count = system.snapshots, count > 0 { Text(Voice.WeighIn.snapshots(count)) }
                }
                Text(Voice.WeighIn.systemData)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("survey-rest")
    }
}

/// At the foot of home's list: what wasn't looked in, and what Full Disk Access would change.
private struct AccessNote: View {
    let progress: SurveyProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if progress.fullDiskAccessCount > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lock.shield").accessibilityHidden(true)
                    Text("\(progress.fullDiskAccessCount) place\(progress.fullDiskAccessCount == 1 ? "" : "s") not looked in, counted as nothing. Full Disk Access would let him weigh most of them.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open System Settings") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                        .buttonStyle(.link)
                        .foregroundStyle(.link)
                        .fixedSize()
                }
                .accessibilityIdentifier("survey-access")
            }
            if progress.privatePlaces > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lock").accessibilityHidden(true)
                    Text("\(progress.privatePlaces) private place\(progress.privatePlaces == 1 ? "" : "s") not looked in, whatever the access: \(progress.privateWhys.sorted().joined(separator: ", ")).")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("survey-private")
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "scalemass").accessibilityHidden(true)
                Text(Voice.WeighIn.upTo).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.vertical, 6)
    }
}

/// Above the simulators: how to remove one properly.
private struct SimulatorNote: View {
    @Environment(SurveyStore.self) private var survey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "hammer").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(Voice.WeighIn.simulators)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") {
                Button("Open Xcode") { NSWorkspace.shared.open(xcode) }
                    .controlSize(.small)
                    .fixedSize()
            } else if let folder = survey.folder {
                Button("Show in Finder") { NSWorkspace.shared.open(folder.url) }
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .font(.callout)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("survey-simulators")
    }
}

// MARK: - Pieces

extension EnvironmentValues {
    /// Renders: an offscreen window's appearance doesn't set `colorSchemeContrast`, so it's said here.
    @Entry var highContrastRender = false
}

/// A plain bar made of blocks, like everything else he draws. Nothing moves in it.
struct PixelBar: View {
    let fraction: Double
    /// Still being weighed, or never finished: every other block is hollow.
    var unsure = false
    var height: Double = 8

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.highContrastRender) private var highContrastRender

    private var increased: Bool { systemContrast == .increased || highContrastRender }

    private static let block = 6.0, gap = 1.0

    var body: some View {
        Canvas { ctx, size in
            let surface = CanvasSurface(ctx: ctx)
            let step = Self.block + Self.gap
            let count = max(1, Int((Double(size.width) + Self.gap) / step))
            let share = min(1, max(0, fraction))
            // Anything at all gets a block.
            let filled = share > 0 ? max(1, Int((share * Double(count)).rounded())) : 0
            for i in 0..<count {
                let rect = CGRect(x: Double(i) * step, y: 0, width: Self.block, height: Double(size.height))
                let solid = i < filled
                if solid, unsure, i % 2 == 1 {
                    surface.fill(rect, fill.opacity(0.45))
                } else {
                    surface.fill(rect, solid ? fill : track)
                }
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
    }

    private var fill: Color {
        if increased { return .primary }
        return scheme == .dark ? PixelCrab.Tone.light.color : PixelCrab.Tone.shell.color
    }

    private var track: Color { Color.primary.opacity(increased ? 0.16 : 0.07) }
}

enum SurveyText {
    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        if s < 1 { return "under a second" }
        if s < 90 { return "\(s) second\(s == 1 ? "" : "s")" }
        return "\(s / 60) min \(s % 60) s"
    }

    /// "~/Library/Developer/…": where he is, without the whole depth of it.
    static func shown(_ path: String) -> String {
        let full = ContentViewText.display(path)
        if full == AppPaths.home.path { return "~" }
        let parts = full.split(separator: "/")
        return parts.count > 4 ? parts.prefix(4).joined(separator: "/") + "/…" : full
    }
}
