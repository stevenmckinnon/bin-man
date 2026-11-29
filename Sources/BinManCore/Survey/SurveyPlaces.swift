import Foundation

/// What's known about a place in the survey, from a short list written by hand. Anything not on it
/// is unknown and stays unknown: nothing here ever says something is safe.
public struct SurveyPlace: Sendable, Equatable {
    /// Plain words for the row.
    public let note: String
    /// Set when it shouldn't be put out by hand (here or anywhere inside): what to do instead.
    public let handsOff: String?

    init(_ note: String, handsOff: String? = nil) {
        self.note = note
        self.handsOff = handsOff
    }

    private static let simulators = "Remove simulators in Xcode (Window › Devices and Simulators), not by hand."
    private static let virtualMachine = "Remove it in the app that runs it, not by hand."

    /// Below home, lowercased.
    static let table: [String: SurveyPlace] = [
        "applications": SurveyPlace("Apps installed just for you. To uninstall one, drop it on me."),
        "desktop": SurveyPlace("What's on your desktop."),
        "documents": SurveyPlace("Your documents."),
        "downloads": SurveyPlace("Everything you've downloaded and not moved."),
        "movies": SurveyPlace("Films, recordings and video projects."),
        "music": SurveyPlace("Music, and what your music apps keep."),
        "pictures": SurveyPlace("Pictures. Photos libraries are private, so they're not weighed."),
        ".trash": SurveyPlace("Already in the Trash. It takes up room until the Trash is emptied."),
        "library": SurveyPlace("Where your apps and macOS keep their things."),
        "library/application support": SurveyPlace("Apps' own data. Some of it is the only copy there is."),
        "library/caches": SurveyPlace("Temporary files apps keep to be quicker."),
        "library/containers": SurveyPlace("Sandboxed apps keep their documents and settings here."),
        "library/group containers": SurveyPlace("Data shared between apps from the same maker."),
        "library/developer": SurveyPlace("Xcode's workings: builds, device support, simulators."),
        "library/developer/coresimulator": SurveyPlace("Simulators, run by Xcode.", handsOff: simulators),
        "library/developer/coresimulator/caches": SurveyPlace("Simulator caches."),
        "library/developer/coresimulator/devices": SurveyPlace("Simulator devices, with the apps and data on them. Remove in Xcode, not by hand.", handsOff: simulators),
        "library/developer/xcuitestdevices": SurveyPlace("Simulators Xcode made for UI tests.", handsOff: simulators),
        "library/developer/xctestdevices": SurveyPlace("Simulators Xcode made for tests.", handsOff: simulators),
        "library/developer/xcode/archives": SurveyPlace("Archived app builds, with the symbols for crash reports from them."),
        "library/developer/xcode/deriveddata": SurveyPlace("Xcode's build products."),
        "library/developer/xcode/userdata": SurveyPlace("Your Xcode settings, snippets and keys."),
        "library/application support/mobilesync": SurveyPlace("iPhone and iPad backups."),
        "library/application support/mobilesync/backup": SurveyPlace("iPhone and iPad backups. Finder can manage these too, with the device plugged in."),
        "library/application support/claude": SurveyPlace("Claude's app data, which can include a virtual machine it works in.",
                                                           handsOff: "Claude looks after this. Clear it in Claude's own settings, not by hand."),
        ".claude": SurveyPlace("Claude Code's settings and saved conversations."),
        "library/containers/com.docker.docker": SurveyPlace("Docker's disk: images, containers and volumes.",
                                                             handsOff: "Clear it in Docker (or with its prune commands), not by hand."),
        "library/group containers/huaq24hbr6.dev.orbstack": SurveyPlace("OrbStack's disk: containers and Linux machines.",
                                                                         handsOff: "Clear it in OrbStack, not by hand."),
        ".orbstack": SurveyPlace("OrbStack's files.", handsOff: "Clear it in OrbStack, not by hand."),
        ".colima": SurveyPlace("Colima's virtual machine and its containers.", handsOff: "Remove it with Colima, not by hand."),
        ".lima": SurveyPlace("Lima's virtual machines.", handsOff: "Remove them with Lima, not by hand."),
        "parallels": SurveyPlace("Parallels' virtual machines.", handsOff: virtualMachine),
        "virtual machines.localized": SurveyPlace("VMware's virtual machines.", handsOff: virtualMachine),
        "virtualbox vms": SurveyPlace("VirtualBox's virtual machines.", handsOff: virtualMachine),
        "library/application support/virtualbuddy": SurveyPlace("VirtualBuddy's virtual machines.", handsOff: virtualMachine),
        "library/containers/com.utmapp.utm": SurveyPlace("UTM's virtual machines.", handsOff: virtualMachine),
        "library/application support/steam": SurveyPlace("Steam and its games.", handsOff: "Uninstall games in Steam, not by hand."),
        ".android/avd": SurveyPlace("Android emulators.", handsOff: "Remove them in Android Studio's Device Manager, not by hand."),
        "library/android/sdk": SurveyPlace("The Android SDK.", handsOff: "Remove parts of it in Android Studio's SDK Manager, not by hand."),
        ".ollama": SurveyPlace("Ollama and its models. Big files looks after the models, whole."),
        ".ollama/models": SurveyPlace("Models Ollama has downloaded. Big files looks after these, as one thing."),
        ".lmstudio": SurveyPlace("LM Studio and its models. Big files looks after whole models."),
        ".lmstudio/models": SurveyPlace("Models LM Studio has downloaded. Big files looks after whole ones."),
        ".cache/lm-studio": SurveyPlace("LM Studio's older folder. Big files looks after whole models."),
        ".cache/lm-studio/models": SurveyPlace("Models LM Studio has downloaded. Big files looks after whole ones."),
        ".cache": SurveyPlace("Where command-line tools keep their caches."),
        ".cache/huggingface": SurveyPlace("Models and data sets from Hugging Face. Big files looks after whole ones."),
        ".cache/huggingface/hub": SurveyPlace("Models and data sets from Hugging Face. Big files looks after whole ones."),
        ".npm": SurveyPlace("npm's cache and logs."),
        ".cargo": SurveyPlace("Rust's package manager: its cache and installed tools."),
        ".rustup": SurveyPlace("Rust toolchains.", handsOff: "Remove toolchains with rustup, not by hand."),
        ".gradle": SurveyPlace("Gradle's caches and downloads."),
        ".nvm": SurveyPlace("Versions of Node installed with nvm.", handsOff: "Remove versions with nvm, not by hand."),
        ".pyenv": SurveyPlace("Versions of Python installed with pyenv.", handsOff: "Remove versions with pyenv, not by hand."),
        ".vscode": SurveyPlace("Visual Studio Code's extensions."),
        ".cursor": SurveyPlace("Cursor's extensions and data."),
    ]

