import AppKit
import BinManCore
import Foundation
import Observation
import os

/// What the app tells the model about the world outside it, for replies.
struct ReplyContext {
    var headOfficeAvailable = false
    var headOfficeBusy = false
    /// A proposal card or the welcome is up.
    var blocked = false
    /// The welcome is up.
    var welcome = false
}

/// Where to take someone who clicked a notification.
enum KerbRoute: Equatable {
    case kerb
    case hauls
    case shelf
}

@MainActor
@Observable
final class BinManModel {
    /// One per bin, in street order. Bins fill in as the scanner reports them.
    var results: [ScanResult] = []
    /// Bins being measured right now.
    var scanningBins: Set<String> = []
    var selectedCategoryID: String?
    /// Bumped when someone picks a bin (even the one already picked): the weigh-in makes way.
    private(set) var binChosen = 0
    var disk: DiskStats? = DiskStats.current()

    var isScanning = false
    var isBinning: Bool { kerb.isCollecting || isEmptyingTrash }
    var isEmptyingTrash = false
    /// Head office is on the radio (set by `ChatStore` while a turn runs).
    var isThinking = false
    var celebrating = false
    var worried = false
    var poked = false
    var sleeping = false
    /// When the lorry last set off down the street.
    var lorryStart: Date?
    /// What was on the kerb when it set off, so bags stay put until the lorry reaches them.
    var lorryKerb = StreetKerb()
    /// A new version waiting, as a parcel on the street's wall (see `AppModel.keepParcelUpToDate`).
    var parcel: StreetParcel?
    /// What's on the kerb now, as the street shows it.
    var streetKerb: StreetKerb { StreetKerb(kerb.kerb, streetBins: Set(bins.map(\.id))) }

    /// A moment of acting (a glance, a whistle, a wince, a wave…) and when it ends.
    private(set) var acting: CrabMood?
    private(set) var actingUntil: Date?
    /// The window is on screen: the street animates and sounds may play.
    var streetVisible = true
    /// The easter egg: a seagull on his head until then.
    private(set) var seagullUntil: Date?
    /// A rummage find he's holding up.
    private(set) var find: RummageFind?
    /// A trophy just earned, for its moment on the street.
    private(set) var newTrophy: TrophyAward?
    /// The first scan waits until the welcome is done, so macOS's folder prompts come after he's
    /// explained them.
    var holdFirstScan = false

    @ObservationIgnored let sounds = SoundBoard()
    /// Bin Run: the street as a game (his secret).
    let game = BinRunController()
    /// The apps behind folders named after bundle ids. Only for showing.
    var names = AppNameBook()
    /// The bin list's keyboard: its arrow-key rows, ⌘A, Space.
    let listKeys = BinListKeys()
    /// One of the window's questions (collect, empty the Trash) is open. Set by the window.
    var confirmationOpen = false
    /// The line that nudged towards the game; Space starts it while he's still saying it.
    @ObservationIgnored private(set) var gameHintLine: String?
    @ObservationIgnored private var gameHintShown = false
    @ObservationIgnored private var actingTask: Task<Void, Never>?
    @ObservationIgnored private var winced: Set<String> = []
    @ObservationIgnored private var offeredFind = false
    @ObservationIgnored private var sessionPokes = 0
    @ObservationIgnored private var almanacCache: (day: Date, dressUp: Bool, value: Almanac)?
    /// The day on the calendar. Changes at midnight (or with the clock or time zone), which is what
    /// redraws the still pictures of him; the street reads the date itself, every frame.
    private(set) var calendarDay = Calendar.current.startOfDay(for: Date())
    @ObservationIgnored private var dayObservers: [NSObjectProtocol] = []
    /// Days since the window was last opened, worked out once at launch.
    @ObservationIgnored private var daysAway: Int?

    var speech = "" {
        didSet {
            // He's said something else: the replies for the last line go, and the room kept for them.
            guard speech != oldValue, speech != offeredLine else { return }
            clearReplies()
            replyPlan = []
            offeredLine = nil
        }
    }

    // MARK: Replies state

    /// Replies showing now (they appear once his line has finished typing).
    private(set) var replies: [Reply] = []
    /// Labels of the replies offered with the current line, from the moment it's said, so the
    /// bubble is laid out with room for them while it types.
    private(set) var replyPlan: [String] = []
    /// Bumped by the "Collect now, then" reply: the window asks its usual question.
    var collectRequested = 0
    /// What he remembers about replies this session (snoozed, chats had, "not now"s).
    @ObservationIgnored private(set) var dialogueSession = DialogueSession()
    @ObservationIgnored private var offeredLine: String?
    @ObservationIgnored private var replyTask: Task<Void, Never>?
    @ObservationIgnored private var remarked: Set<String> = []
    @ObservationIgnored private let sessionStart = Date()
    /// From the app: head office's state and whether a find, proposal card or the welcome is up.
    @ObservationIgnored var replyContext: () -> ReplyContext = { ReplyContext() }
    /// From the app: the actions it does (head office, Settings).
    @ObservationIgnored var performAppAction: ((ReplyAction) -> Void)?

    /// The kerb, the keep list and the haul history.
    let kerb: KerbModel

    /// The bins on the street and in scans, from the scanning settings.
    private(set) var bins: [CleanupCategory]

    /// A notification asked for the kerb review or the hauls list; the kerb bar opens it.
    var route: KerbRoute?

    /// The uninstall card, while one is up.
    var uninstall: UninstallSession?
    /// The Memory panel's quit desk, for "Ask it to quit" (polite only).
    @ObservationIgnored var quitDesk: QuitDesk?
    /// Brings the main window forward (an app dropped on the menu bar).
    @ObservationIgnored var showWindowForUninstall: (() -> Void)?

    /// Debug mode: collection is refused, whatever's on the kerb.
    var dryRun = false

    /// Told after every collection that took something (any trigger).
    @ObservationIgnored var onCollected: ((Lorry.Summary) -> Void)?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let home = AppPaths.home

    /// Lifetime tally, kept between launches in the haul history.
    var lifetimeBinned: Int64 { kerb.history.lifetime.bytes }

    private var lastActivity = Date()
    private var recentPokes: [Date] = []

