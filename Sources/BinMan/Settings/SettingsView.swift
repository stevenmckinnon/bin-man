import AppKit
import BinManCore
import SwiftUI

/// Bin Man ▸ Settings… (⌘,). Plain and native: the character lives in his speech, not here.
/// Every change takes effect at once.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        TabView(selection: $settings.tab) {
            BinDaySettings()
                .tabItem { Label("Bin day", systemImage: "calendar") }
                .tag(SettingsTab.binDay)
            KeepListSettings()
                .tabItem { Label("Keep list", systemImage: "hand.raised") }
                .tag(SettingsTab.keepList)
            TurnedDownSettings()
                .tabItem { Label("Turned down", systemImage: "hand.thumbsdown") }
                .tag(SettingsTab.turnedDown)
            ScanningSettings()
                .tabItem { Label("Scanning", systemImage: "magnifyingglass") }
                .tag(SettingsTab.scanning)
            HeadOfficeSettings()
                .tabItem { Label("Head office", systemImage: "antenna.radiowaves.left.and.right") }
                .tag(SettingsTab.headOffice)
            MemorySettingsView()
                .tabItem { Label("Memory", systemImage: "memorychip") }
                .tag(SettingsTab.memory)
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
        }
        .frame(width: 540)
    }
}

// MARK: - Bin day