    private static let virtualMachineExtensions: Set<String> = ["pvm", "vmwarevm", "utm", "vbox", "qcow2"]

    /// What's known about exactly this place. `relative`: below home.
    public static func known(_ relative: String) -> SurveyPlace? {
        let lower = relative.lowercased()
        if let place = table[lower] { return place }
        if virtualMachineExtensions.contains((lower as NSString).pathExtension) {
            return SurveyPlace("A virtual machine: a whole computer in one file.", handsOff: virtualMachine)
        }
        return nil
    }

    /// Why this shouldn't be put out by hand: it, or something it's inside, is looked after by an app.
    public static func handsOff(_ relative: String) -> String? {
        var at = relative.lowercased()
        // Simulator caches are the one part of CoreSimulator a bin looks after.
        if (at + "/").hasPrefix("library/developer/coresimulator/caches/") { return nil }
        while !at.isEmpty {
            if let why = known(at)?.handsOff { return why }
            guard let slash = at.lastIndex(of: "/") else { return nil }
            at = String(at[..<slash])
        }
        return nil
    }
}

/// Which bin looks after a place, if one does.
public enum SurveyBins {
    /// The bin that has this very thing in its last scan, else the bin that looks in this folder.
    /// `listed`: path to bin id, from the scan. Bins that only take narrow things out of big folders
    /// (big old files, old projects) count only for what they've actually listed.
    public static func bin(for path: String, bins: [CleanupCategory], listed: [String: String] = [:]) -> CleanupCategory? {
        if let id = listed[path], let bin = bins.first(where: { $0.id == id }) { return bin }
        // (`standardizedFileURL`, which sources keep, drops the `/private` that `realpath` adds.)
        func canonical(_ path: String) -> String {
            let lower = path.lowercased()
            return lower.hasPrefix("/private/") ? String(lower.dropFirst("/private".count)) : lower
        }
        let lower = canonical(path)
        var best: (bin: CleanupCategory, length: Int)?
        for bin in bins where !bin.isHandPicked {
            for source in bin.sources {
                switch source.strategy {
                // (What a removed app left counts only once "Moved out" has listed it.)
                case .largeOldFiles, .oldProjects, .handPicked, .movedOut: continue
                case .children, .childrenOlderThan, .wholeFolder, .models: break
                }
                let root = canonical(source.root.path)
                if case .models = source.strategy {
                    // The models, the folder they're in, and the tool's own folder around that.
                    let around = (root as NSString).deletingLastPathComponent
                    let isTools = [".ollama", ".lmstudio", "lm-studio", "huggingface"].contains((around as NSString).lastPathComponent)
                    if lower == root || lower.hasPrefix(root + "/") || (isTools && lower == around), root.count > (best?.length ?? -1) {
                        best = (bin, root.count)
                    }
                    continue
                }
                if lower == root {
                    if root.count > (best?.length ?? -1) { best = (bin, root.count) }
                } else if lower.hasPrefix(root + "/") {
                    // "Old downloads" only takes old ones, and a source can leave some children alone.
                    if case .childrenOlderThan = source.strategy { continue }
                    let child = path.suffix(lower.count - root.count - 1).split(separator: "/").first.map(String.init) ?? ""
                    if source.excludedPrefixes.contains(where: { child.hasPrefix($0) }) { continue }
                    if root.count > (best?.length ?? -1) { best = (bin, root.count) }
                }
            }
        }
        return best?.bin
    }
}