    /// `persist: false` keeps the kerb, keep list and history in memory (renders, previews).
    init(persist: Bool = true, settings: AppSettings? = nil) {
        let settings = settings ?? AppSettings(persist: false)
        self.settings = settings
        bins = CleanupCategory.street(home: home, scan: settings.scan)
        kerb = KerbModel(directory: persist ? SupportFiles.defaultDirectory : nil,
                         bins: CleanupCategory.kerbBins(home: home, scan: settings.scan))
        if let last = settings.character.lastOpened {
            daysAway = Calendar.current.dateComponents([.day], from: last, to: Date()).day
        }
        speech = Voice.greeting(moment())
        configureGame()
        watchTheDate()
        if persist {
            settings.character.lastOpened = Date()
            if settings.character.firstLaunch == nil { settings.character.firstLaunch = Date() }
        }
        // Nod off after a minute of nobody needing anything.
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                self.refreshDay()
                // Playing: he's busy. (The time counts from when the game goes away.)
                if self.game.isUp { self.lastActivity = Date(); continue }
                let idle = Date().timeIntervalSince(self.lastActivity)
                if !self.sleeping, self.mood == .idle, self.find == nil, self.replies.isEmpty, self.replyPlan.isEmpty,
                   idle > 40, Date().timeIntervalSince(self.sessionStart) > 90, !self.results.isEmpty, self.canOffer(.idle) {
                    self.speech = Voice.fancyAChat
                    self.offer(.idle)
                }
                if !self.sleeping, self.mood == .idle, self.find == nil, self.replies.isEmpty, idle > 60 {
                    self.sleeping = true
                    self.speech = Voice.asleep(self.almanac.occasion)
                    self.sounds.play(.snore)
                }
            }
        }
    }
    private let lastScanStore = LastScanStore()
    private var scanTask: Task<Void, Never>?
    private var scanGeneration = 0
    private let log = Logger(subsystem: "uk.co.stevenmckinnon.binman", category: "model")

    var mood: CrabMood {
        if let acting, !isBinning { return acting }
        if find != nil, !isBinning { return .holdingUp }
        if isThinking { return .onRadio }
        if isScanning || isBinning { return .scanning }
        if poked { return .poked }
        if celebrating { return .happy }
        if worried { return .worried }
        if sleeping { return .sleeping }
        return .idle
    }

    /// The moment he's speaking in, for lines that care about the day.
    func moment(_ now: Date = Date()) -> Moment {
        let calendar = Calendar.current
        let next = settings.nextCollection
        return Moment(date: now, calendar: calendar,
                      firstVisit: !settings.character.onboarded && settings.character.scansFinished == 0,
                      daysAway: daysAway,
                      binDayToday: next.map { calendar.isDate($0, inSameDayAs: now) } ?? false,
                      binDayTomorrow: next.map { calendar.isDateInTomorrow($0) } ?? false,
                      anniversaryYears: Moment.anniversary(of: settings.character.firstLaunch, on: now, calendar: calendar),
                      almanac: almanac)
    }

    /// Today's season, occasion and weather, worked out once a day (and again when "Dress up for the
    /// season" changes). Reading `calendarDay` is what tells SwiftUI about midnight.
    var almanac: Almanac {
        _ = calendarDay
        let dressUp = settings.general.dressUp
        let today = Calendar.current.startOfDay(for: Date())
        if let cached = almanacCache, cached.day == today, cached.dressUp == dressUp { return cached.value }
        let value = AlmanacOverride.almanac(dressUp: dressUp) ?? Almanac(date: Date(), dressUp: dressUp)
        almanacCache = (today, dressUp, value)
        return value
    }

    /// What's on his head: the Santa hat at Christmas, unless he's been asked to wear something
    /// else off the lost-property pegs (or nothing).
    var hat: Kit? {
        LostProperty.onHead(wearing, earned: { [self] in earnedTrophies.contains($0) }, almanac: almanac)
    }

    /// He's wearing something.
    var wearsHat: Bool { hat != nil }

    /// What he's been asked to wear (nil, never asked: whatever he likes).
    var wearing: Wearing { settings.character.wearing ?? .whateverHeLikes }

    /// What's on his head, as the street and Bin Run are told it (already settled here).
    var wearingNow: Wearing { hat.map { .kit($0.id) } ?? .nothing }

    /// Clicking a peg: on, or off if it's on.
    func toggle(_ kit: Kit) {
        settings.character.wearing = LostProperty.choosing(kit, wearing: wearing, earned: { [self] in earnedTrophies.contains($0) },
                                                           almanac: almanac)
    }

    /// Back to whatever he likes (the Santa hat at Christmas).
    func letHimChoose() {
        settings.character.wearing = .whateverHeLikes
    }

    /// Boxes you've told him you paid for (only shown once `HonestyBox.url` is set).
    var paidUp: Set<String> { settings.character.paidUp }

    func markPaidUp(_ box: KitBox) {
        settings.character.paidUp.insert(box.id)
    }

    /// Only worked out when something earned is chosen (the history is read each time).
    private var earnedTrophies: Set<Trophy> { Set(trophies.map(\.trophy)) }

    /// Midnight, a changed clock or a new time zone. (The nodding-off clock checks too, in case the
    /// Mac slept through it.)
    private func watchTheDate() {
        dayObservers = [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDay() }
            }
        }
    }

    private func refreshDay() {
        let today = Calendar.current.startOfDay(for: Date())
        if calendarDay != today { calendarDay = today }
    }

    /// `--ui-smoke`: the pretend day (`AlmanacOverride`) was changed.
    func almanacChangedForSmoke() {
        almanacCache = nil
        calendarDay = calendarDay.addingTimeInterval(1)
    }

    var totalReclaimable: Int64 { results.reduce(0) { $0 + $1.totalBytes } }

    var selectedResult: ScanResult? { results.first { $0.id == selectedCategoryID } }

    var trashResult: ScanResult? { results.first { $0.category.isTrash } }

    // MARK: Scanning

    private var launched = false
    /// Set at launch when this is the first run of a newer version: he mentions it after the
    /// launch's look round, once.
    var whatsNewVersion: String?

    /// Renders: the window's launch work (loading the last scan, scanning) is skipped, so sample
    /// contents stay put.
    func skipLaunch() { launched = true }

    /// At launch (window or not): last scan on the street at once, then a fresh one behind it.
    func launch() async {
        guard !launched else { return }
        launched = true
        let dropped = kerb.validate()
        // People who had Bin Man before the shelf get their trophies quietly, not a parade.
        checkTrophies(celebrate: false)
        await loadLastScan()
        updateLooks(adding: nil)
        await kerb.refreshRestorable()
        if !dropped.isEmpty { speech = Voice.kerbTidied(dropped.count) }
        // The welcome starts the first look round itself, once it's explained the permission prompts.
        guard !holdFirstScan else { return }
        await scan()
        if !dropped.isEmpty { speech = Voice.kerbTidied(dropped.count) }
    }

    /// Puts the last saved scan on the street straight away, so there's something to look at while
    /// the fresh scan runs.
    func loadLastScan() async {
        guard results.isEmpty else { return }
        let store = lastScanStore, bins = bins
        let keep = kerb.keep
        let cached = await Task.detached(priority: .userInitiated) {
            store.load()?.results(for: bins).map { $0.leavingOut(keep) }
        }.value
        guard let cached, !cached.isEmpty, results.isEmpty else { return }
        log.info("Loaded last scan: \(cached.count) bins")
        results = cached
        for result in cached { resolveNames(in: result) }
        if selectedCategoryID == nil {
            selectedCategoryID = results.max { $0.totalBytes < $1.totalBytes }?.id
        }
    }

    /// Scans every bin, filling each one in the moment it's measured. Starting a scan cancels any
    /// scan already running.
    func scan(quietScan: Bool = false) async {
        scanTask?.cancel()
        scanGeneration += 1
        let generation = scanGeneration
        touch()
        isScanning = true
        worried = false
        if !quietScan { speech = Voice.scanStart }
        scanningBins = []

        let scanner = DiskScanner(bins: bins, policy: kerb.policy, installed: kerb.installedWorld())
        let started = Date()
        let task = Task { [weak self] in
            for await event in scanner.scan() {
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
        }
        scanTask = task
        await task.value

        // A newer scan took over; it owns the finishing touches.
        guard generation == scanGeneration else { return }
        scanTask = nil
        scanningBins = []
        isScanning = false
        disk = DiskStats.current()
        log.info("Scan finished in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
        pendingSave?.cancel()
        saveLastScan()
        // Only a look round that reached every bin is remembered: a partial one would read as shrinking.
        let fresh = results.filter { $0.scannedAt >= started }
        if bins.filter({ !$0.isHandPicked }).allSatisfy({ bin in fresh.contains { $0.id == bin.id } }) {
            updateLooks(adding: ScanSnapshot(results: fresh, disk: disk))
        }

        let safe = results.filter { $0.category.safety == .safe }.reduce(0) { $0 + $1.totalBytes }
        var character = settings.character
        let firstScan = character.scansFinished == 0
        character.scansFinished += 1
        character.quietScans = totalReclaimable < 50_000_000 ? character.quietScans + 1 : 0
        settings.character = character
        if !quietScan, let version = whatsNewVersion, !game.isUp {
            // Just updated: that's the news this time, not the look round.
            whatsNewVersion = nil
            speech = Voice.updated(version, headline: WhatsNewNotes.current?.headline)
            act(.waving, for: 2)
            offer(.updated)
        } else if !quietScan {
            sayScanDone(total: totalReclaimable, safe: safe, firstScan: firstScan, quietStreak: character.quietScans)
            offer(.scanFinished)
            offerFindSoon()
        }
        touch()
    }

    /// His line after a look round. When there's nothing to bin, once a session, a nudge towards the game.
    private func sayScanDone(total: Int64, safe: Int64, firstScan: Bool, quietStreak: Int) {
        speech = Voice.scanDone(total: total, safe: safe, firstScan: firstScan, quietStreak: quietStreak)
        let nothing = total == 0 || safe == 0 && total < 50_000_000
        guard nothing, !firstScan, !gameHintShown, !game.isUp else { return }
        gameHintShown = true
        speech = Voice.Game.hint
        gameHintLine = speech
    }

    /// `--ui-smoke`: his line after a look round that found `total`, without scanning anything.
    func announceScanForSmoke(total: Int64, safe: Int64) {
        sayScanDone(total: total, safe: safe, firstScan: false, quietStreak: 0)
    }

    private func handle(_ event: ScanEvent) {
        switch event {
        case .started(let binID):
            scanningBins.insert(binID)
        case .finished(let result):
            scanningBins.remove(result.id)
            log.info("Bin \(result.id, privacy: .public) in: \(result.totalBytes) bytes, \(result.items.count) items")
            if let index = results.firstIndex(where: { $0.id == result.id }) {
                results[index] = result
            } else {
                // Keep the street's order rather than whichever bin finished first.
                let order = bins.firstIndex { $0.id == result.id } ?? bins.count
                let insertAt = results.firstIndex { r in (bins.firstIndex { $0.id == r.id } ?? bins.count) > order } ?? results.count
                results.insert(result, at: insertAt)
            }
            if selectedCategoryID == nil || selectedResult == nil {
                selectedCategoryID = results.max { $0.totalBytes < $1.totalBytes }?.id
            }
            resolveNames(in: result)
            // Saved bin by bin, so a bin stuck behind a permission prompt doesn't stop the rest being kept.
            scheduleSave()
        }
    }

    /// Once a scan for each bin that has them, off the main thread; nothing waits for it. The list
    /// shows the folders' own names until then.
    private func resolveNames(in result: ScanResult) {
        guard AppNameBook.binIDs.contains(result.id) else { return }
        // Things on the kerb too: what's kept or held isn't in the list any more.
        let paths = result.items.prefix(AppNamer.looked).map(\.path) + kerb.kerb.items(inBin: result.id).prefix(AppNamer.looked).map(\.path)
        let world = kerb.installedWorld(), category = result.category
        nameTasks[result.id]?.cancel()
        nameTasks[result.id] = Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                AppNamer.live(world).names(for: paths.map { ($0 as NSString).lastPathComponent })
            }.value
            guard let self, !Task.isCancelled else { return }
            var book = self.names
            book.set(found, for: category)
            if book != self.names { self.names = book }
        }
    }

    @ObservationIgnored private var nameTasks: [String: Task<Void, Never>] = [:]

    private var pendingSave: Task<Void, Never>?

    /// Coalesces the burst of saves as bins finish close together.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            self.saveLastScan()
        }
    }

    private func saveLastScan() {
        let file = LastScanFile(results: results)
        let store = lastScanStore, log = log
        Task.detached(priority: .utility) {
            do { try store.save(file) } catch {
                log.error("Couldn't save last scan: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// The latest comparison of looks round (the last week's, or as far back as there is), for head
    /// office's briefing and each bin's "Up 3 GB in 7 days". Worked out off the main thread at
    /// launch and whenever a look is recorded.
    private(set) var scanChanges: ScanChanges?

    /// Renders and the smoke run: a comparison without a history file.
    func loadSample(changes: ScanChanges?) { scanChanges = changes }
    /// Each update waits for the one before, so two scans close together can't lose a look.
    @ObservationIgnored private var looksUpdate: Task<Void, Never>?

    /// Adds a finished scan to `scan-history.json` (nil: just reads it), then refreshes `scanChanges`.
    /// A failure to save is logged; it never gets in the way of the scan being shown.
    private func updateLooks(adding snapshot: ScanSnapshot?) {
        let previous = looksUpdate, directory = SupportFiles.defaultDirectory, log = log
        looksUpdate = Task { [weak self] in
            await previous?.value
            let changes = await Task.detached(priority: .utility) { () -> ScanChanges? in
                var store = ScanHistoryStore(directory: directory)
                if let snapshot {
                    store.add(snapshot)
                    do { try store.save() } catch {
                        log.error("Couldn't save scan history: \(error.localizedDescription, privacy: .private)")
                    }
                }
                return store.history.changes(since: 7, now: Date())
            }.value
            self?.scanChanges = changes
        }
    }

    // MARK: The kerb

    /// The toolbar's "Put out everything safe".
    func putOutEverythingSafe() {
        guard !game.isUp else { return }
        touch()
        var added = 0
        for result in results where result.category.safety == .safe && !result.category.isTrash {
            added += kerb.putOut(result.items, in: result.category).added
        }
        guard added > 0 else { return }
        sounds.play(.snip)
        if added >= 10 {
            act(.whistling, for: 2.6)
            speech = Voice.bigPutOut(count: added, kerbBytes: kerb.kerb.totalBytes)
        } else {
            speech = Voice.putOut(count: added, kerbBytes: kerb.kerb.totalBytes)
        }
    }

    /// Ticking a row: puts it on the kerb, or takes it back in.
    func toggle(_ item: ScanItem, in category: CleanupCategory) {
        guard !game.isUp, !isBinning else { return }
        listKeys.lastTicked = item.url
        touch()
        if kerb.isOut(item.url) {
            kerb.takeIn([item.url.path])
            speech = Voice.takenBackIn
            sounds.play(.unsnip)
        } else {
            putOut([item], in: category)
        }
    }

    /// A click on a row or its checkbox. With Shift, every row from the last one ticked to this one
    /// goes the way this one does.
    func clicked(_ item: ScanItem, in category: CleanupCategory, extending: Bool) {
        guard extending, let last = listKeys.lastTicked, last != item.url, let result = selectedResult, result.id == category.id,
              let range = rowRange(from: last, to: item.url, in: result) else { return toggle(item, in: category) }
        // Over the data of removed apps, only the row clicked: the rest of it is one at a time.
        let rows = result.tickableTogether(range)
        setAll(!kerb.isOut(item.url), items: rows.contains(item) ? rows : rows + [item], in: category)
        listKeys.lastTicked = item.url
    }

    private func rowRange(from a: URL, to b: URL, in result: ScanResult) -> [ScanItem]? {
        let rows = result.listedRows(limit: DetailView.rowLimit)
        guard let i = rows.firstIndex(where: { $0.url == a }), let j = rows.firstIndex(where: { $0.url == b }) else { return nil }
        return Array(rows[min(i, j)...max(i, j)])
    }

    /// Space on the rows picked with the arrow keys: one toggles; several all go out, or all come in
    /// if they're all out.
    func toggle(rows: [ScanItem]) {
        guard let result = selectedResult else { return }
        let rows = result.tickableTogether(rows)
        if rows.count == 1 { return toggle(rows[0], in: result.category) }
        guard !rows.isEmpty else { return }
        setAll(!rows.allSatisfy { kerb.isOut($0.url) }, items: rows, in: result.category)
    }

    /// What a "Select all" over these shows.
    func tally(_ items: [ScanItem], in category: CleanupCategory) -> TickTally {
        TickTally(items, binID: category.id, kerb: kerb.kerb)
    }

    /// "Select all" / "Deselect all" for a bin or one of its sections. Deselecting takes in only what
    /// this bin has out: not another bin's, nor part of an uninstall.
    func setAll(_ on: Bool, items: [ScanItem], in category: CleanupCategory) {
        guard !game.isUp, !isBinning, !isPuttingOut, !category.isTrash else { return }
        touch()
        if on, items.count > Self.allAtOnce {
            isPuttingOut = true
            Task { [weak self] in
                guard let self else { return }
                let before = self.kerb.kerb.totalBytes
                // What's kept meanwhile stays off: the rules are asked again for every bit.
                let outcome = await self.kerb.putOutBit(by: Self.allAtOnce, items, in: category) { !self.game.isUp && !self.isBinning }
                self.isPuttingOut = false
                self.wentOut(outcome, before: before)
            }
        } else if on {
            putOut(items, in: category)
        } else {
            let paths = kerb.kerb.outOf(items, binID: category.id)
            guard !paths.isEmpty else { return }
            kerb.takeIn(paths)
            speech = Voice.takenBackIn
            sounds.play(.unsnip)
        }
    }

    /// ⌘A and ⇧⌘A in the list: the same as the bin's checkbox.
    func selectAllListed(_ on: Bool) {
        guard canSelectAll(on), let result = selectedResult else { return }
        setAll(on, items: result.putAllItems, in: result.category)
    }

    func canSelectAll(_ on: Bool) -> Bool {
        guard !game.isUp, !isBinning, !isPuttingOut, let result = selectedResult, !result.category.isTrash else { return false }
        let tally = tally(result.putAllItems, in: result.category)
        return on ? tally.state != .all && !tally.isEmpty : tally.ticked > 0
    }

    private func putOut(_ items: [ScanItem], in category: CleanupCategory) {
        let before = kerb.kerb.totalBytes
        wentOut(kerb.putOut(items, in: category), before: before)
    }

    /// More than this go out a bit at a time (about a tenth of a second each).
    private static let allAtOnce = 2_000
    /// A long "Select all" is under way.
    private(set) var isPuttingOut = false

    private func wentOut(_ outcome: (added: Int, refusal: String?), before: Int64) {
        let (added, refusal) = outcome
        if added > 0 {
            worried = false
            sounds.play(.snip)
            let total = kerb.kerb.totalBytes
            // A big armful and he whistles while he works; otherwise a glance at the bin.
            if added >= 10 || total - before >= 2_000_000_000 {
                act(.whistling, for: 2.6)
                speech = Voice.bigPutOut(count: added, kerbBytes: total)
            } else {
                act(.glancing, for: 0.9)
                speech = Voice.putOut(count: added, kerbBytes: total)
            }
            offerKerbWaitingIfWorthIt()
        } else if let refusal {
            speech = refusal
        }
    }

    // MARK: Collection

    /// Takes everything on the kerb to the Trash. `Collector` re-checks every item against
    /// `PathPolicy` (keep list included) and its own source folder.
    @discardableResult
    func collect(trigger: Haul.Trigger = .manual) async -> Lorry.Summary? {
        guard !kerb.kerb.isEmpty, !isBinning else { return nil }
        // Real work: the game steps aside (the street's own controls can't get here while it's up).
        suspendGame()
        if dryRun {
            log.notice("Dry run: collection refused")
            speech = "Dry run. I'm not touching anything."
            return nil
        }
        touch()
        worried = false
        let dropped = kerb.validate()
        guard !kerb.kerb.isEmpty else {
            speech = Voice.kerbTidied(dropped.count)
            return nil
        }
        speech = Voice.collecting(almanac.occasion)
        lorryKerb = streetKerb
        let started = Date()
        lorryStart = started
        sounds.play(.lorry)

        guard let summary = await kerb.collect(trigger: trigger) else { return nil }
        let freed = summary.trip.collectedBytes
        let failures = summary.failed.count
        let before = lifetimeBinned - freed
        if !summary.collected.isEmpty {
            // Off the street at once; the quiet rescan behind it picks up the Trash's new contents.
            let gone = Set(summary.collected.map(\.path))
            for index in results.indices { results[index].items.removeAll { gone.contains($0.url.path) } }
            await scan(quietScan: true)
        }

        let gb: Int64 = 1_000_000_000
        let milestone = [100 * gb, 50 * gb, 10 * gb, gb]
            .first { before < $0 && lifetimeBinned >= $0 }
            .flatMap { Voice.milestone(crossing: $0) }

        if failures > 0 {
            speech = Voice.collectionOutcome(moved: summary.collected.count, bytes: freed, stuck: summary.failed.map(\.problem.code))
            worried = true
        } else if summary.collected.isEmpty {
            speech = Voice.collectionFailed
            worried = true
        } else if let tag = summary.collected.first(where: { $0.uninstall?.role == .app })?.uninstall, milestone == nil {
            speech = Voice.Uninstall.uninstalled(tag.app, leftBehind: tag.leftBehindBytes ?? 0)
            celebrate()
            if trigger == .manual { offer(.collected) }
        } else if let tag = summary.collected.first(where: { $0.uninstall?.isLeftoversOnly == true })?.uninstall, milestone == nil,
                  summary.collected.allSatisfy({ $0.uninstall != nil }) {
            speech = Voice.Uninstall.leftoversCleared(tag.app)
            celebrate()
            if trigger == .manual { offer(.collected) }
        } else {
            speech = milestone ?? Voice.collected(freed, count: summary.collected.count)
            celebrate()
            if trigger == .manual { offer(.collected) }
        }
        // The lorry finishes its round on its own clock (the work above never waited for it);
        // then he waves it off, and anything earned goes on the shelf.
        let tookSomething = !summary.collected.isEmpty
        Task { [weak self] in
            let left = started.addingTimeInterval(LorryRoute.budget).timeIntervalSinceNow
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard let self else { return }
            if self.lorryStart == started {
                self.lorryStart = nil
                self.lorryKerb = StreetKerb()
            }
            guard tookSomething else { return }
            self.act(.waving, for: 1.8)
            self.sounds.play(milestone != nil ? .fanfare : .jingle)
            try? await Task.sleep(for: .seconds(2.2))
            self.checkTrophies(celebrate: true)
        }
        if !summary.collected.isEmpty { onCollected?(summary) }
        touch()
        return summary
    }

    // MARK: Dropped on him

    /// Files or folders dragged onto the street or the menu bar. Each is checked (home only, not
    /// kept, not in the Trash, `PathPolicy`), measured off the main actor, and put out in the bin
    /// that looks there, or the dropped-on-me bin.
    func drop(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        // An app means "uninstall this": its own card, one app at a time. Anything else dropped
        // with it is put out as usual.
        let apps = urls.filter(Self.looksLikeApp)
        if let first = apps.first {
            beginUninstall(first)
            if apps.count > 1 { uninstall?.line = Voice.Uninstall.oneAtATime }
            let rest = urls.filter { !Self.looksLikeApp($0) }
            if !rest.isEmpty { await drop(rest) }
            return
        }
        // Only the menu bar can drop while the game's up (the street refuses): the street takes over.
        suspendGame()
        touch()
        guard !kerb.isCollecting else { return }
        let policy = kerb.policy
        var refusals: [(name: String, why: String)] = []
        var measurable: [URL] = []
        for url in urls {
            if case .denied(let why) = policy.mayBin(url) {
                refusals.append((url.lastPathComponent, why))
            } else {
                measurable.append(url)
            }
        }
        let sized = await Task.detached(priority: .userInitiated) {
            measurable.map { ($0, ItemSize.look($0, policy: policy)) }
        }.value
        var added = 0
        for (url, look) in sized {
            if let hold = look.hold {
                refusals.append((url.lastPathComponent, hold.explanation))
                continue
            }
            switch kerb.drop(url, bytes: look.bytes) {
            case .added: added += 1
            case .alreadyOut: break
            case .refused(let why): refusals.append((url.lastPathComponent, why))
            }
        }
        if added > 0, refusals.isEmpty {
            worried = false
            speech = Voice.droppedOn(count: added, kerbBytes: kerb.kerb.totalBytes)
        } else if added > 0, let first = refusals.first {
            speech = Voice.droppedSome(added: added, refused: refusals.count, firstReason: first.why)
        } else if let first = refusals.first {
            speech = Voice.dropRefused(first.name, why: first.why)
        } else {
            speech = Voice.putOut(count: 1, kerbBytes: kerb.kerb.totalBytes)
        }
        touch()
    }

    // MARK: Settings

    /// The scanning settings changed: new bins at once, a quiet rescan shortly after (so clicking
    /// through a picker doesn't start five scans).
    func applyScanSettings() {
        let scan = settings.scan
        bins = CleanupCategory.street(home: home, scan: scan)
        kerb.bins = CleanupCategory.kerbBins(home: home, scan: scan)
        // Switched-off bins leave the street now; the rest pick up their new descriptions, and
        // the rescan brings their contents in line.
        results = results.compactMap { result in
            guard let bin = bins.first(where: { $0.id == result.id }) else { return nil }
            return ScanResult(category: bin, items: result.items.filter { bin.source(id: $0.sourceID) != nil },
                              note: result.note, unreadableSourceIDs: result.unreadableSourceIDs, scannedAt: result.scannedAt,
                              held: result.held.filter { bin.source(id: $0.sourceID) != nil })
        }
        if let selected = selectedCategoryID, !bins.contains(where: { $0.id == selected }) {
            selectedCategoryID = results.max { $0.totalBytes < $1.totalBytes }?.id
        }
        rescanSoon()
    }

    private func rescanSoon() {
        pendingRescan?.cancel()
        pendingRescan = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, self.launched else { return }
            await self.scan(quietScan: true)
        }
    }

    @ObservationIgnored private var pendingRescan: Task<Void, Never>?

    /// Undoes a haul as far as the Trash allows.
    func putBack(_ haulID: UUID, group: String? = nil) async {
        guard !isBinning, !kerb.isPuttingBack else { return }
        suspendGame()
        touch()
        let reports = await kerb.putBack(haulID, group: group)
        guard !reports.isEmpty else { return }
        let restored = reports.filter(\.outcome.succeeded).count
        let skipped = reports.filter { !$0.outcome.succeeded && $0.outcome != .alreadyBack }.count
        let app = reports.first { $0.item.uninstall?.role == .app && $0.outcome.succeeded }?.item.uninstall?.app
        switch PutBack.result(of: reports) {
        case .all:
            speech = app.map(Voice.Uninstall.putBack) ?? Voice.putBack(count: restored, almanac.occasion)
            worried = false
            act(.sheepish, for: 3)
            offer(.putBack)
        case .some:
            speech = Voice.putBackPartly(restored: restored, skipped: skipped)
            worried = true
            act(.sheepish, for: 3)
        case .none:
            speech = Voice.putBackNothing
            worried = true
        }
        if restored > 0 { await scan(quietScan: true) }
    }

    /// The window came forward: the Trash or the files may have changed while we were away.
    func windowBecameActive() async {
        let dropped = kerb.validate()
        if !dropped.isEmpty { speech = Voice.kerbTidied(dropped.count) }
        await kerb.refreshRestorable()
    }

    // MARK: Emptying the skip

    /// Deletes for good everything the last scan found in the Trash. Only after the user has
    /// confirmed this specific action.
    func emptyTrash() async {
        guard let trash = trashResult, !trash.items.isEmpty, !isBinning else { return }
        suspendGame()
        touch()
        isEmptyingTrash = true
        speech = Voice.emptyingSkip
        let targets = trash.items.map { Collector.Target(item: $0, bin: trash.category) }
        // With the keep list: nothing kept, nor a folder holding it, is deleted for good.
        let policy = kerb.policy
        let reports = await Task.detached(priority: .userInitiated) { Collector(policy: policy).deleteFromTrash(targets) }.value
        isEmptyingTrash = false
        let freed = reports.filter(\.outcome.succeeded).reduce(0) { $0 + $1.item.bytes }
        let failures = reports.filter { !$0.outcome.succeeded }.count
        await kerb.refreshRestorable()
        await scan(quietScan: true)
        if failures > 0 {
            speech = Voice.skipPartly(freed, failures: failures)
            worried = true
        } else {
            speech = Voice.skipEmptied(freed)
            celebrate()
            sounds.play(.jingle)
        }
        if freed > 0 {
            kerb.note(HaulEvent(kind: .skipEmptied, date: Date(), bytes: freed))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                self?.checkTrophies(celebrate: true)
            }
        }
    }

    // MARK: Keeping

    /// What was taken off the street by the last keep, so undo can put it back.
    private var lastKeptItems: [(binID: String, item: ScanItem)] = []

    /// "Keep this": never suggested again. Comes off the kerb and out of the scan.
    func keep(_ item: ScanItem) {
        guard !game.isUp else { return }
        touch()
        guard let entry = kerb.keep(item.url) else { return }
        lastKeptItems = []
        for index in results.indices {
            let kept = results[index].items.filter { entry.touches($0.url) }
            guard !kept.isEmpty else { continue }
            let rest = results[index].items.filter { !entry.touches($0.url) }
            lastKeptItems += kept.map { (results[index].id, $0) }
            results[index].items = rest
        }
        speech = Voice.kept(item.name)
        worried = false
        scheduleSave()
        // The undo is a moment's grace, not a fixture; the keep list itself is editable in Settings.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, self.kerb.lastKept == entry else { return }
            self.kerb.forgetUndo()
            self.lastKeptItems = []
        }
    }

    /// "Add a folder…" in Settings: kept at once, off the street and the kerb. No undo toast; the
    /// list itself is right there.
    func keepFromSettings(_ url: URL) {
        guard let entry = kerb.keep(url) else { return }
        kerb.forgetUndo()
        for index in results.indices {
            results[index].items.removeAll { entry.touches($0.url) }
        }
        scheduleSave()
    }

    /// "Keep this" from somewhere other than a scan row (a proposal card): kept at once, off the
    /// street and the kerb.
    func keep(url: URL) {
        touch()
        guard let entry = kerb.keep(url) else { return }
        kerb.forgetUndo()
        for index in results.indices {
            results[index].items.removeAll { entry.touches($0.url) }
        }
        speech = Voice.kept(url.lastPathComponent)
        scheduleSave()
    }

    /// "Keep this project": nothing inside it is suggested again.
    func keepProject(_ path: String) {
        guard !game.isUp else { return }
        touch()
        let url = URL(fileURLWithPath: path)
        guard let entry = kerb.keep(url) else { return }
        for index in results.indices { results[index].items.removeAll { entry.touches($0.url) } }
        speech = Voice.Projects.keptProject(url.lastPathComponent)
        scheduleSave()
    }

    /// "Keep these": nothing this removed app left is suggested again.
    func keepLeftovers(_ group: ScanResult.LeftoverGroup) {
        guard !game.isUp else { return }
        touch()
        let entries = group.all.compactMap { kerb.keep($0.url) }
        kerb.forgetUndo()
        for index in results.indices {
            results[index].items.removeAll { item in entries.contains { $0.touches(item.url) } }
            results[index].held.removeAll { item in entries.contains { $0.touches(item.url) } }
        }
        speech = Voice.MovedOut.kept(group.name)
        scheduleSave()
    }

    /// Taken off the keep list in Settings: a quiet rescan brings it back onto the street.
    func removeKeepFromSettings(_ path: String) {
        kerb.removeKeep(path: path)
        rescanSoon()
    }

    func undoKeep() {
        touch()
        guard kerb.undoKeep() != nil else { return }
        for (binID, item) in lastKeptItems {
            guard let index = results.firstIndex(where: { $0.id == binID }) else { continue }
            results[index].items.append(item)
            results[index].items.sort { $0.bytes > $1.bytes }
        }
        lastKeptItems = []
        speech = Voice.keepUndone
        scheduleSave()
    }

    // MARK: Personality

    func touch() {
        lastActivity = Date()
        if sleeping {
            sleeping = false
            speech = Voice.wake
        }
    }

    /// Someone clicked the crab.
    /// The parcel's been clicked: he opens it and Sparkle's window follows. Once is enough; it
    /// stays open on the wall until the update's installed or put off.
    func openParcel() {
        guard var parcel, parcel.opened == nil, !game.isUp else { return }
        touch()
        clearReplies()
        parcel.opened = Date()
        self.parcel = parcel
        sounds.play(.snip)
        act(.happy, for: 1.5)
        speech = Voice.parcelOpened(parcel.version)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            self?.performAppAction?(.showUpdate)
        }
    }

    func poke() {
        let wasAsleep = sleeping
        touch()
        worried = false
        let now = Date()
        recentPokes = recentPokes.filter { now.timeIntervalSince($0) < 8 } + [now]
        sessionPokes += 1
        sounds.play(.oi)
        if sessionPokes == Self.pokesForSeagull, !wasAsleep {
            seagullArrives()
        } else if wasAsleep {
            speech = Voice.wake
        } else if recentPokes.count >= 6 {
            speech = Voice.pokedTooMuch
            recentPokes = []
        } else if !isScanning && !isThinking && !isBinning {
            speech = Voice.poke(moment())
            offer(.poked)
        }
        poked = true
        Task {
            try? await Task.sleep(for: .seconds(0.7))
            poked = false
        }
    }

    // MARK: Acting

    /// A moment of acting; it wears off by itself.
    func act(_ mood: CrabMood, for seconds: Double) {
        acting = mood
        actingUntil = Date().addingTimeInterval(seconds)
        actingTask?.cancel()
        actingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.acting = nil
            self.actingUntil = nil
        }
    }

    /// Someone picked a bin (on the street or by its label). He lifts the lid; a bin over 5 GB
    /// gets a wince the first time he sees it.
    func choose(_ binID: String) {
        guard !game.isUp else { return }
        touch()
        binChosen += 1
        guard selectedCategoryID != binID else { return }
        selectedCategoryID = binID
        sounds.play(.lid)
        guard !isScanning, !isBinning, let result = results.first(where: { $0.id == binID }) else { return }
        if result.totalBytes > Dialogue.bigBinBytes, !winced.contains(binID) {
            winced.insert(binID)
            remarked.insert(binID)
            Task { [weak self] in
                // Once he's over there and had a look.
                try? await Task.sleep(for: .seconds(0.6))
                guard let self, self.selectedCategoryID == binID else { return }
                self.act(.wincing, for: 1.6)
                self.speech = Voice.wince(bin: result.category.name, bytes: result.totalBytes, isXcode: binID == "xcode")
                self.offer(.bigBin(binID))
            }
            return
        }
        // The first time each bin is opened this session: what he makes of it.
        guard !remarked.contains(binID), find == nil, replies.isEmpty, !result.items.isEmpty else { return }
        remarked.insert(binID)
        let line = Self.remark(on: result, occasion: almanac.occasion)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            guard let self, self.selectedCategoryID == binID, self.find == nil, self.replies.isEmpty else { return }
            self.speech = line
        }
    }

    /// An enormous file or an ancient one is worth a mention; otherwise his opinion of the bin.
    static func remark(on result: ScanResult, now: Date = Date(), occasion: Almanac.Occasion? = nil) -> String {
        if result.id == CleanupCategory.movedOutID { return Voice.binOpinion(result.id) }
        if let huge = result.items.max(by: { $0.bytes < $1.bytes }), huge.bytes >= 10_000_000_000, !result.category.isTrash {
            return Voice.enormousFile(huge.name, bytes: huge.bytes)
        }
        let calendar = Calendar.current
        if let old = result.items.compactMap({ item in item.modified.map { (item, $0) } }).min(by: { $0.1 < $1.1 }),
           let years = calendar.dateComponents([.year], from: old.1, to: now).year, years >= 5 {
            return Voice.ancientFile(old.0.name, year: calendar.component(.year, from: old.1))
        }
        return Voice.binOpinion(result.id, occasion)
    }

    /// Head office sent a proposal: he holds up the clipboard.
    func proposalArrived(count: Int) {
        act(.clipboard, for: 3.5)
        speech = Voice.proposalArrived(count: count)
    }

    /// A tap on the street while the lorry's out skips its little show. The collection itself
    /// was never waiting for it.
    func skipLorry() {
        lorryStart = nil
        lorryKerb = StreetKerb()
    }

    // MARK: The seagull

    static let pokesForSeagull = 15

    /// Poked enough times in one session: a gull lands on his head for a bit. Harmless.
    private func seagullArrives() {
        let until = Date().addingTimeInterval(9)
        seagullUntil = until
        speech = Voice.seagullEasterEgg
        sounds.play(.squawk)
        act(.wincing, for: 1.2)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            guard let self, self.seagullUntil == until else { return }
            self.seagullUntil = nil
            self.speech = Voice.seagullLeaves
            self.sounds.play(.squawk)
        }
    }

    // MARK: Rummage finds

    /// After a look round, now and then, he holds one interesting thing up. At most once a session.
    private func offerFindSoon() {
        let character = settings.character
        guard !offeredFind, !holdFirstScan,
              Rummage.shouldOffer(settings.general.rummage, lastOffered: character.lastRummage, offeredThisSession: offeredFind)
        else { return }
        let seen = Set(character.rummageSeen)
        Task { [weak self] in
            let apps = await Task.detached(priority: .utility) { Rummage.installedApps() }.value
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, !self.isScanning, !self.isBinning, self.find == nil, !self.offeredFind, !self.holdFirstScan,
                  !self.game.isUp else { return }
            let out = Set(self.kerb.kerb.items.map(\.path))
            guard let pick = Rummage.pick(in: self.results, installedApps: apps, seen: seen,
                                          isOut: { out.contains($0.path) }, turn: character.rummageCount) else { return }
            self.show(pick)
        }
    }

    /// Holds a find up (also used by renders).
    func show(_ pick: RummageFind) {
        clearReplies()
        offeredFind = true
        find = pick
        var character = settings.character
        character.lastRummage = Date()
        character.rummageCount += 1
        character.markSeen(pick.item.url.path)
        settings.character = character
        speech = Voice.rummage(pick, binName: bins.first { $0.id == pick.binID }?.name ?? "the bins")
        sounds.play(.find)
    }

    func keepFind() {
        guard let pick = find else { return }
        find = nil
        keep(url: pick.item.url)
        kerb.note(HaulEvent(kind: .findKept, date: Date(), bytes: pick.item.bytes, name: pick.item.name))
        speech = Voice.rummageKept(pick.item.name)
    }

    func putOutFind() {
        guard let pick = find, !game.isUp else { return }
        find = nil
        touch()
        guard let bin = bins.first(where: { $0.id == pick.binID }) else { return }
        let (added, refusal) = kerb.putOut([pick.item], in: bin)
        if added > 0 {
            sounds.play(.snip)
            speech = Voice.rummagePutOut
            kerb.note(HaulEvent(kind: .findPutOut, date: Date(), bytes: pick.item.bytes, name: pick.item.name))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.checkTrophies(celebrate: true)
            }
        } else if let refusal {
            speech = refusal
        }
    }

    func dismissFind() {
        guard find != nil else { return }
        find = nil
        touch()
        speech = Voice.rummageNotNow
    }

    // MARK: Replies

    /// The "Offer replies" setting.
    var offersReplies: Bool { settings.general.offerReplies }

    /// The "Dress up for the season" setting was switched: what he's saying may be a line for the day.
    func dressUpChanged() {
        guard !isScanning, !isBinning, !isThinking, find == nil, replies.isEmpty else { return }
        speech = settings.general.dressUp ? Voice.greeting(moment()) : Voice.hatOff
    }

    /// What the dialogue provider needs to know, from the stores as they are now.
    func situation(now: Date = Date()) -> Situation {
        var s = Situation()
        let kerbState = kerb.kerb
        let out = Set(kerbState.items.map(\.path))
        s.bins = results.map { r in
            let notOut = out.isEmpty ? r.totalBytes : r.items.reduce(Int64(0)) { out.contains($1.url.path) ? $0 : $0 + $1.bytes }
            return Situation.Bin(id: r.id, name: r.category.name, bytes: r.totalBytes, safety: r.category.safety,
                                 isTrash: r.category.isTrash, bytesNotOut: notOut)
        }
        s.kerbCount = kerbState.count
        s.kerbBytes = kerbState.totalBytes
        s.canPutBack = kerb.canPutBackLatest
        s.binDayOn = settings.binDay.enabled
        if let next = settings.nextCollection {
            let calendar = Calendar.current
            s.daysToBinDay = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: next)).day
        }
        let context = replyContext()
        s.headOfficeAvailable = context.headOfficeAvailable
        s.headOfficeBusy = context.headOfficeBusy
        s.busy = isScanning || isBinning || kerb.isPuttingBack
        s.lifetimeBytes = kerb.history.lifetime.bytes
        s.lifetimeHauls = kerb.history.lifetime.hauls
        s.lastCollection = kerb.history.latest?.date
        let items = results.filter { !$0.category.isTrash }.flatMap(\.items)
        s.biggestItem = items.max { $0.bytes < $1.bytes }.map { .init(name: $0.name, bytes: $0.bytes, modified: $0.modified) }
        s.oldestItem = items.filter { $0.modified != nil }.min { ($0.modified ?? now) < ($1.modified ?? now) }
            .map { .init(name: $0.name, bytes: $0.bytes, modified: $0.modified) }
        s.talkedAbout = dialogueSession.talkedAbout
        s.dismissals = dialogueSession.dismissals
        s.gameAvailable = gameRefusal() == nil && !game.isUp
        s.gameOffered = dialogueSession.offered.contains(Dialogue.gameReplyID)
        s.now = now
        return s
    }

    /// Whether replies may be offered for `event` now (setting, snooze, nothing else up, not nagging).
    func canOffer(_ event: DialogueEvent) -> Bool {
        Dialogue.shouldOffer(event, session: dialogueSession, enabled: settings.general.offerReplies,
                             blocked: find != nil || replyContext().blocked || game.isUp)
    }

    /// Offers replies to go with the line he's just said about `event`, if any make sense.
    func offer(_ event: DialogueEvent) {
        guard canOffer(event) else { return }
        let options = Dialogue.replies(for: event, in: situation())
        guard !options.isEmpty else { return }
        dialogueSession.offered.insert(event.kind)
        dialogueSession.lastOffered = Date()
        present(options, for: speech)
    }

    /// Big enough to mention, and bin day's not about to do it anyway: once a session.
    private func offerKerbWaitingIfWorthIt() {
        let k = kerb.kerb
        guard k.count >= 5 || k.totalBytes >= 500_000_000 else { return }
        let days = situation().daysToBinDay
        guard (days ?? .max) >= 2 else { return }
        offer(.kerbWaiting)
    }

    /// Bin day with things out, and he's been asked to wait (the scheduler's line).
    func offerBinDay() { offer(.binDayToday) }

    /// Memory turned tight while the window's open: one line, "Show me" / "Not now". Never over a
    /// find, the game or a collection; the episode rules (`MemoryEpisodes`) keep it to one.
    func sayMemoryLine(_ line: String) {
        guard !game.isUp, !isBinning, find == nil else { return }
        touch()
        act(.glancing, for: 1.2)
        speech = line
        offer(.memoryTight)
    }

    /// Shows `options` once `line` has finished typing (at once with Reduce Motion); they go when he
    /// says something else, when one's picked, or after a while.
    private func present(_ options: [Reply], for line: String) {
        clearReplies()
        offeredLine = line
        replyPlan = options.map(\.label)
        let typing = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Double(line.count) * 0.022 + 0.35
        replyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(typing))
            guard !Task.isCancelled, let self, self.speech == line, self.offeredLine == line else { return }
            self.replies = options
            self.announce(line, options)
            try? await Task.sleep(for: .seconds(Dialogue.expiry))
            guard !Task.isCancelled, self.replies == options else { return }
            self.replies = []
        }
    }

    /// Takes the replies away (the room in the bubble stays until he says something else).
    func clearReplies() {
        replyTask?.cancel()
        replyTask = nil
        if !replies.isEmpty { replies = [] }
    }

    /// Esc: the replies go, quietly.
    func dismissReplies() {
        guard !replies.isEmpty else { return }
        touch()
        clearReplies()
    }

    /// The 1/2/3 keys.
    func pickReply(at index: Int) {
        guard replies.indices.contains(index) else { return }
        pick(replies[index])
    }

    /// A reply was clicked. Checked again against things as they are now; a stale one is refused.
    func pick(_ reply: Reply) {
        guard replies.contains(reply) else { return }
        touch()
        clearReplies()
        guard Dialogue.stillValid(reply, in: situation()) else {
            speech = Voice.replyStale
            act(.sheepish, for: 1.2)
            return
        }
        sounds.play(.snip)
        if reply.isNotNow { dialogueSession.dismissals += 1 }
        if let action = reply.action { perform(action) }
        guard let next = reply.next else { return }
        if case .smallTalk(let talk, 0) = next { dialogueSession.talkedAbout.insert(talk) }
        let line = Dialogue.line(for: next, in: situation())
        if line.replies.contains(where: { $0.id == Dialogue.gameReplyID }) { dialogueSession.offered.insert(Dialogue.gameReplyID) }
        if case .smallTalk = next { act(.happy, for: 1.2) } else { act(.glancing, for: 0.9) }
        speech = line.text
        if !line.replies.isEmpty { present(line.replies, for: line.text) }
    }

    private func perform(_ action: ReplyAction) {
        switch action {
        case .selectBin(let id):
            choose(id)
        case .putOutSafe:
            putOutEverythingSafe()
        case .putOutBin(let id):
            guard let result = results.first(where: { $0.id == id }) else { return }
            setAll(true, items: result.items, in: result.category)
        case .reviewKerb:
            act(.clipboard, for: 1.5)
            route = .kerb
        case .collect:
            // The window's usual question; nothing moves until it's answered.
            act(.clipboard, for: 1.5)
            collectRequested += 1
        case .putBackLast:
            guard let haul = kerb.latestHaul else { return }
            Task { await putBack(haul.id) }
        case .ask, .openSettings, .showMemory, .showWeighIn, .showUpdate, .showWhatsNew:
            act(.clipboard, for: 1.2)
            performAppAction?(action)
        case .openShelf:
            act(.waving, for: 1.5)
            route = .shelf
        case .rescan:
            Task { await scan() }
        case .showBiggestBin:
            if let biggest = results.filter({ $0.totalBytes > 0 }).max(by: { $0.totalBytes < $1.totalBytes }) {
                choose(biggest.id)
            }
        case .snooze:
            dialogueSession.snoozed = true
            replyPlan = []
            act(.waving, for: 1.5)
            speech = Voice.replySnoozed
        case .dismiss:
            act(.glancing, for: 0.9)
            speech = Voice.replyDismissed
        case .playGame:
            startGame(.reply)
        }
    }

    /// VoiceOver hears his line and what you can say back.
    private func announce(_ line: String, _ options: [Reply]) {
        guard let window = NSApp?.mainWindow else { return }
        let choices = options.enumerated().map { "\($0.offset + 1), \($0.element.label)" }.joined(separator: "; ")
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: "\(line) You can reply: \(choices).",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// `--ui-smoke`: a fresh session for the replies checks (no snooze, no chats had, poke counts
    /// cleared so the seagull doesn't land halfway through).
    func resetRepliesForSmoke() {
        dialogueSession = DialogueSession()
        sessionPokes = 0
        recentPokes = []
        clearReplies()
    }

    /// Renders: a line with replies showing at once.
    func showRepliesForRender(_ options: [Reply], line: String) {
        speech = line
        offeredLine = line
        replyPlan = options.map(\.label)
        replies = options
    }

    // MARK: Trophies

    /// Everything earned so far, from the haul history.
    var trophies: [TrophyAward] { TrophyShelf.awards(history: kerb.history, binRun: settings.character.binRun) }

    /// Anything new goes on the shelf with a little fuss (when `celebrate`).
    func checkTrophies(celebrate: Bool) {
        let awards = trophies
        var character = settings.character
        guard let seen = character.trophiesSeen else {
            character.trophiesSeen = Set(awards.map(\.trophy.rawValue))
            settings.character = character
            return
        }
        let fresh = awards.filter { !seen.contains($0.trophy.rawValue) }
        guard !fresh.isEmpty else { return }
        character.trophiesSeen = seen.union(fresh.map(\.trophy.rawValue))
        settings.character = character
        guard celebrate, let best = fresh.last(where: \.trophy.isBig) ?? fresh.last else { return }
        showTrophy(best)
    }

    func showTrophy(_ award: TrophyAward) {
        newTrophy = award
        speech = Voice.trophyEarned(award.trophy)
        sounds.play(.fanfare)
        self.celebrate()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.newTrophy == award { self?.newTrophy = nil }
        }
    }

    private func celebrate() {
        celebrating = true
        Task {
            try? await Task.sleep(for: .seconds(4))
            celebrating = false
        }
    }
}

