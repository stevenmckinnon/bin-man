import BinManCore
import SwiftUI

struct ContentView: View {
    @Environment(BinManModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(ChatStore.self) private var chat
    @Environment(MemoryStore.self) private var memory
    @Environment(SurveyStore.self) private var survey
    @State private var confirmCollect = false
    @State private var confirmEmptyTrash = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var chat = chat
        // While Bin Run is up, the real work below the street waits: nothing to tick, drop or collect.
        let gameUp = model.game.isUp
        ChatSplit(open: $chat.paneOpen) {
            VStack(spacing: 0) {
                StreetView()
                    .overlay(alignment: .topTrailing) {
                        if let award = model.newTrophy {
                            TrophyToast(award: award)
                                .padding(.top, 70)
                                .padding(.trailing, 14)
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }
                    }
                    .overlay(alignment: findOnLeft ? .leading : .trailing) {
                        // On the other side of the street from him, so you can see him holding it up.
                        if let find = model.find, app.welcomeStep == nil, !gameUp {
                            RummageCard(find: find)
                                .padding(findOnLeft ? .leading : .trailing, 14)
                                .padding(.top, 44)
                                .transition(.move(edge: findOnLeft ? .leading : .trailing).combined(with: .opacity))
                        }
                    }
                    .overlay {
                        if let step = app.welcomeStep {
                            ZStack {
                                Color.black.opacity(0.25)
                                WelcomeView(step: step)
                            }
                            .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.find)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.newTrophy)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: app.welcomeStep)
                Divider()
                Group {
                    // The Memory panel takes the bin list's place; it isn't a bin.
                    if memory.panelOpen {
                        MemoryPanel()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if survey.panelOpen {
                        SurveyPanel()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        DetailView(confirmEmptyTrash: $confirmEmptyTrash)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    KerbBar(confirm: $confirmCollect)
                }
                .disabled(gameUp)
                .opacity(gameUp ? 0.55 : 1)
            }
        } side: {
            ChatPanel()
                .disabled(gameUp)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 10) {
                    if let disk = model.disk {
                        DiskGauge(disk: disk)
                            .disabled(gameUp)
                    }
                    if app.settings.memory.showGauge {
                        MemoryGauge()
                    }
                }
            }
            ToolbarItemGroup {
                Button {
                    Task { await model.scan() }
                } label: {
                    Label("Scan", systemImage: "magnifyingglass")
                }
                .disabled(model.isScanning || model.isBinning || gameUp)
                .help("Scan again (⌘R)")

                Button {
                    model.putOutEverythingSafe()
                } label: {
                    Label("Put out everything safe", systemImage: "checkmark.circle")
                }
                .disabled(model.results.isEmpty || model.isBinning || gameUp)
                .help("Put everything that's safe to bin on the kerb. Nothing moves until you collect.")

                Button {
                    app.toggleWeighIn()
                } label: {
                    Label("What's eating my disk?", systemImage: "scalemass")
                }
                .disabled(gameUp || app.welcomeStep != nil)
                .help(survey.panelOpen ? "Back to the bins (⌘D)" : "The weigh-in: what's eating my disk? (⌘D)")

                Button {
                    chat.paneOpen.toggle()
                } label: {
                    Label(chat.paneOpen ? "Hide the Bin Man" : "Ask the Bin Man", systemImage: "sidebar.right")
                }
                .help(chat.paneOpen ? "Hide the chat (⌘/)" : "Ask the Bin Man (⌘/)")
            }
        }
        .confirmationDialog(CollectConfirmation.title(model.kerb.kerb), isPresented: $confirmCollect) {
            Button(CollectConfirmation.confirm) {
                Task { await model.collect() }
            }
        } message: {
            Text(CollectConfirmation.message)
        }
        .confirmationDialog(emptyTrashTitle, isPresented: $confirmEmptyTrash) {
            Button("Empty Trash", role: .destructive) {
                Task { await model.emptyTrash() }
            }
        } message: {
            Text("These are deleted for good. They can't be put back.")
        }
        .focusedSceneValue(\.binListHasKeyboard, model.listKeys.focused)
        .environment(\.animationsPaused, !model.streetVisible)
        .background(WindowReader { app.attachMainWindow($0) })
        .background(ActionBridge())
        .task {
            await model.launch()
        }
        // "Collect now, then" from his replies: the same question as the button.
        .onChange(of: model.collectRequested) {
            if !model.kerb.kerb.isEmpty, !model.isBinning, !model.game.isUp { confirmCollect = true }
        }
        // Picking a bin (on the street or by its label) goes back to the bins.
        .onChange(of: model.selectedCategoryID) { memory.panelOpen = false }
        .onChange(of: model.binChosen) { survey.panelOpen = false; memory.panelOpen = false }
        .onChange(of: memory.panelOpen) { if memory.panelOpen { survey.panelOpen = false } }
        // The uninstall card: dropped app, File › Uninstall an App…, or the menu bar.
        .sheet(item: Binding(get: { model.uninstall }, set: { if $0 == nil { model.dismissUninstall() } })) { session in
            UninstallCard(session: session).environment(model)
        }
        // The game won't start over one of these questions.
        .onChange(of: confirmCollect || confirmEmptyTrash || model.uninstall != nil) { _, open in model.confirmationOpen = open }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.windowBecameActive() }
        }
    }

    /// He works beside the selected bin; the find card goes on the far side.
    private var findOnLeft: Bool {
        guard let index = model.bins.firstIndex(where: { $0.id == model.selectedCategoryID }) else { return false }
        return Double(index) >= Double(model.bins.count) / 2
    }

    private var emptyTrashTitle: String {
        let trash = model.trashResult
        let count = trash?.items.count ?? 0
        return "Empty the Trash? \(count) item\(count == 1 ? "" : "s"), \((trash?.totalBytes ?? 0).bytesString)"
    }
}