/// Whether a row may be put out, asked of the kerb itself, plus what the survey knows that the kerb
/// doesn't. Only ever tighter than `KerbStore.drop`.
public enum SurveyPutOut {
    public enum Verdict: Sendable, Equatable {
        case allowed
        case out
        case refused(String)

        public var isAllowed: Bool { self == .allowed }
        public var reason: String? { if case .refused(let why) = self { why } else { nil } }
    }

    static let privateInside = "There's something private inside. I won't put out a folder with that in it."
    static let notLookedInside = "There are places inside I couldn't look in, so I can't say what would go with it."
    static let cloudInside = "Some of it is kept in the cloud. Binning it here could delete it everywhere."
    static let movedOut = "A removed app left it. Put it out from the Moved out bin, which checks that the app's really gone."
    static let unfinished = "Not weighed all the way through yet."

    /// Blocking (it looks at the disk the way `drop` does): call off the main thread for lists.
    /// `bin`: the one that has it listed, or looks after its folder (`SurveyBins`). What "Moved out"
    /// has listed is only put out from there, where collection checks again that nobody owns it.
    public static func verdict(for row: SurveyRow, kerb: KerbStore, bins: [CleanupCategory], policy: PathPolicy,
                               bin: CleanupCategory? = nil) -> Verdict {
        guard row.isItem else { return .refused("It isn't one thing.") }
        if kerb.contains(path: row.path) { return .out }
        if row.isMeasuring || row.isPartial { return .refused(unfinished) }
        guard let relative = policy.relativeToHome(row.path), !relative.isEmpty else { return .refused("It's outside your home folder.") }
        if let why = SurveyPlace.handsOff(relative) { return .refused(why) }
        if bin?.id == CleanupCategory.movedOutID { return .refused(movedOut) }
        if row.privateInside > 0 || PathPolicy.holdsSensitive(relative) != nil { return .refused(privateInside) }
        // The kerb's own answer, on a copy that's thrown away.
        var copy = kerb
        switch copy.drop(URL(fileURLWithPath: row.path), bytes: row.bytes, bins: bins, policy: policy).outcome {
        case .refused(let why): return .refused(why)
        case .alreadyOut: return .out
        case .added: break
        }
        if row.notLookedInside > 0 { return .refused(notLookedInside) }
        if row.cloudInside > 0 { return .refused(cloudInside) }
        // The keep list is asked about the thing and its folders; here, about what's inside it too.
        let prefix = row.path.lowercased() + "/"
        if let kept = policy.keep.entries.first(where: { $0.path.lowercased().hasPrefix(prefix) }) {
            return .refused("\(kept.name) is inside it, and you asked me to keep that.")
        }
        return .allowed
    }

    /// Looks again, right before it goes on the kerb: the survey may be an hour old. Blocking.
    /// Nil bytes when it isn't there any more.
    public static func fresh(_ row: SurveyRow, policy: PathPolicy, cancel: CancellationFlag? = nil) -> SurveyRow? {
        var st = stat()
        guard lstat(row.path, &st) == 0 else { return nil }
        var now: SurveyRow
        switch st.st_mode & S_IFMT {
        case S_IFDIR:
            let options = SurveyOptions(guarded: SurveyOptions.guardedPlaces(for: policy))
            let survey = DiskSurvey(policy: policy, root: URL(fileURLWithPath: row.path), options: options)
            let p = survey.runToEnd(cancel: cancel)
            now = SurveyRow(kind: row.kind == .package ? .package : .folder, name: row.name, path: row.path, bytes: p.bytes, files: p.files)
            now.privateInside = p.privatePlaces
            now.notLookedInside = p.notLookedTotal
            now.cloudInside = p.cloudFiles
            now.isPartial = p.isPartial
        case S_IFREG:
            now = SurveyRow(kind: .file, name: row.name, path: row.path, bytes: Int64(st.st_blocks) * 512, files: 1)
            if st.st_flags & UInt32(SF_DATALESS) != 0 { now.cloudInside = 1 }
        default:
            return nil
        }
        return now
    }

    /// Worth saying "I don't know what this is. You do.": no bin looks after it, or it's big.
    public static func needsNote(_ row: SurveyRow, bin: CleanupCategory?) -> Bool {
        bin == nil || row.bytes >= 1_000_000_000
    }
}