// MARK: - Bin Run

extension BinManModel {
    fileprivate func configureGame() {
        game.sounds = sounds
        game.loadRecord = { [weak self] in self?.settings.character.binRun }
        game.saveRecord = { [weak self] record in self?.settings.character.binRun = record }
        game.trophies = { [weak self] record in
            guard let self else { return [] }
            return Set(TrophyShelf.awards(history: self.kerb.history, binRun: record).map(\.trophy))
        }
        game.almanac = { [weak self] in self?.almanac ?? Almanac(season: .autumn, occasion: nil, weather: .clear) }
        game.wearing = { [weak self] in self?.wearingNow ?? .whateverHeLikes }
        game.onLeave = { [weak self] in
            guard let self else { return }
            self.lastActivity = Date()
            // Anything the game earned is on the shelf now; mark it seen, quietly (the card showed it).
            self.checkTrophies(celebrate: false)
        }
    }

    /// Why the game can't start right now, in his words; nil when it can.
    func gameRefusal() -> String? {
        if isBinning || kerb.isPuttingBack { return Voice.Game.refusedBusy }
        if replyContext().welcome { return Voice.Game.refusedWelcome }
        if confirmationOpen || NSApp?.mainWindow?.attachedSheet != nil { return Voice.Game.refusedQuestion }
        return nil
    }