/// Free space, tucked into the toolbar. A click opens the weigh-in (and another goes back).
private struct DiskGauge: View {
    @Environment(AppModel.self) private var app
    @Environment(SurveyStore.self) private var survey
    let disk: DiskStats

    var body: some View {
        Button {
            app.toggleWeighIn()
        } label: {
            HStack(spacing: 8) {
                ProgressView(value: disk.usedFraction)
                    .tint(disk.usedFraction > 0.9 ? .red : disk.usedFraction > 0.75 ? .orange : .accentColor)
                    .frame(width: 90)
                    // Only a picture: the whole thing is one button, to a click and to VoiceOver (which
                    // otherwise takes the bar for what this is, and offers nothing to press).
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                Text("\(disk.available.bytesString) free")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                if survey.panelOpen { RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(disk.used.bytesString) used of \(disk.total.bytesString). \(survey.panelOpen ? "Click to go back to the bins." : "Click to see what's eating it.")")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { app.toggleWeighIn() }
        .accessibilityLabel("\(disk.available.bytesString) free of \(disk.total.bytesString)")
        .accessibilityHint(survey.panelOpen ? "Goes back to the bins" : "Shows what's eating the disk")
        .accessibilityIdentifier("disk-gauge")
    }
}

private struct SafetyTag: View {
    let safety: Safety

    var color: Color {
        switch safety {
        case .safe: .green
        case .review: .orange
        case .caution: .red
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(safety.label)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Detail

struct DetailView: View {
    /// Rows listed per bin or section, biggest first. A folder of 50,000 log files is not 50,000
    /// decisions, and SwiftUI's list runs out of room long before that; "Select all" still
    /// covers everything.
    static let rowLimit = 500

    @Environment(BinManModel.self) private var model
    @Binding var confirmEmptyTrash: Bool
    // Chosen once, so the line doesn't change every time the view redraws.
    @State private var pickLine = Voice.pickABinBody
    @State private var emptyLine = Voice.nothingToBin()

    private var isMovedOut: Bool { model.selectedCategoryID == CleanupCategory.movedOutID }
    private var isProjects: Bool { model.selectedCategoryID == CleanupCategory.projectsID }

    var body: some View {
        if let result = model.selectedResult {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(result.category.name).font(.title2.weight(.semibold))
                        SafetyTag(safety: result.category.safety)
                        Spacer()
                        Text(result.totalBytes.sizeLabel)
                            .font(.title3.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(result.category.detail)
                        .foregroundStyle(.secondary)
                    if let growth = model.scanChanges?.growth(ofBin: result.category.id) {
                        Label(growth.line { model.names.name(ofPath: $0)?.title }, systemImage: "arrow.up.right")
                            .font(.callout.weight(.medium))
                            .help("Compared with the scan \(growth.days == 1 ? "a day" : "\(growth.days) days") before the latest one")
                    }
                    Label {
                        Text("“\(result.category.quip)”").italic()
                    } icon: {
                        CrabView(mood: .idle, still: true, roomForProps: false).frame(width: 24, height: 16)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    HStack {
                        if let only = result.category.sources.first, result.category.sources.count == 1 {
                            Text(only.root.path(percentEncoded: false))
                                .font(.caption.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("Show in Finder") {
                                NSWorkspace.shared.open(only.root)
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        } else if !result.category.sources.isEmpty {
                            Text("Looks in \(result.category.sources.map(\.name).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(result.category.sources.map { $0.root.path(percentEncoded: false) }.joined(separator: "\n"))
                        }
                        if isProjects {
                            Button("Add a project folder…") { AppModel.shared?.addProjectFolder() }
                                .buttonStyle(.link)
                                .font(.caption)
                                .help("Another folder for him to check for old projects")
                        }
                        Spacer()
                        if !result.items.isEmpty {
                            if result.category.isTrash {
                                // The skip is never put on the kerb: emptying it is its own, confirmed action.
                                Button("Empty the Trash…", role: .destructive) {
                                    confirmEmptyTrash = true
                                }
                                .controlSize(.small)
                                .disabled(model.isBinning)
                                .help("Delete everything listed here for good")
                            }
                        }
                    }
                }
                .padding(16)

                Divider()

                ScrollViewReader { scroll in
                    VStack(alignment: .leading, spacing: 0) {
                        if !result.category.isTrash, !result.putAllItems.isEmpty {
                            SelectAllRow(items: result.putAllItems, category: result.category,
                                         unlisted: result.unlisted(limit: Self.rowLimit), crumbs: isMovedOut)
                        }
                        if result.items.isEmpty, isProjects, result.category.sources.isEmpty {
                            // Nowhere to look: say so kindly and offer the one thing that helps.
                            ContentUnavailableView {
                                Label("No project folders", systemImage: "folder.badge.questionmark")
                            } description: {
                                Text(result.note ?? Voice.Projects.noFolders)
                            } actions: {
                                Button("Add a project folder…") { AppModel.shared?.addProjectFolder() }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityIdentifier("projects-no-folders")
                        } else if result.category.id == CleanupCategory.movedOutID {
                            MovedOutList(result: result)
                        } else if result.items.isEmpty {
                            // Centred in what's left of the column, below the header, at any width.
                            ContentUnavailableView {
                                Label("Nothing to bin", systemImage: "sparkles")
                            } description: {
                                Text(result.note ?? emptyLine)
                            }
                            .onChange(of: model.almanac.occasion, initial: true) { emptyLine = Voice.nothingToBin(model.almanac.occasion) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityIdentifier("bin-empty-state")
                        } else if isProjects {
                            // One section per project: what it is, when it was last worked on, its folders.
                            List {
                                ForEach(result.projectGroups) { group in
                                    Section {
                                        ForEach(group.items.prefix(Self.rowLimit)) { item in
                                            ItemRow(item: item, category: result.category)
                                        }
                                        MoreRow(items: group.items)
                                    } header: {
                                        ProjectHeader(group: group, category: result.category)
                                    }
                                }
                            }
                            .listStyle(.inset(alternatesRowBackgrounds: true))
                        } else {
                            let sections = result.sections
                            List {
                                if sections.count > 1 {
                                    ForEach(sections) { section in
                                        Section {
                                            ForEach(section.items.prefix(Self.rowLimit)) { item in
                                                ItemRow(item: item, category: result.category)
                                            }
                                            MoreRow(items: section.items)
                                        } header: {
                                            SourceHeader(section: section, category: result.category)
                                        }
                                    }
                                } else {
                                    ForEach(result.items.prefix(Self.rowLimit)) { item in
                                        ItemRow(item: item, category: result.category)
                                    }
                                    MoreRow(items: result.items)
                                }
                            }
                            .listStyle(.inset(alternatesRowBackgrounds: true))
                        }
                    }
                    .background { if !result.category.isTrash { BinListKeyCatcher(model: model) } }
                    .onChange(of: model.listKeys.cursor) { _, row in if let row { scroll.scrollTo(row) } }
                }
                if !result.held.isEmpty { HeldLine(held: result.held) }
                if !result.unreadableSourceIDs.isEmpty, !result.items.isEmpty {
                    let names = result.unreadableSourceIDs.compactMap { result.category.source(id: $0)?.name }
                    Label("Couldn't look in \(names.joined(separator: ", ")). Full Disk Access in System Settings lets me in.",
                          systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                }
            }
            .onChange(of: result.id) { model.listKeys.reset() }
        } else if let id = model.selectedCategoryID, let bin = model.bins.first(where: { $0.id == id }),
                  model.isScanning || model.scanningBins.contains(id) {
            // Picked, but its first measuring isn't done yet.
            ContentUnavailableView {
                Label(bin.name, systemImage: "magnifyingglass")
            } description: {
                Text(Voice.measuringBin)
            } actions: {
                ProgressView().controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(Voice.pickABinTitle, systemImage: "trash",
                                   description: Text(pickLine))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Things found but not offered, in one quiet line per reason: they belong to the system, or macOS
/// guards them. Never ticked, never on the kerb.
private struct HeldLine: View {
    let held: [ScanItem]

    var body: some View {
        let system = held.filter { $0.hold == .system }
        let guarded = held.filter { $0.hold == .needsFullDiskAccess }
        let privates = held.filter { $0.hold == .holdsPrivate }
        let unsure = held.filter { $0.hold == .cantTell }
        VStack(alignment: .leading, spacing: 4) {
            if !system.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "lock").foregroundStyle(.secondary)
                    Text("\(system.count == 1 ? "1 thing here belongs" : "\(system.count) things here belong") to the system: \(system.reduce(Int64(0)) { $0 + $1.bytes }.bytesString). Finder can remove \(system.count == 1 ? "it" : "them") with an administrator's password.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(system.map(\.url)) }
                        .buttonStyle(.link)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("held-system")
            }
            if !guarded.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield").foregroundStyle(.secondary)
                    Text("\(guarded.count == 1 ? "1 thing here is" : "\(guarded.count) things here are") guarded by macOS: Bin Man needs Full Disk Access to remove \(guarded.count == 1 ? "it" : "them").")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open System Settings") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                        .buttonStyle(.link)
                }
                .accessibilityElement(children: .combine)
            }
            if !privates.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "lock").foregroundStyle(.secondary)
                    Text("\(privates.count == 1 ? "1 thing here has" : "\(privates.count) things here have") something private inside (a Photos library or a keychain, say), so \(privates.count == 1 ? "it's" : "they're") left alone.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(privates.map(\.url)) }
                        .buttonStyle(.link)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("held-private")
            }
            if !unsure.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "lock").foregroundStyle(.secondary)
                    Text("Bin Man couldn't look in all of \(unsure.count == 1 ? "1 thing here, so it's" : "\(unsure.count) things here, so they're") left alone.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(unsure.map(\.url)) }
                        .buttonStyle(.link)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("held-unsure")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// The line under a capped list: how much more there is, all of it covered by "Select all".
private struct MoreRow: View {
    let items: [ScanItem]

    var body: some View {
        if items.count > DetailView.rowLimit {
            let rest = items.dropFirst(DetailView.rowLimit)
            let bytes = rest.reduce(Int64(0)) { $0 + $1.bytes }
            Text(SelectAllText.more(count: rest.count, bytes: bytes))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        }
    }
}

/// A project's heading in the "Old projects" bin: its name and folder, when it was last worked
/// on, its total, and the two things you'd do with all of it.
private struct ProjectHeader: View {
    @Environment(BinManModel.self) private var model
    let group: ScanResult.ProjectGroup
    let category: CleanupCategory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SelectAllBox(items: group.items, category: category, name: group.name)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(group.name).fontWeight(.semibold)
                    Text(group.totalBytes.sizeLabel).monospacedDigit().foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    Text(ContentViewText.display(group.path)).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    Text("· last worked on \(ProjectActivity.ago(group.lastWorked))").font(.caption)
                }
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: group.path)]) }
                .buttonStyle(.link)
                .font(.caption)
            Button("Keep this project") { model.keepProject(group.path) }
                .buttonStyle(.link)
                .font(.caption)
                .help("Never suggest anything inside this project again")
        }
    }
}

enum ContentViewText {
    static func display(_ path: String) -> String {
        let home = AppPaths.home.path
        return path.hasPrefix(home + "/") ? "~/" + path.dropFirst(home.count + 1) : path
    }
}

/// One source's heading in a bin that draws from several places.
private struct SourceHeader: View {
    let section: ScanResult.Section
    let category: CleanupCategory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !category.isTrash { SelectAllBox(items: section.items, category: category, name: section.source.name) }
            Text(section.source.name).fontWeight(.semibold)
            Text(section.totalBytes.sizeLabel).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button("Show in Finder") { NSWorkspace.shared.open(section.source.root) }
                .buttonStyle(.link)
                .font(.caption)
        }
    }
}

struct ItemRow: View {
    @Environment(BinManModel.self) private var model
    @Environment(ChatStore.self) private var chat
    let item: ScanItem
    let category: CleanupCategory
    @State private var hovering = false

    /// "com.example.Paintbox · Modified 2 hours ago": the folder first when the title is its app's name.
    private static func caption(_ item: ScanItem, folder: String?, plainly: String?) -> String? {
        let parts = [folder ?? plainly, item.modified.map { "Modified \($0.formatted(.relative(presentation: .named)))" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let isOut = model.kerb.isOut(item.url)
        // A removed app's things share its id for a name; what each one is tells them apart.
        let spoken = item.leftover.map { "\(item.name), \($0.kind.title)\($0.rebuildable ? "" : ", its data")" } ?? model.names.spoken(item.name, path: item.path)
        let app = model.names.name(ofPath: item.path)
        HStack(spacing: 10) {
            if !category.isTrash {
                Toggle(isOn: Binding(get: { isOut }, set: { _ in model.clicked(item, in: category, extending: NSEvent.isShiftClick) })) { EmptyView() }
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .disabled(model.isBinning)
                    .accessibilityLabel(isOut ? "On the kerb: \(spoken)" : "Put \(spoken) on the kerb")
                    .accessibilityValue(item.bytes.sizeLabel)
                    // What the hover button and the context menu offer, for VoiceOver too.
                    .accessibilityAction(named: "Keep this, stop suggesting it") { model.keep(item) }
                    .accessibilityAction(named: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            }
            Image(nsImage: app.map { AppIcons.icon($0.appPath, folder: item.path) } ?? NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.project?.relative ?? app?.title ?? item.name).lineLimit(1).truncationMode(.middle)
                if let project = item.project {
                    Text(project.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(project.reason)
                } else if let leftover = item.leftover {
                    MovedOutCaption(leftover: leftover, modified: item.modified)
                } else if item.modelName != nil {
                    Text((item.modified.map { "Modified \($0.formatted(.relative(presentation: .named))). " } ?? "") + ModelCaches.restore)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let caption = Self.caption(item, folder: app == nil ? nil : item.name, plainly: model.names.plainly(path: item.path)) {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            if !category.isTrash {
                Button {
                    model.keep(item)
                } label: {
                    Label("Keep this", systemImage: "hand.raised")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
                .accessibilityHidden(!hovering)
                .help("Keep this and stop suggesting it")
            }
            Text(item.bytes.sizeLabel)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .background { if model.listKeys.picked.contains(item.url) { PickedRow() } }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            if !category.isTrash, !model.isBinning { model.clicked(item, in: category, extending: NSEvent.isShiftClick) }
        }
        .contextMenu {
            if !category.isTrash {
                Button(isOut ? "Take back in off the kerb" : "Put on the kerb") {
                    model.toggle(item, in: category)
                }
                .disabled(model.isBinning)
                Button("Keep this, stop suggesting it") {
                    model.keep(item)
                }
                Divider()
            }
            if chat.isAvailable {
                Button("Ask the Bin Man about this") {
                    chat.askAbout(item, in: category)
                }
                .disabled(chat.isRunning)
            }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }
}

/// The row (or rows) the arrow keys are on: Space ticks them. Pale when the keyboard is elsewhere.
private struct PickedRow: View {
    @Environment(BinManModel.self) private var model

    var body: some View {
        let color = model.listKeys.focused ? Color.accentColor : Color.secondary
        RoundedRectangle(cornerRadius: 5)
            .fill(color.opacity(0.18))
            .strokeBorder(color.opacity(0.7))
            .padding(.horizontal, -6)
            .padding(.vertical, -3)
    }
}