struct BinDaySettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Notifier.self) private var notifier
    @Environment(LoginItem.self) private var loginItem
    @State private var askingForNotifications = false
    @State private var prePrompt = Voice.notificationPrePrompt

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Collect on a bin day each week", isOn: binding(\.enabled, asksForNotifications: true))
                Picker("Day", selection: binding(\.weekday)) {
                    ForEach(weekdaysInOrder, id: \.self) { day in
                        Text(BinDay.weekdayName(day, calendar: settings.calendar)).tag(day)
                    }
                }
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                LabeledContent("Next collection") {
                    TimelineView(.everyMinute) { _ in
                        Text(settings.nextCollectionWords()?.capitalizedFirstLetter ?? "Not set")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Bin Man has to be running (the menu bar is enough) to do bin day. If your Mac's asleep, it happens when it wakes.")
                    .formFooter()
            }

            Section {
                Picker("When it's time to collect", selection: binding(\.collectAutomatically)) {
                    Text("Ask me first").tag(false)
                    Text("Collect automatically").tag(true)
                }
                .pickerStyle(.radioGroup)
                Toggle("Remind me the evening before, at 18:00", isOn: binding(\.remindEveningBefore, asksForNotifications: true))
            } header: {
                Text("On bin day")
            } footer: {
                Text("Collecting moves what's on the kerb to the Trash.")
                    .formFooter()
            }
            .disabled(!settings.binDay.enabled)

            Section {
                LabeledContent("Notifications") { notificationStatus }
            } footer: {
                if notifier.status == .denied {
                    Text("Bin day still works without them: Bin Man asks in the window and the menu bar instead.")
                        .formFooter()
                }
            }

            Section {
                Toggle("Open Bin Man at login", isOn: Binding(get: { loginItem.state == .on || loginItem.state == .needsApproval },
                                                              set: { loginItem.set($0) }))
                    .disabled(loginItem.state == .unavailable)
                loginItemStatus
            } footer: {
                if settings.binDay.enabled, loginItem.state == .off {
                    Text("Worth turning on with bin day, so the lorry still comes after a restart.")
                        .formFooter()
                }
            }
        }
        .formStyle(.grouped)
        .alert("Notifications", isPresented: $askingForNotifications) {
            Button("Continue") { Task { await notifier.requestAuthorization() } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(prePrompt)
        }
        .task { await notifier.refresh() }
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await notifier.refresh() }
            loginItem.refresh()
        }
    }

    @ViewBuilder private var notificationStatus: some View {
        switch notifier.status {
        case .allowed:
            Label("On", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
        case .notDetermined:
            Button("Turn on…") {
                prePrompt = Voice.notificationPrePrompt
                askingForNotifications = true
            }
        case .denied:
            HStack {
                Text("Off").foregroundStyle(.secondary)
                Button("Open System Settings") { notifier.openSystemSettings() }
            }
        case .unavailable:
            Text("Not in this development run").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var loginItemStatus: some View {
        switch loginItem.state {
        case .needsApproval:
            HStack {
                Label("Needs your OK in System Settings → General → Login Items", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open") { loginItem.openSystemSettings() }
            }
        case .unavailable:
            Text("Not available in this development run of Bin Man.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .on, .off:
            if let error = loginItem.lastError {
                HStack {
                    Label("macOS wouldn't change that: \(error)", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Login Items") { loginItem.openSystemSettings() }
                }
            }
        }
    }

    /// The week as this Mac starts it (Monday in the UK, Sunday in the US).
    private var weekdaysInOrder: [Int] {
        let first = settings.calendar.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }

    private var time: Binding<Date> {
        Binding {
            settings.calendar.date(bySettingHour: settings.binDay.hour, minute: settings.binDay.minute, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = settings.calendar.dateComponents([.hour, .minute], from: date)
            var schedule = settings.binDay
            schedule.hour = parts.hour ?? schedule.hour
            schedule.minute = parts.minute ?? schedule.minute
            settings.binDay = schedule
        }
    }

    /// Switching bin day or reminders on is the moment to ask about notifications, not launch.
    private func binding<T>(_ key: WritableKeyPath<BinDaySchedule, T>, asksForNotifications: Bool = false) -> Binding<T> {
        Binding {
            settings.binDay[keyPath: key]
        } set: { value in
            settings.binDay[keyPath: key] = value
            if asksForNotifications, value as? Bool == true, notifier.status == .notDetermined {
                prePrompt = Voice.notificationPrePrompt
                askingForNotifications = true
            }
        }
    }
}

// MARK: - Keep list

struct KeepListSettings: View {
    @Environment(BinManModel.self) private var model

    var body: some View {
        let entries = model.kerb.keep.entries
        VStack(alignment: .leading, spacing: 0) {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("Nothing on the keep list", systemImage: "hand.raised")
                } description: {
                    Text("Anything you mark “Keep this” is never suggested or collected. It shows up here.")
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                List {
                    ForEach(entries.reversed()) { entry in
                        KeepRow(entry: entry)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(minHeight: 240)
            }
            Divider()
            HStack {
                Button("Add a folder…", action: addFolder)
                Spacer()
                Text("Never suggested, never collected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .frame(height: 340)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = AppPaths.home
        panel.prompt = "Keep"
        panel.message = "Bin Man will never suggest or collect these, or anything inside them."
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { model.keepFromSettings($0) }
    }
}

private struct KeepRow: View {
    @Environment(BinManModel.self) private var model
    let entry: KeepList.Entry

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.path))
                .resizable()
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).lineLimit(1)
                Text((entry.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(entry.path)
            }
            Spacer()
            Text("Added \(entry.added, format: .dateTime.day().month().year())")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                model.removeKeepFromSettings(entry.path)
            } label: {
                Image(systemName: "minus.circle.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Take off the keep list")
            .accessibilityLabel("Take \(entry.name) off the keep list")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Turned down

/// What head office has been told no about, beside the keep list and in its pattern. Softer than
/// the keep list: these are only remembered for a while, and only stop him suggesting them.
struct TurnedDownSettings: View {
    @Environment(BinManModel.self) private var model
    /// Picked once, so a redraw doesn't change what he's saying.
    @State private var emptyLine = Voice.turnedDownEmpty

    var body: some View {
        let entries = model.kerb.decisions.live(now: Date())
        VStack(alignment: .leading, spacing: 0) {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("Nothing turned down", systemImage: "hand.thumbsdown")
                } description: {
                    Text(emptyLine)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                List {
                    ForEach(entries.reversed()) { entry in
                        TurnedDownRow(entry: entry)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(minHeight: 240)
            }
            Divider()
            HStack {
                Button("Forget all") { model.kerb.forgetAllDecisions() }
                    .disabled(entries.isEmpty)
                Spacer()
                Text("Not suggested again for a while. Never stops you binning them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .frame(height: 340)
    }
}

private struct TurnedDownRow: View {
    @Environment(BinManModel.self) private var model
    let entry: Decisions.Entry

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.path))
                .resizable()
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).lineLimit(1)
                Text((entry.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(entry.path)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(entry.what.plainWords)
                    .font(.caption)
                Group {
                    if entry.what == .later, let until = entry.until {
                        Text("Until \(until, format: .dateTime.day().month().year())")
                    } else {
                        Text(entry.at, format: .relative(presentation: .named))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .fixedSize()
            Button("Suggest again") { model.kerb.forgetDecision(path: entry.path) }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Forget this, so head office may suggest it again")
                .accessibilityLabel("Suggest \(entry.name) again")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Scanning

struct ScanningSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Old downloads") {
                Picker("Count as old after", selection: $settings.scan.downloadsAgeDays) {
                    ForEach(ScanSettings.downloadsAgeChoices, id: \.self) {
                        Text(ScanSettings.ageWords($0).capitalizedFirstLetter).tag($0)
                    }
                }
            }
            Section("Big old files") {
                Picker("Bigger than", selection: $settings.scan.bigFileMinBytes) {
                    ForEach(ScanSettings.bigFileSizeChoices, id: \.self) { Text($0.bytesString).tag($0) }
                }
                Picker("Unchanged for", selection: $settings.scan.bigFileAgeDays) {
                    ForEach(ScanSettings.bigFileAgeChoices, id: \.self) {
                        Text(ScanSettings.ageWords($0).capitalizedFirstLetter).tag($0)
                    }
                }
            }
            Section {
                ForEach(CleanupCategory.catalog(home: AppPaths.home, scan: settings.scan)) { bin in
                    Toggle(isOn: Binding(get: { settings.scan.isEnabled(bin.id) },
                                         set: { on in
                                             if on { settings.scan.disabledBins.remove(bin.id) } else { settings.scan.disabledBins.insert(bin.id) }
                                         })) {
                        Text(bin.name)
                        Text(bin.detail)
                    }
                    // At least one bin stays on, or there's no street.
                    .disabled(settings.scan.isEnabled(bin.id) && settings.scan.disabledBins.count >= CleanupCategory.catalog(home: AppPaths.home).count - 1)
                }
            } header: {
                Text("Bins")
            } footer: {
                Text("Switched-off bins leave the street and aren't scanned. Anything already on the kerb from them stays there until you take it in.")
                    .formFooter()
            }
            Section {
                Picker("Not worked on for", selection: $settings.scan.projectsAgeDays) {
                    ForEach(ScanSettings.projectsAgeChoices, id: \.self) {
                        Text(ScanSettings.ageWords($0).capitalizedFirstLetter).tag($0)
                    }
                }
                ProjectFoldersList()
            } header: {
                Text("Old projects")
            } footer: {
                Text("He looks for build and dependency folders (node_modules, .build, Pods and the like) beside the file that makes them again, in projects with no changes for this long. Only in these folders, never your whole home.")
                    .formFooter()
            }
            Section {
                let on = FullDiskAccess.granted()
                HStack {
                    Label(on ? "Full Disk Access is on" : "Full Disk Access is off", systemImage: on ? "checkmark.circle.fill" : "circle.dashed")
                    Spacer()
                    if !on { Button("Open System Settings") { FullDiskAccess.openSettings() } }
                }
            } header: {
                Text("Full Disk Access")
            } footer: {
                Text("Optional. It lets Bin Man see the Trash and iPhone backups, and remove an app's container and group containers when you uninstall it, or the container of one that's already gone (macOS guards those from every app without it).")
                    .formFooter()
            }
        }
        .formStyle(.grouped)
    }
}

/// The folders "Old projects" searches: the usual ones that exist (found, not removable) and the
/// user's own (removable), like the keep list.
struct ProjectFoldersList: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let home = AppPaths.home
        let found = ProjectFinder.roots(home: home, extra: [], policy: PathPolicy(home: home))
        let own = settings.scan.projectFolders
        VStack(alignment: .leading, spacing: 6) {
            Text("Project folders").font(.headline)
            if found.isEmpty && own.isEmpty {
                Text("None yet. He didn't find any of the usual places (~/Developer, ~/Projects, ~/Code…).")
                    .foregroundStyle(.secondary)
            }
            ForEach(found, id: \.path) { url in
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(ContentViewText.display(url.path)).font(.callout.monospaced())
                    Spacer()
                    Text("Found").font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(own, id: \.self) { path in
                HStack {
                    Image(systemName: "folder.badge.person.crop").foregroundStyle(.secondary)
                    Text(ContentViewText.display(path)).font(.callout.monospaced())
                        .foregroundStyle(FileManager.default.fileExists(atPath: path) ? .primary : .secondary)
                    Spacer()
                    Button {
                        settings.scan.projectFolders.removeAll { $0 == path }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Stop looking here")
                    .accessibilityLabel("Remove \(ContentViewText.display(path))")
                }
            }
            Button("Add a Folder…") { AppModel.shared?.addProjectFolder() }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Memory

/// Settings › Memory: the gauge, the street line and the critical notification. Quiet by default.
struct MemorySettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle(isOn: $settings.memory.showGauge) {
                    Text("Show memory pressure in the toolbar")
                    Text("A word and a colour beside free space. Click it to see which apps are using memory and quit any you've finished with.")
                }
                Toggle(isOn: $settings.memory.mentionOnStreet) {
                    Text("Mention it on the street when memory's tight")
                    Text("One line when macOS says memory is tight, at most once each time. Nothing while it's normal.")
                }
                Toggle(isOn: $settings.memory.notifyCritical) {
                    Text("Notify me when memory is critical")
                    Text("One notification when macOS is properly short of memory, not repeated while it lasts. Uses the same notification permission as bin day.")
                }
            } header: {
                Text("Memory")
            } footer: {
                Text("Bin Man shows memory pressure, the same signal macOS and Activity Monitor use. Memory that looks full is normal: macOS keeps spare memory busy with cached files and hands it back when it's needed. The only real fix for tight memory is quitting apps you're not using, and Bin Man only ever does that when you click Quit.")
                    .formFooter()
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppModel.self) private var app
    @State private var hintsReset = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle(isOn: $settings.general.soundsOn) {
                    Text("Sounds")
                    Text("The lorry, the lids and the odd snip. Only while Bin Man's window is showing.")
                }
                LabeledContent("Volume") {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $settings.general.soundVolume, in: 0...1) { editing in
                            // A snip when you let go, so you can hear the level.
                            if !editing { app.model.sounds.play(.snip) }
                        }
                        .frame(maxWidth: 200)
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                }
                .disabled(!settings.general.soundsOn)
                Toggle(isOn: $settings.general.dockBadge) {
                    Text("Show the kerb count on the Dock icon")
                }
                Toggle(isOn: $settings.general.notifyLowSpace) {
                    Text("Notify me when the disk is nearly full")
                    Text("One notification when free space runs low, saying what's on the kerb or safe to go. Not repeated until there's room again. Uses the same notification permission as bin day.")
                }
                Toggle(isOn: $settings.general.offerReplies) {
                    Text("Offer replies")
                    Text("Now and then he gives you a few things to say back, like in a game. Press 1, 2 or 3, or Esc.")
                }
                .onChange(of: settings.general.offerReplies) { if !settings.general.offerReplies { app.model.clearReplies() } }
                Toggle(isOn: $settings.general.dressUp) {
                    Text("Dress up for the season")
                    Text("Decorations and a few lines for Christmas, Halloween and the like.")
                }
                .onChange(of: settings.general.dressUp) { app.model.dressUpChanged() }
                Picker(selection: $settings.general.rummage) {
                    ForEach(RummageFrequency.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    Text("Rummage finds")
                    Text("Now and then he holds up one interesting thing from a scan. Never more than once a session.")
                }
                Toggle(isOn: Binding(get: { settings.general.showMenuBarIcon || settings.binDay.enabled },
                                     set: { settings.general.showMenuBarIcon = $0 })) {
                    Text("Show Bin Man in the menu bar")
                    if settings.binDay.enabled {
                        Text("Always shown while bin day is on, so Bin Man has somewhere to live when the window's closed.")
                    }
                }
                .disabled(settings.binDay.enabled)
            }
            Section {
                HStack {
                    Button("Meet the Bin Man again") { app.showWelcome() }
                    Text("The welcome from the first time you opened Bin Man.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Reset first-time hints") {
                        settings.resetHints()
                        hintsReset = true
                    }
                    if hintsReset {
                        Text("Done. They'll show again.").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            UpdateSettings()
        }
        .formStyle(.grouped)
    }
}

/// Settings › General › Updates. Sparkle keeps the setting itself; this only shows and changes it.
struct UpdateSettings: View {
    private let updater = Updater.shared

    var body: some View {
        Section {
            LabeledContent("Bin Man", value: Updater.versionText)
            if updater.isAvailable {
                Toggle("Check for updates automatically", isOn: Binding(get: { updater.automaticallyChecks },
                                                                        set: { updater.setAutomaticallyChecks($0) }))
                LabeledContent("Last checked") {
                    TimelineView(.everyMinute) { _ in
                        Text(updater.lastCheck.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: .now).capitalizedFirstLetter } ?? "Never")
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    if let version = updater.waitingVersion {
                        Text("Version \(version) is available.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(updater.waitingVersion == nil ? "Check Now" : "Show Update") { updater.checkNow() }
                        .disabled(!updater.canCheck)
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text(updater.isAvailable
                 ? "Once a day Bin Man asks GitHub whether there's a newer version. It sends nothing about you or your files. Every update is signed, and checked before it's installed."
                 : updater.statusLine)
                .formFooter()
        }
    }
}

// MARK: - Head office

struct HeadOfficeSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = settings
        Form {
            // First, so nobody has to work out who head office is from the options.
            Section {
                Text("Head office is Claude, through the Claude Code command on this Mac, using your own sign-in. It sees names, sizes and dates only, never what's inside a file, and it can't move or delete anything.")
                    .formFooter()
            }
            Section {
                Picker("Model", selection: $settings.chat.model) {
                    ForEach(HeadOfficeModel.allCases, id: \.self) { model in
                        Text(model.label).tag(model)
                    }
                }
            } footer: {
                Text("Sonnet answers quickly and is plenty for most questions. Opus takes longer and looks harder. \"Whatever the CLI uses\" follows your Claude Code setting. Takes effect from the next question.")
                    .formFooter()
            }
            Section {
                Toggle(isOn: $settings.chat.showCost) {
                    Text("Show what each answer cost")
                    Text("Beside the time it took, when you hover over an answer. It's Claude Code's list-price estimate, not what your plan charges.")
                }
            }
            Section {
                // How the last `claude` was started (or, before any has been, what to expect).
                Text((app.chat.isolation ?? .expected).settingsLine(started: app.chat.isolation != nil))
                    .formFooter()
            }
        }
        .formStyle(.grouped)
    }
}

private extension View {
    func formFooter() -> some View {
        font(.callout).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension String {
    /// "today at 9:00" → "Today at 9:00".
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