    /// Starts the game (or brings a suspended one back, paused). Refused, with a line, during a
    /// collection, the welcome, or while a question's open. Nothing on the street changes: his
    /// opening line is said in the game, and leaving puts the street back exactly as it was.
    @discardableResult
    func startGame(_ entry: BinRunController.Entry, seed: UInt32? = nil) -> Bool {
        if let refusal = gameRefusal() {
            guard !game.isUp else { return false }
            speech = refusal
            act(.sheepish, for: 1.2)
            return false
        }
        if game.phase == .suspended {
            game.resumeSuspended()
            return true
        }
        guard !game.isUp else { return false }
        lastActivity = Date()
        game.start(entry, seed: seed)
        return true
    }

    /// Space on the street: starts the game while he's still saying the hint.
    func spaceOnStreet() -> Bool {
        guard let hint = gameHintLine, speech == hint, !game.isUp else { return false }
        return startGame(.hint)
    }

    /// Real work arrived (bin day, a notification, the menu bar): the game pauses and steps aside.
    func suspendGame() { game.suspend() }
}

/// `--almanac season/occasion/weather[/eve|day|boxing|after]` or `--almanac 2026-12-25` (debug and
/// renders): pretend it's another day on the street. `--southern` with a date: below the equator.
/// The "Dress up for the season" switch still has the last word.
enum AlmanacOverride {
    nonisolated(unsafe) static var value: Almanac?
    nonisolated(unsafe) static var date: Date?
    nonisolated(unsafe) static var southern: Bool?

    static func almanac(dressUp: Bool) -> Almanac? {
        if let date {
            return Almanac(date: date, southern: southern ?? Almanac.southernHemisphere(), dressUp: dressUp)
        }
        guard let value else { return nil }
        return dressUp ? value : Almanac(season: value.season, occasion: nil, weather: value.weather)
    }

    static func apply(_ args: [String]) {
        guard let i = args.firstIndex(of: "--almanac"), i + 1 < args.count else { return }
        if args.contains("--southern") { southern = true }
        let day = args[i + 1].split(separator: "-").compactMap { Int($0) }
        if day.count == 3 {
            date = Calendar(identifier: .gregorian).date(from: DateComponents(year: day[0], month: day[1], day: day[2], hour: 12))
            return
        }
        let parts = args[i + 1].split(separator: "/").map(String.init)
        let season = parts.first.flatMap(Almanac.Season.init(rawValue:)) ?? .autumn
        let occasion = parts.count > 1 ? Almanac.Occasion(rawValue: parts[1]) : nil
        let weather = parts.count > 2 ? Almanac.Weather(rawValue: parts[2]) ?? .clear : .clear
        let special = parts.count > 3 ? Almanac.ChristmasDay(rawValue: parts[3]) : nil
        value = Almanac(season: season, occasion: occasion, weather: weather, christmasDay: special)
    }
}

/// The update parcel on the street. `arrived` is when its van set off: nil until the street's been
/// seen with it waiting (so the delivery isn't missed), `.distantPast` for one already there at
/// launch. `opened` once he's opened it.
struct StreetParcel: Equatable {
    var version: String
    var arrived: Date?
    var opened: Date?
}
