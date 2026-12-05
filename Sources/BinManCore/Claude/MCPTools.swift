import Foundation

/// The tools head office may call, answered by the app itself (`MCPEndpoint`). All of them only
/// look: they read names, sizes, dates and kinds, never what's inside a file, and none of them
/// changes anything on disk.
/// `propose_cleanup` included: it checks and measures, and the app shows the result as a card.
/// So is `offer_choices`: it checks a question, and the app shows the result as buttons.
///
/// Every path goes through `PathPolicy` with the keep list read fresh from disk. Every walk is
/// bounded by a count limit and the environment's time budget, and says when it stopped short.
public struct MCPTools: Sendable {
    public struct Definition: Sendable {
        public let name: String
        public let description: String
        public let inputSchema: JSONValue
    }

    /// What a call produced: a JSON result for Claude, and whether it's an error Claude should act on.
    public struct Outcome: Sendable, Equatable {
        public let result: JSONValue
        public let isError: Bool
    }

    public let environment: ToolEnvironment

    public init(environment: ToolEnvironment) {
        self.environment = environment
    }

    /// The MCP server's name in `--mcp-config`; tool names reach Claude as `mcp__binman__<tool>`.
    public static let serverName = "binman"
    public static var allowedToolNames: [String] { definitions.map { "mcp__\(serverName)__\($0.name)" } }

    /// Strips the CLI's `mcp__binman__` prefix.
    public static func bareName(_ name: String) -> String {
        let prefix = "mcp__\(serverName)__"
        return name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    }

    // MARK: Definitions

    private static let pathHint = "A path inside the user's home: `~`, `~/Downloads`, or absolute (`/Users/…`)."

    public static let definitions: [Definition] = [
        Definition(
            name: "disk_overview",
            description: """
            The lie of the land: disk size and free space, what Bin Man's last scan found in each of its bins \
            (caches, logs, Xcode, package caches, old downloads, big old files, backups, Trash) with the biggest \
            items, what's already on the kerb waiting for collection, the next bin day, and how many things the \
            user has asked to keep. Cheap; call it first when you need the big picture.
            """,
            inputSchema: ["type": "object", "properties": [:], "additionalProperties": false]),
        Definition(
            name: "list_folder",
            description: """
            Lists what's directly inside one folder, biggest first: name, kind (folder, file, app, package, \
            symlink), size on disk (folders measured recursively, leaving out private places, which are counted in `excludes_private_places`) and when it was last modified. Never shows \
            what's inside a file. Items marked `kept` are on the user's keep list: never propose them. Items \
            marked `off_limits` are private (keys, mail, browser profiles) and can't be looked into. Items \
            marked `turned_down` were suggested before and the user said no or not yet. Says \
            when the list was cut short or measuring ran out of time.
            """,
            inputSchema: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": .string(pathHint)],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 200, "default": 40,
                              "description": "Most items to return (biggest kept). Default 40."],
                ],
                "required": ["path"],
                "additionalProperties": false,
            ]),
        Definition(
            name: "measure",
            description: """
            Measures one file or folder: total size on disk, how many files and folders are inside, when it \
            was last modified, whether it's kept or was turned down before (`turned_down`), and whether Bin Man would \
            accept it in a proposal (and if not, why). Symlinks are reported, never followed. Private places inside aren't counted: `excludes_private_places` \
            says how many the size leaves out.
            """,
            inputSchema: [
                "type": "object",
                "properties": ["path": ["type": "string", "description": .string(pathHint)]],
                "required": ["path"],
                "additionalProperties": false,
            ]),
        Definition(
            name: "largest_items",
            description: """
            Finds the biggest things under a folder. The folder is split into non-overlapping pieces no \
            deeper than `depth` levels (folders at that depth measured whole, plus files and app bundles \
            above it). Things too small to list one by one are summed in `smaller_items_size`. \
            Use it to find where the space went before \
            drilling in with list_folder. Pieces marked `kept` or `turned_down` are as in list_folder.
            """,
            inputSchema: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": .string(pathHint + " Default `~`.")],
                    "depth": ["type": "integer", "minimum": 1, "maximum": 4, "default": 2,
                              "description": "How many levels down to split. Default 2."],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 100, "default": 25,
                              "description": "Most pieces to return. Default 25."],
                ],
                "additionalProperties": false,
            ]),
        Definition(
            name: "find_dev_leftovers",
            description: """
            Hunts for rebuildable developer clutter inside projects nobody has worked on for a while: \
            node_modules, .build, target, Pods, DerivedData, .venv/venv, .next, .gradle, .dart_tool, \
            __pycache__ and similar. Each is only reported when the file that rebuilds it sits next to it \
            (package.json, Package.swift, Cargo.toml, Podfile, a Python manifest plus pyvenv.cfg…), with that \
            evidence, the project's last activity and the size; release output (dist, out) never is. The \
            same rules as Bin Man's "Old projects" bin. Skips ~/Library and hidden folders. Items marked \
            `turned_down` were suggested before and the user said no or not yet.
            """,
            inputSchema: [
                "type": "object",
                "properties": [
                    "root": ["type": "string", "description": .string("Where to start looking. " + pathHint + " Default `~`.")],
                    "stale_days": ["type": "integer", "minimum": 0, "maximum": 3650, "default": 90,
                                   "description": "Only projects with no activity for at least this many days. Default 90."],
                ],
                "additionalProperties": false,
            ]),
        Definition(
            name: "find_app_leftovers",
            description: """
            Looks for settings, caches and support files left behind by apps that are no longer installed, in \
            ~/Library (Application Support, Caches, Preferences, Saved Application State, Logs, HTTPStorages, \
            WebKit, Application Scripts, and sandboxed apps' caches). An item is reported only when no installed \
            app matches it by bundle id or name and no command-line tool of that name exists. Apple's own are \
            skipped, as is anything modified in the last two weeks. Each item carries its evidence and a \
            confidence: check the evidence before proposing, and treat `low` as a question for the user. Items marked \
            in_moved_out_bin are already listed in Bin Man's own "Moved out" bin, which uses the same index of \
            what's installed and stricter rules: point the user there instead of proposing them. Items marked \
            `turned_down` were suggested before and the user said no or not yet.
            """,
            inputSchema: ["type": "object", "properties": [:], "additionalProperties": false]),
        Definition(
            name: "preview_uninstall",
            description: """
            Read-only: what Bin Man's uninstall card would list for one installed app (by name, e.g. "Figma", \
            or the path of its .app): the app, its size, and what in ~/Library belongs to it (matched by bundle \
            id, or only possibly by name), what's left alone as shared or private, or why Bin Man wouldn't \
            uninstall it. It changes nothing and can't start an uninstall; only the user can, by dropping the app \
            on Bin Man. Apps are outside the home folder, so propose_cleanup turns them down.
            """,
            inputSchema: [
                "type": "object",
                "properties": ["app": ["type": "string", "description": "The app's name, or the path of its .app bundle."]],
                "required": ["app"],
                "additionalProperties": false,
            ]),
        Definition(
            name: "memory_overview",
            description: """
            How the Mac is doing for memory (RAM), read-only. Memory pressure (normal, warning or critical: \
            the system's own signal, the one Activity Monitor graphs), the breakdown (app memory, wired, \
            compressed, cached files, free), swap in use, and the user's biggest open apps with their total \
            size including helper processes, process count, how long they've been open, and a reason when one \
            is worth a look. Cached files are memory macOS hands back the moment it's needed, not waste. \
            Nothing can be quit through this or any tool: the user quits apps from Bin Man's Memory panel.
            """,
            inputSchema: ["type": "object", "properties": [:], "additionalProperties": false]),
        Definition(
            name: "propose_cleanup",
            description: """
            The only way to recommend binning things. Touches nothing on disk: Bin Man checks every path \
            (it exists, it isn't private, kept, a whole top-level folder or already in the Trash), measures \
            the ones it accepts, and shows the user a card of them, ticked, which go on the kerb only if the user presses "Put on the \
            kerb". The result says which items are on the card (`accepted`: passed the checks, not agreed to by \
            the user) and which were turned down and why; tell the user honestly. Use one well-evidenced proposal rather than several guesses. Give each \
            item a short, specific reason (what it is and why it's safe), and paths exactly as the tools \
            reported them. An item the user turned down before is still put on the card (they may have asked \
            for it); its row says `turned_down_before`.
            """,
            inputSchema: [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "maxLength": 80,
                              "description": "A short title for the card, e.g. \"Old Xcode rubble\"."],
                    "summary": ["type": "string", "maxLength": 600,
                                "description": "One or two sentences: what this clears and why it's safe."],
                    "items": [
                        "type": "array", "minItems": 1, "maxItems": 50,
                        "items": [
                            "type": "object",
                            "properties": [
                                "path": ["type": "string", "description": .string(pathHint)],
                                "reason": ["type": "string", "description": "Why this one can go, in a few words."],
                            ],
                            "required": ["path", "reason"],
                            "additionalProperties": false,
                        ],
                    ],
                    "confidence": ["type": "string", "enum": ["high", "medium", "low"],
                                   "description": "How sure you are that all of it is safe to bin."],
                ],
                "required": ["title", "summary", "items", "confidence"],
                "additionalProperties": false,
            ]),
        // Appended last so the tools before it, and the prompt cache prefix they make, stay as they were.
        Definition(
            name: "what_changed",
            description: """
            What grew, shrank, turned up or went between Bin Man's looks round, read-only. Compares the latest \
            finished scan with the latest one at least `since_days` days before it (or the oldest kept, and says \
            so): each bin's size then and now, free space then and now, and the items whose size changed most \
            (grown, shrunk, new, gone; only among each bin's 40 biggest). `collected_between` is what the user \
            collected between the two looks: a bin that shrank by about that much shrank because they collected. \
            Kept and private things aren't named, only counted; items marked `turned_down` were suggested before \
            and the user said no or not yet. One look is kept a day for two weeks, then one a week for six months.
            """,
            inputSchema: [
                "type": "object",
                "properties": [
                    "since_days": ["type": "integer", "minimum": 1, "maximum": 180, "default": 7,
                                   "description": "How many days back to compare with. Default 7."],
                ],
                "additionalProperties": false,
            ]),
        // After what_changed, for the same reason: the order before it stays as it was.
        Definition(
            name: "offer_choices",
            description: """
            Asks the user one question with 2 or 3 buttons to answer by, when a judgement depends on something \
            only they know ("Is ~/Archive/2019 yours or a backup?"). Changes nothing anywhere. Clicking a button \
            sends its label as the user's next message, exactly as if they'd typed it; they can also just type. \
            After calling it, end your reply and wait for the answer. One question at a time: a second call in the \
            same turn replaces the first. Labels and the question are shown as plain text (no markdown). Not for \
            things a tool could find out, and not to ask permission for a proposal: the card already asks.
            """,
            inputSchema: [
                "type": "object",
                "properties": [
                    "question": ["type": "string", "maxLength": .int(Int64(ChoiceOffer.questionLimit)),
                                 "description": "One short sentence: what you're asking."],
                    "choices": [
                        "type": "array", "minItems": 2, "maxItems": 3,
                        "items": ["type": "string", "maxLength": .int(Int64(ChoiceOffer.labelLimit))],
                        "description": "2 or 3 different answers, in the user's words, a few words each (\"Mine, keep it\", \"A backup\").",
                    ],
                ],
                "required": ["question", "choices"],
                "additionalProperties": false,
            ]),
    ]

    // MARK: Calling

    /// Runs a tool. Nil when there's no tool by that name. Blocking: walks the disk.
    public func call(_ name: String, arguments: JSONValue) -> Outcome? {
        let args = Args(arguments)
        switch Self.bareName(name) {
        case "disk_overview": return diskOverview()
        case "list_folder": return listFolder(args)
        case "measure": return measure(args)
        case "largest_items": return largestItems(args)
        case "find_dev_leftovers": return findDevLeftovers(args)
        case "find_app_leftovers": return AppLeftovers(environment: environment).find()
        case "preview_uninstall": return previewUninstall(args)
        case "propose_cleanup": return proposeCleanup(args)
        case "memory_overview": return memoryOverview()
        case "what_changed": return whatChanged(args)
        case "offer_choices": return offerChoices(args)
        default: return nil
        }
    }

    var format: ToolFormat { ToolFormat(home: environment.home, now: environment.now()) }

    static func success(_ fields: [String: JSONValue]) -> Outcome { Outcome(result: .object(fields), isError: false) }

    static func refusal(_ message: String, headline: String) -> Outcome {
        Outcome(result: ["error": .string(message), "headline": .string(headline)], isError: true)
    }

    enum Resolved { case ok(String), refused(Outcome) }

    /// Resolves a path argument and checks `mayList`. Refusals say what happened without saying
    /// anything about what's there.
    func resolveListable(_ raw: String?, default fallback: String? = nil, policy: PathPolicy) -> Resolved {
        guard let raw = raw ?? fallback, !raw.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .refused(Self.refusal("A path is needed.", headline: "Needed a path"))
        }
        let format = format
        let expanded = format.expand(raw)
        switch policy.mayList(URL(fileURLWithPath: expanded)) {
        case .allowed(let url):
            // Another disk mounted in home isn't his to look at, nor a folder kept in the cloud (listing
            // it would download it).
            if let entry = Entry.at(url.path) {
                let shown = format.display(url.path)
                if let home = Entry.at(policy.home.path), home.device != entry.device {
                    return .refused(Self.refusal("\(shown) is on another disk. Bin Man keeps to this one.", headline: "Didn't look on another disk"))
                }
                if entry.isDirectoryLike, entry.isDataless {
                    return .refused(Self.refusal("\(shown) is kept in the cloud. Looking would download it, so Bin Man doesn't.", headline: "Left \(shown) in the cloud"))
                }
            }
            return .ok(url.path)
        case .denied(let why):
            let shown = format.display(expanded)
            let headline = why == "It isn't there." ? "Couldn't find \(shown)" : "Wasn't allowed in \(shown)"
            return .refused(Self.refusal("\(shown): \(why)", headline: headline))
        }
    }

    // MARK: disk_overview

    func diskOverview() -> Outcome {
        let env = environment, format = format
        let keep = env.keepList
        var out: [String: JSONValue] = [:]
        var headline = "Checked the disk"
        if let disk = env.disk() {
            out["disk"] = [
                "size": .string(ToolFormat.size(disk.total)), "free": .string(ToolFormat.size(disk.available)),
                "total_bytes": .int(disk.total), "free_bytes": .int(disk.available),
                "used_percent": .int(Int64((disk.usedFraction * 100).rounded())),
            ]
            headline += " · \(ToolFormat.size(disk.available)) free"
        }
        if let scan = env.lastScan {
            let bins: [JSONValue] = scan.bins.map { bin in
                let items = bin.items.filter { keep.entry(touchingResolved: $0.path) == nil }
                var fields: [String: JSONValue] = [
                    "id": .string(bin.id), "name": .string(bin.name), "safety": .string(bin.safety.rawValue),
                    "size": .string(ToolFormat.size(items.reduce(0) { $0 + $1.bytes })),
                    "bytes": .int(items.reduce(0) { $0 + $1.bytes }), "items": .int(Int64(items.count)),
                    "biggest": .array(items.prefix(3).map { item in
                        ["path": .string(format.display(item.path)), "size": .string(ToolFormat.size(item.bytes))]
                    }),
                ]
                if bin.isTrash { fields["is_trash"] = true }
                if let note = bin.note, items.isEmpty { fields["note"] = .string(note) }
                if !bin.unreadableSources.isEmpty { fields["unreadable"] = "macOS wouldn't let Bin Man look in part of this bin (needs Full Disk Access)." }
                return .object(fields)
            }
            out["last_scan"] = .object(["bins": .array(bins)].merging(
                format.dateFields(scan.savedAt).mapKeysPrefix("scanned")) { a, _ in a })
        } else {
            out["last_scan"] = "No scan saved yet. The user can press Scan in Bin Man."
        }
        if let kerb = env.kerb {
            out["kerb"] = ["items": .int(Int64(kerb.count)), "size": .string(ToolFormat.size(kerb.totalBytes)),
                           "bytes": .int(kerb.totalBytes),
                           "note": "On the kerb means waiting for collection; nothing has moved yet."]
        }
        if let schedule = env.preferences?.binDay {
            if schedule.enabled {
                let binDay = BinDay(schedule: schedule, calendar: .current)
                let now = env.now()
                out["bin_day"] = .string(binDay.nextCollection(after: now).map {
                    binDay.describe($0, now: now) + (schedule.collectAutomatically ? " (collects automatically)" : " (asks first)")
                } ?? "set")
            } else {
                out["bin_day"] = "not set"
            }
        }
        out["keep_list"] = .int(Int64(keep.entries.count))
        out["headline"] = .string(headline)
        return Self.success(out)
    }

    // MARK: list_folder

    func listFolder(_ args: Args) -> Outcome {
        let policy = environment.policy, format = format, decisions = environment.decisions
        let path: String
        switch resolveListable(args.string("path"), policy: policy) {
        case .ok(let p): path = p
        case .refused(let outcome): return outcome
        }
        guard let entry = Entry.at(path), entry.isDirectoryLike else {
            return Self.refusal("\(format.display(path)) is a file, not a folder. Use measure for its size.",
                                headline: "\(format.display(path)) is a file")
        }
        let limit = args.int("limit", default: 40, in: 1...200)
        let names: [String]
        do {
            names = try QuietFolder.names(path)
        } catch {
            return Self.refusal("macOS wouldn't let Bin Man look in \(format.display(path)). Full Disk Access in System Settings would let him in.",
                                headline: "Couldn't get into \(format.display(path))")
        }
        let deadline = Deadline(seconds: environment.timeBudget)
        var timedOut = 0, privatePlaces = 0, notLooked = 0
        struct Row { var fields: [String: JSONValue]; var bytes: Int64 }
        var rows: [Row] = []
        for name in names {
            let child = (path as NSString).appendingPathComponent(name)
            guard let e = Entry.at(child) else { continue }
            var fields: [String: JSONValue] = ["name": .string(name), "kind": .string(e.kind.rawValue)]
            fields.merge(format.dateFields(e.modified)) { a, _ in a }
            if !policy.mayListResolved(child) {
                privatePlaces += 1
                fields["off_limits"] = true
                rows.append(Row(fields: fields, bytes: -1))
                continue
            }
            if policy.keep.entry(coveringResolved: child) != nil { fields["kept"] = true }
            fields.merge(format.turnedDownFields(child, in: decisions)) { a, _ in a }
            var bytes: Int64? = e.isDataless ? 0 : e.fileBytes
            if e.isDataless { fields["in_cloud"] = true }
            if e.device != entry.device {
                fields["other_disk"] = true
                rows.append(Row(fields: fields, bytes: -1))
                continue
            }
            if e.isDirectoryLike, !e.isDataless {
                let m = deadline.expired ? nil : BulkSizer.measure(atPath: child, policy: policy, threads: 4, cancel: deadline.flag)
                bytes = m?.complete == true ? m?.bytes : nil
                if bytes == nil { timedOut += 1 }
                privatePlaces += m?.privatePlaces ?? 0
                notLooked += m?.notLooked ?? 0
                fields.merge(format.sizeFields(m)) { a, _ in a }
            } else {
                fields.merge(format.sizeFields(bytes)) { a, _ in a }
            }
            rows.append(Row(fields: fields, bytes: bytes ?? -1))
        }
        rows.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : ($0.fields["name"]?.string ?? "") < ($1.fields["name"]?.string ?? "") }
        let shown = Array(rows.prefix(limit))
        let total = rows.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        var out: [String: JSONValue] = [
            "path": .string(format.display(path)),
            "total_items": .int(Int64(rows.count)),
            "shown": .int(Int64(shown.count)),
            "truncated": .bool(shown.count < rows.count),
            "total_size": .string(ToolFormat.size(total)), "total_bytes": .int(total),
            "items": .array(shown.map { .object($0.fields) }),
            "headline": .string("Had a look in \(format.display(path)) · \(rows.count) item\(rows.count == 1 ? "" : "s")"),
        ]
        out.merge(format.excludes(privatePlaces: privatePlaces, notLooked: notLooked)) { a, _ in a }
        if timedOut > 0 { out["note"] = .string("Ran out of time measuring \(timedOut) folder\(timedOut == 1 ? "" : "s"); their sizes are unknown. Measure them one at a time if they matter.") }
        if shown.count < rows.count { out["note_truncated"] = .string("Showing the biggest \(shown.count) of \(rows.count). Ask for a higher limit to see more.") }
        return Self.success(out)
    }

    // MARK: measure

    func measure(_ args: Args) -> Outcome {
        let policy = environment.policy, format = format
        let path: String
        switch resolveListable(args.string("path"), policy: policy) {
        case .ok(let p): path = p
        case .refused(let outcome): return outcome
        }
        guard let entry = Entry.at(path) else {
            return Self.refusal("\(format.display(path)): It isn't there.", headline: "Couldn't find \(format.display(path))")
        }
        let deadline = Deadline(seconds: environment.timeBudget)
        let m = BulkSizer.measure(atPath: path, policy: policy, threads: 4, cancel: deadline.flag)
        var out: [String: JSONValue] = [
            "path": .string(format.display(path)), "kind": .string(entry.kind.rawValue),
            "size": .string(ToolFormat.size(m.bytes) + (m.complete ? "" : " or more")),
            "bytes": .int(m.bytes), "files": .int(Int64(m.files)), "folders": .int(Int64(m.folders)),
            "complete": .bool(m.complete),
        ]
        out.merge(format.dateFields(entry.modified)) { a, _ in a }
        if policy.keptEntry(for: URL(fileURLWithPath: path)) != nil { out["kept"] = true }
        out.merge(format.turnedDownFields(path, in: environment.decisions)) { a, _ in a }
        out.merge(format.excludes(m)) { a, _ in a }
        switch policy.mayBin(URL(fileURLWithPath: path)) {
        case .allowed:
            out["proposable"] = .bool(m.hold == nil)
            if let hold = m.hold { out["not_proposable_because"] = .string(hold.explanation) }
        case .denied(let why): out["proposable"] = false; out["not_proposable_because"] = .string(why)
        }
        if entry.isDataless { out["in_cloud"] = true }
        if entry.kind == .symlink { out["note"] = "It's a symlink; Bin Man doesn't follow those, so this is the link itself." }
        if !m.complete { out["note"] = "Ran out of time; the size is at least this much." }
        out["headline"] = .string("Measured \(format.display(path)) · \(ToolFormat.spoken(m.bytes))\(m.complete || m.bytes == 0 ? "" : "+")")
        return Self.success(out)
    }

    // MARK: largest_items

    func largestItems(_ args: Args) -> Outcome {
        let policy = environment.policy, format = format, decisions = environment.decisions
        let path: String
        switch resolveListable(args.string("path"), default: "~", policy: policy) {
        case .ok(let p): path = p
        case .refused(let outcome): return outcome
        }
        guard let entry = Entry.at(path), entry.isDirectoryLike else {
            return Self.refusal("\(format.display(path)) is a file, not a folder. Use measure for its size.",
                                headline: "\(format.display(path)) is a file")
        }
        let depth = args.int("depth", default: 2, in: 1...4)
        let limit = args.int("limit", default: 25, in: 1...100)
        let deadline = Deadline(seconds: environment.timeBudget)
        // Split by the weigh-in's own walk, so the same rules hold: nothing private opened or named.
        var options = SurveyOptions(guarded: SurveyOptions.guardedPlaces(for: policy))
        options.floor = 1
        options.depth = depth
        options.filesPerFolder = 1_000
        options.ceiling = 300_000
        let survey = DiskSurvey(policy: policy, root: URL(fileURLWithPath: path), options: options)
        let walk = survey.runToEnd(cancel: deadline.flag)
        var pieces: [SurveyRow] = []
        var smallerBytes: Int64 = 0
        func split(_ names: [String]) {
            for row in survey.folder(names, limit: .max)?.rows ?? [] where row.bytes > 0 {
                if row.kind == .smaller { smallerBytes += row.bytes }
                guard row.isItem else { continue }
                if row.canDrillIn, names.count + 1 < depth { split(names + [row.name]) } else { pieces.append(row) }
            }
        }
        split([])
        let sorted = pieces.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path }
        let shown = sorted.prefix(limit)
        let total = walk.bytes
        let isComplete = walk.state == .finished
        let items: [JSONValue] = shown.map { b in
            var f: [String: JSONValue] = [
                "path": .string(format.display(b.path)),
                "kind": .string(b.kind == .package ? (b.path.lowercased().hasSuffix(".app") ? "app" : "package") : (b.kind == .folder ? "folder" : "file")),
            ]
            f.merge(format.sizeFields(b.bytes)) { a, _ in a }
            f.merge(format.dateFields(Entry.at(b.path)?.modified)) { a, _ in a }
            f.merge(format.excludes(privatePlaces: b.privateInside, notLooked: b.notLookedInside)) { a, _ in a }
            if b.kind != .file { f["files"] = .int(Int64(b.files)) }
            if policy.keep.entry(coveringResolved: b.path) != nil { f["kept"] = true }
            f.merge(format.turnedDownFields(b.path, in: decisions)) { a, _ in a }
            return .object(f)
        }
        var out: [String: JSONValue] = [
            "path": .string(format.display(path)), "depth": .int(Int64(depth)),
            "total_size": .string(ToolFormat.size(total) + (isComplete ? "" : " or more")), "total_bytes": .int(total),
            "pieces": .int(Int64(sorted.count)), "shown": .int(Int64(shown.count)),
            "truncated": .bool(shown.count < sorted.count), "complete": .bool(isComplete),
            "items": .array(items),
        ]
        if smallerBytes > 0 {
            out["smaller_items_size"] = .string(ToolFormat.size(smallerBytes))
            out["smaller_items_bytes"] = .int(smallerBytes)
        }
        if walk.privatePlaces > 0 { out["off_limits_skipped"] = .int(Int64(walk.privatePlaces)) }
        out.merge(format.excludes(privatePlaces: walk.privatePlaces, notLooked: walk.notLookedTotal)) { a, _ in a }
        if !isComplete { out["note"] = "Ran out of time part-way: sizes are a floor and some things may be missing. Narrow the path for a full answer." }
        let biggest = shown.first.map { " · biggest is \(format.display($0.path)) (\(ToolFormat.spoken($0.bytes)))" } ?? ""
        out["headline"] = .string("Sized up \(format.display(path))\(biggest)")
        return Self.success(out)
    }

    // MARK: find_dev_leftovers

    /// The same search as the "Old projects" bin (`ProjectFinder`), from any folder head office names.
    func findDevLeftovers(_ args: Args) -> Outcome {
        let env = environment, policy = env.policy, format = format
        let root: String
        switch resolveListable(args.string("root"), default: "~", policy: policy) {
        case .ok(let p): root = p
        case .refused(let outcome): return outcome
        }
        let staleDays = args.int("stale_days", default: 90, in: 0...3650)
        let deadline = Deadline(seconds: env.timeBudget)
        var finder = ProjectFinder(policy: policy)
        // From home, ~/Library and the Trash are no place for projects.
        finder.limits.maxSearchDepth = 6
        let library = (policy.home.path as NSString).appendingPathComponent("Library")
        let searchRoots: [URL]
        if root == policy.home.path {
            let children = (try? QuietFolder.names(root)) ?? []
            searchRoots = children.filter { !$0.hasPrefix(".") }.map { (root as NSString).appendingPathComponent($0) }
                .filter { path in
                    guard path != library, policy.mayListResolved(path), let e = Entry.at(path) else { return false }
                    return e.kind == .folder && !e.isDataless && e.device == Entry.at(root)?.device
                }.map { URL(fileURLWithPath: $0) }
        } else {
            searchRoots = [URL(fileURLWithPath: root)]
        }
        var search = ProjectSearch()
        for searchRoot in searchRoots {
            // A folder straight under home that is itself a project counts (a search root never is).
            if root == policy.home.path, let names = try? QuietFolder.names(searchRoot.path),
               ProjectRules.isProject(Set(names)) {
                let one = finder.search(projects: [searchRoot.path], olderThanDays: staleDays, now: env.now(), cancel: deadline.flag)
                search.merge(one)
                continue
            }
            search.merge(finder.search(roots: [searchRoot], olderThanDays: staleDays, now: env.now(), cancel: deadline.flag))
            if deadline.expired { break }
        }

        var rows: [(fields: [String: JSONValue], bytes: Int64)] = []
        var timedOut = 0
        let decisions = env.decisions
        for project in search.projects {
            for candidate in project.candidates {
                let m = deadline.expired ? nil : BulkSizer.measure(atPath: candidate.path, policy: policy, threads: 4, cancel: deadline.flag)
                let bytes = m?.complete == true ? m?.bytes : nil
                if bytes == nil { timedOut += 1 }
                var f: [String: JSONValue] = [
                    "path": .string(format.display(candidate.path)), "kind": .string((candidate.path as NSString).lastPathComponent),
                    "project": .string(format.display(project.path)), "evidence": .string(candidate.evidence),
                    "reason": .string(candidate.rule.reason),
                    "project_last_activity": .string(format.ago(project.lastWorked)),
                    "project_last_activity_iso": .string(ToolFormat.iso.string(from: project.lastWorked)),
                ]
                f.merge(format.sizeFields(m)) { a, _ in a }
                f.merge(format.turnedDownFields(candidate.path, in: decisions)) { a, _ in a }
                rows.append((f, bytes ?? -1))
            }
        }
        rows.sort { $0.bytes > $1.bytes }
        let limit = 50
        let shown = rows.prefix(limit)
        let total = rows.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        var out: [String: JSONValue] = [
            "root": .string(format.display(root)), "stale_days": .int(Int64(staleDays)),
            "found": .int(Int64(rows.count)), "shown": .int(Int64(shown.count)), "truncated": .bool(shown.count < rows.count),
            "total_size": .string(ToolFormat.size(total)), "total_bytes": .int(total),
            "skipped_recently_active": .int(Int64(search.active)),
            "complete": .bool(search.complete && !deadline.expired && timedOut == 0),
            "items": .array(shown.map { .object($0.fields) }),
            "headline": .string("Went looking for builder's rubble in \(format.display(root)) · \(rows.count) pile\(rows.count == 1 ? "" : "s"), \(ToolFormat.spoken(total, zero: "nothing"))"),
        ]
        if search.kept > 0 { out["kept_skipped"] = .int(Int64(search.kept)) }
        if search.tooBig > 0 {
            out["skipped_could_not_judge"] = .int(Int64(search.tooBig))
            out["note_could_not_judge"] = "Some projects couldn't be checked for recent work (too big, out of time or kept in the cloud), so they were left out."
        }
        if !search.complete {
            out["note"] = "Ran out of time before looking everywhere. Try a narrower root (e.g. ~/Developer) for a full answer."
        } else if timedOut > 0 {
            out["note"] = .string("Ran out of time measuring \(timedOut) of them.")
        }
        return Self.success(out)
    }

    // MARK: preview_uninstall

    func previewUninstall(_ args: Args) -> Outcome {
        let env = environment, format = format
        guard let raw = args.string("app")?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return Self.refusal("Name an app, or give the path of its .app.", headline: "Needed an app")
        }
        let apps = AppBundlePolicy(roots: env.uninstallRoots, keep: env.keepList, signing: env.signing)
        // A name: the first app in an Applications folder whose file or Info.plist name matches.
        var path = format.expand(raw)
        if !raw.hasPrefix("/") && !raw.hasPrefix("~") {
            let wanted = AppLeftovers.squash(raw.hasSuffix(".app") ? String(raw.dropLast(4)) : raw)
            let installed = AppLeftovers.installed(appFolders: env.uninstallRoots + Self.vendorFolders(in: env.uninstallRoots), commandFolders: [])
            guard let hit = installed.apps.first(where: { $0.names.map(AppLeftovers.squash).contains(wanted) }) else {
                return Self.refusal("No app called \(raw) in the Applications folders.", headline: "Couldn't find \(raw)")
            }
            path = hit.path
        }
        func notAllowed(_ refusal: UninstallRefusal) -> Outcome {
            // Where a link or an alias leads isn't head office's business: it could be anywhere.
            let why: UninstallRefusal = switch refusal {
            case .link: .link(nil)
            case .alias: .alias(nil)
            default: refusal
            }
            let name = (path as NSString).lastPathComponent
            return Self.success(["app": .string(name), "would_uninstall": false, "why_not": .string(why.reason),
                                 "headline": .string("Looked at uninstalling \((name as NSString).deletingPathExtension) · not allowed")])
        }
        // Anywhere but an Applications folder is turned down by its spelling, before anything looks:
        // the answer must be the same whether it's there or not. Nor through a folder that's a link.
        guard apps.isPlaceForApps(path) else { return notAllowed(path.hasPrefix("/System/") ? .apple : .notInApplications) }
        let parent = (path as NSString).deletingLastPathComponent
        guard let real = ProjectFinder.canonicalPath(parent), PathPolicy.samePath(real, parent) else { return notAllowed(.notInApplications) }
        let info: AppBundleInfo
        switch apps.check(URL(fileURLWithPath: path)) {
        case .failure(let refusal): return notAllowed(refusal)
        case .success(let read): info = read
        }
        let planner = UninstallPlanner(policy: env.policy, appFolders: env.uninstallRoots + Self.vendorFolders(in: env.uninstallRoots),
                                       signing: env.signing, world: env.world)
        let plan = planner.plan(for: info, measure: true, now: env.now())
        let items: [JSONValue] = plan.items.map { item in
            var f: [String: JSONValue] = ["path": .string(format.display(item.path)), "kind": .string(item.kind.title),
                                          "confidence": .string(item.confidence.rawValue), "evidence": .string(item.evidence)]
            f.merge(format.sizeFields(item.bytes)) { a, _ in a }
            return .object(f)
        }
        let left: [JSONValue] = plan.leftAlone.map {
            ["path": .string(format.display($0.path)), "kind": .string($0.kind.title), "why": .string($0.why)]
        }
        let total = plan.appBytes + plan.confident.reduce(0) { $0 + $1.bytes }
        return Self.success([
            "app": .string(info.name), "bundle_id": .string(info.bundleID), "version": .string(info.version ?? "unknown"),
            "where": .string(info.path), "app_size": .string(ToolFormat.size(plan.appBytes)),
            "would_uninstall": true, "items": .array(items), "left_alone": .array(left),
            "total_ticked_size": .string(ToolFormat.size(total)),
            "note": "Nothing has changed. Only the user can uninstall, by dropping the app on Bin Man; head office can't put apps on the kerb.",
            "headline": .string("Looked at what uninstalling \(info.name) would take · \(plan.items.count) thing\(plan.items.count == 1 ? "" : "s") besides the app"),
        ])
    }

    /// Vendor folders one level down (`/Applications/Adobe Photoshop 2025`), which hold apps too.
    static func vendorFolders(in roots: [URL]) -> [URL] { UninstallPlanner.appFolders(roots: roots).filter { !roots.contains($0) } }

    // MARK: memory_overview

    /// Apps listed at most. The rest are summed in one line.
    static let memoryAppLimit = 12

    func memoryOverview() -> Outcome {
        guard let look = environment.memory() else {
            return Self.refusal("Bin Man couldn't read the memory figures on this Mac just now.", headline: "Couldn't read the memory")
        }
        let now = environment.now()
        let b = look.reading.breakdown, level = look.reading.level
        let advice = MemoryAdvice.make(level: level, census: look.census,
                                       context: MemoryAdvice.Context(installed: b.physical, now: now))
        func mem(_ bytes: Int64) -> JSONValue { .string(bytes.memoryString) }
        let explained: String = switch level {
        case .normal: "Normal: macOS has room. Big apps and full-looking memory are fine; there's nothing to do."
        case .warning: "Warning: macOS is compressing memory to make room. Quitting an app the user isn't using would help."
        case .critical: "Critical: macOS is short of room and swapping to disk. Quitting an app the user can spare is the fix."
        }
        let shown = look.census.apps.prefix(Self.memoryAppLimit)
        let apps: [JSONValue] = shown.map { app in
            var f: [String: JSONValue] = [
                "name": .string(app.name), "size": mem(app.footprint), "bytes": .int(app.footprint),
                "processes": .int(Int64(app.processCount)),
            ]
            if let open = MemoryFormat.openFor(app.launched, now: now) { f["open_for"] = .string(open) }
            if let launched = app.launched { f["launched_iso"] = .string(ToolFormat.iso.string(from: launched)) }
            if app.isActive { f["frontmost"] = true }
            if app.kind == .menuBar { f["menu_bar_app"] = true }
            if let reason = advice.reason(for: app.id) { f["worth_a_look"] = .string(MemoryFormat.reason(reason)) }
            return .object(f)
        }
        let rest = look.census.apps.dropFirst(Self.memoryAppLimit)
        var out: [String: JSONValue] = [
            "pressure": .string(level.rawValue),
            "pressure_explained": .string(explained),
            "installed": mem(b.physical), "installed_bytes": .int(b.physical),
            "breakdown": [
                "app_memory": mem(b.app), "app_memory_bytes": .int(b.app),
                "wired": mem(b.wired), "wired_bytes": .int(b.wired),
                "compressed": mem(b.compressed), "compressed_bytes": .int(b.compressed),
                "cached_files": mem(b.cachedFiles), "cached_files_bytes": .int(b.cachedFiles),
                "free": mem(b.free), "free_bytes": .int(b.free),
                "cached_files_note": "macOS hands cached files back the moment anything needs the room. Not waste, nothing to clear.",
            ],
            "swap_used": mem(b.swapUsed), "swap_used_bytes": .int(b.swapUsed),
            "apps": .array(apps),
            "background": [
                "size": mem(look.census.background), "bytes": .int(look.census.background),
                "processes": .int(Int64(look.census.backgroundProcesses)),
                "note": "The user's processes that aren't part of a listed app: helpers, menu bar extras, macOS's own services running as the user, and Bin Man. Not offered for quitting.",
            ],
            "advice": .string(advice.nothingToDo ? "Nothing to do." : "Worth a look: " + advice.picks.map(\.name).joined(separator: ", ") + "."),
            "note": "Read-only. Neither Bin Man nor head office can quit anything; the user quits apps from the Memory panel (the gauge in the toolbar). Never suggest purging or \"freeing\" memory.",
        ]
        if !rest.isEmpty {
            out["more_apps"] = .string("\(rest.count) smaller app\(rest.count == 1 ? "" : "s"), \(rest.reduce(Int64(0)) { $0 + $1.footprint }.memoryString) in all")
        }
        var headline = "Checked the memory · pressure \(level.word.lowercased())"
        if let top = look.census.apps.first { headline += " · biggest is \(top.name) (\(top.footprint.memoryString))" }
        out["headline"] = .string(headline)
        return Self.success(out)
    }

    // MARK: what_changed

    /// Items listed at most, across bins.
    static let changedItemLimit = 15
    /// Bins that moved less than this aren't listed: scans differ by a few kilobytes all the time.
    static let binChangeFloor: Int64 = 1_000_000

    func whatChanged(_ args: Args) -> Outcome {
        let env = environment, format = format, now = env.now()
        let days = args.int("since_days", default: 7, in: 1...180)
        let history = env.scanHistory
        guard let changes = history.changes(since: days, now: now) else {
            // Not an error: there's simply nothing to compare yet.
            if let only = history.snapshots.last(where: { $0.takenAt <= now }) {
                return Self.success([
                    "looks_saved": 1, "asked_days": .int(Int64(days)),
                    "only_look": .string(format.ago(only.takenAt)), "only_look_iso": .string(ToolFormat.iso.string(from: only.takenAt)),
                    "note": "Bin Man has only one look round saved so far, so there's nothing to compare it with. A finished scan on another day gives him a second.",
                    "headline": .string("Only one look round so far (\(format.ago(only.takenAt)))"),
                ])
            }
            return Self.success([
                "looks_saved": 0, "asked_days": .int(Int64(days)),
                "note": "No looks round saved yet. One is kept from each scan that finishes; the user can press Scan in Bin Man.",
                "headline": "No looks round saved yet",
            ])
        }
        let policy = env.policy
        let names = Dictionary((env.lastScan?.bins ?? []).map { ($0.id, $0.name) }) { a, _ in a }
        func name(_ id: String) -> String { names[id] ?? id }
        func signed(_ bytes: Int64) -> String {
            bytes > 0 ? "+" + ToolFormat.size(bytes) : bytes < 0 ? "-" + ToolFormat.size(-bytes) : "no change"
        }
        func sizes(was: Int64, now: Int64) -> [String: JSONValue] {
            ["was": .string(ToolFormat.size(was)), "was_bytes": .int(was), "now": .string(ToolFormat.size(now)), "now_bytes": .int(now),
             "change": .string(signed(now - was)), "change_bytes": .int(now - was)]
        }

        // What went on collection between the two looks, less what was put back.
        var collectedBytes: Int64 = 0, collectedItems = 0
        var collectedByBin: [String: Int64] = [:]
        for haul in env.haulHistory?.hauls ?? [] where haul.date > changes.from.takenAt && haul.date <= changes.to.takenAt {
            for item in haul.items where !item.restored {
                collectedBytes += item.bytes
                collectedItems += 1
                collectedByBin[item.binID, default: 0] += item.bytes
            }
        }

        let movedBins = changes.bins.filter { abs($0.change) >= Self.binChangeFloor }
        let bins: [JSONValue] = movedBins.map { bin in
            var f: [String: JSONValue] = ["name": .string(name(bin.id)), "id": .string(bin.id)]
            f.merge(sizes(was: bin.was, now: bin.now)) { a, _ in a }
            if let collected = collectedByBin[bin.id], collected > 0 {
                f["collected_between"] = .string(ToolFormat.size(collected))
                f["collected_between_bytes"] = .int(collected)
            }
            return .object(f)
        }

        // Names only for what may be named: nothing private, nothing kept (counted instead). Checked by
        // spelling, since something gone isn't there to resolve; recorded paths were resolved when scanned.
        var leftOutKept = 0, leftOutPrivate = 0
        var items: [JSONValue] = []
        let decisions = env.decisions
        for item in changes.items {
            if !policy.mayListResolved(item.path) { leftOutPrivate += 1; continue }
            if policy.keep.entry(touchingResolved: item.path) != nil { leftOutKept += 1; continue }
            guard items.count < Self.changedItemLimit else { continue }
            var f: [String: JSONValue] = ["path": .string(format.display(item.path)), "bin": .string(name(item.binID)),
                                          "bin_id": .string(item.binID), "status": .string(item.status.rawValue)]
            f.merge(sizes(was: item.was, now: item.now)) { a, _ in a }
            f.merge(format.turnedDownFields(item.path, in: decisions)) { a, _ in a }
            items.append(.object(f))
        }
        let nameable = changes.items.count - leftOutKept - leftOutPrivate

        var out: [String: JSONValue] = [
            "from": .string(format.ago(changes.from.takenAt)), "from_iso": .string(ToolFormat.iso.string(from: changes.from.takenAt)),
            "to": .string(format.ago(changes.to.takenAt)), "to_iso": .string(ToolFormat.iso.string(from: changes.to.takenAt)),
            "compared_days": .int(Int64(changes.comparedDays)), "asked_days": .int(Int64(days)),
            "bins": .array(bins), "items": .array(items),
            "items_changed": .int(Int64(nameable)), "items_shown": .int(Int64(items.count)),
            "collected_between": [
                "size": .string(ToolFormat.size(collectedBytes)), "bytes": .int(collectedBytes), "items": .int(Int64(collectedItems)),
                "note": "Collected by the user between the two looks, less anything put back. A bin that shrank by about this much shrank because of that, not by itself.",
            ],
            "note": "Bin sizes are what Bin Man's bins found, not the whole disk. Items are only those among each bin's 40 biggest at either look; bins that moved less than 1 MB aren't listed.",
        ]
        if let free = changes.freeSpaceChange, let was = changes.from.freeBytes, let then = changes.to.freeBytes {
            out["free_space_change"] = .string(signed(free))
            out["free_space_change_bytes"] = .int(free)
            out["free_was"] = .string(ToolFormat.size(was))
            out["free_now"] = .string(ToolFormat.size(then))
        }
        if leftOutKept > 0 { out["left_out_kept"] = .int(Int64(leftOutKept)) }
        if leftOutPrivate > 0 { out["left_out_private"] = .int(Int64(leftOutPrivate)) }
        if !changes.reachesBack {
            out["note_reach"] = .string("The oldest look saved is from \(format.ago(changes.from.takenAt)), so this covers \(Self.days(changes.comparedDays)), not the \(Self.days(days)) asked for.")
        }
        var headline = changes.comparedDays == 0 ? "Looked at what changed since earlier today"
            : "Looked at what changed over \(Self.days(changes.comparedDays))"
        if let top = movedBins.first {
            headline += " · \(name(top.id)) \(signed(top.change))"
        } else {
            headline += " · nothing much"
        }
        out["headline"] = .string(headline)
        return Self.success(out)
    }

    static func days(_ n: Int) -> String { "\(n) day\(n == 1 ? "" : "s")" }

    // MARK: propose_cleanup

    public static let maxProposalItems = 50

    func proposeCleanup(_ args: Args) -> Outcome {
        let env = environment, policy = env.policy, format = format
        let title = String((args.string("title") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let summary = String((args.string("summary") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        let confidence = Proposal.Confidence(rawValue: (args.string("confidence") ?? "").lowercased()) ?? .low
        guard let rawItems = args.value("items")?.array, !rawItems.isEmpty else {
            return Self.refusal("A proposal needs at least one item: [{\"path\": …, \"reason\": …}].", headline: "Proposal had nothing in it")
        }
        let trash = (policy.home.path as NSString).appendingPathComponent(".Trash")
        let kerb = env.kerb
        // Never a reason to turn something down: the user may have asked for it. Only said.
        let decisions = env.decisions

        struct Checked { var given: String; var reason: String; var resolved: String; var rejection: String? }
        var checked: [Checked] = []
        for (index, raw) in rawItems.enumerated() {
            let given = raw["path"]?.string ?? ""
            let reason = String((raw["reason"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
            let expanded = format.expand(given)
            var item = Checked(given: given, reason: reason, resolved: expanded)
            if index >= Self.maxProposalItems {
                item.rejection = "Too many in one proposal (\(Self.maxProposalItems) at most)."
            } else if given.trimmingCharacters(in: .whitespaces).isEmpty {
                item.rejection = "No path given."
            } else if !somethingExists(atPath: expanded) {
                item.rejection = "It isn't there."
            } else if Entry.at(expanded)?.kind == .symlink {
                item.rejection = "It's a symlink. Bin Man doesn't follow those; propose the real thing if it matters."
            } else if KerbStore.isInsideApp(expanded) {
                item.rejection = "That's an app (or part of one). Apps are uninstalled by the user dropping them on Bin Man, never proposed."
            } else {
                switch policy.mayBin(URL(fileURLWithPath: expanded)) {
                case .denied(let why):
                    item.rejection = why
                case .allowed(let url):
                    item.resolved = url.path
                    if url.path == trash || PathText.isInside(url.path, trash) {
                        item.rejection = "It's already in the Trash. Emptying the Trash is the user's own job."
                    } else if let hold = policy.hold(url) {
                        item.rejection = hold.explanation
                    }
                }
            }
            checked.append(item)
        }

        // Duplicates and things inside something else on the same card: the outer one covers them.
        let acceptedPaths = checked.filter { $0.rejection == nil }.map(\.resolved)
        var seen = Set<String>()
        for i in checked.indices where checked[i].rejection == nil {
            let path = checked[i].resolved
            if let parent = acceptedPaths.first(where: { PathText.isInside(path.lowercased(), $0.lowercased()) }) {
                checked[i].rejection = "Already covered by \(format.display(parent)) on this card."
            } else if !seen.insert(path.lowercased()).inserted {
                checked[i].rejection = "Listed twice."
            }
        }

        let deadline = Deadline(seconds: env.timeBudget)
        // Measured before anything's said about it: a folder with something private inside is turned down.
        var sizes: [String: BulkSizer.Measurement] = [:]
        for i in checked.indices where checked[i].rejection == nil {
            let m = BulkSizer.measure(atPath: checked[i].resolved, policy: policy, threads: 4,
                                      cancel: deadline.flag)
            if let hold = m.hold { checked[i].rejection = hold.explanation } else { sizes[checked[i].resolved] = m }
        }
        var acceptedBytes: Int64 = 0, acceptedCount = 0
        let items: [JSONValue] = checked.map { item in
            var f: [String: JSONValue] = [
                "path": .string(format.display(item.resolved)), "resolved_path": .string(item.resolved),
                "reason": .string(item.reason),
            ]
            if let rejection = item.rejection {
                f["status"] = "rejected"
                f["why_rejected"] = .string(rejection)
                if item.given != format.display(item.resolved) { f["given_path"] = .string(item.given) }
            } else {
                f["status"] = "accepted"
                let m = sizes[item.resolved]
                let bytes = m?.complete == true ? m?.bytes : nil
                f.merge(format.sizeFields(m)) { a, _ in a }
                if kerb?.contains(path: item.resolved) == true { f["already_on_kerb"] = true }
                f.merge(format.turnedDownFields(item.resolved, in: decisions, key: "turned_down_before")) { a, _ in a }
                acceptedBytes += bytes ?? 0
                acceptedCount += 1
            }
            return .object(f)
        }
        let rejected = checked.count - acceptedCount
        var headline = "Wrote up a proposal · \(acceptedCount) item\(acceptedCount == 1 ? "" : "s"), \(ToolFormat.spoken(acceptedBytes, zero: "nothing"))"
        if rejected > 0 { headline += " · \(rejected) turned down" }
        return Self.success([
            "title": .string(title.isEmpty ? "A tidy-up" : title),
            "summary": .string(summary),
            "confidence": .string(confidence.rawValue),
            "accepted": .int(Int64(acceptedCount)), "rejected": .int(Int64(rejected)),
            "total_size": .string(ToolFormat.size(acceptedBytes)), "total_bytes": .int(acceptedBytes),
            "items": .array(items),
            "note": "Nothing has been moved, and the user hasn't agreed to anything yet: `accepted` means it passed Bin Man's checks and is on the card. The card's items start ticked; they go on the kerb only if the user presses \"Put on the kerb\", and collection moves them to the Trash later, where they can be put back.",
            "headline": .string(headline),
        ])
    }

    // MARK: offer_choices

    /// Checks a question and its choices and says they're showing. Touches nothing: no record, no
    /// setting, no file. The app builds the buttons from this result (never from the request), and a
    /// click only sends the label as the user's next message.
    func offerChoices(_ args: Args) -> Outcome {
        switch ChoiceOffer.checked(id: "", question: args.string("question"), choices: args.value("choices")?.array) {
        case .failure(let problem):
            return Self.refusal(problem.message + " Nothing is showing; call offer_choices again, fixed.",
                                headline: "Couldn't put that question")
        case .success(let offer):
            return Self.success([
                "question": .string(offer.question),
                "choices": .array(offer.choices.map { .string($0) }),
                "showing": true,
                "answered": false,
                "note": "The buttons are showing under your message. Nothing has been answered yet. End your reply now and wait: the user's answer comes as their next message, either one of these labels or their own words. One question at a time: calling offer_choices again this turn replaces these buttons.",
                "headline": .string("Put a question to you · \(offer.choices.count) answers to pick from"),
            ])
        }
    }
}

// MARK: - Arguments

/// Lenient reading of tool arguments: numbers may arrive as strings, out-of-range values are
/// clamped rather than refused (a refusal costs a round trip and teaches Claude nothing).
struct Args {
    let raw: JSONValue
    init(_ raw: JSONValue) { self.raw = raw }

    func value(_ key: String) -> JSONValue? {
        guard let v = raw[key], !v.isNull else { return nil }
        return v
    }

    func string(_ key: String) -> String? {
        switch value(key) {
        case .string(let s): s
        case .int(let i): String(i)
        default: nil
        }
    }

    func int(_ key: String, default fallback: Int, in range: ClosedRange<Int>) -> Int {
        let v: Int
        switch value(key) {
        case .int(let i): v = Int(clamping: i)
        case .double(let d) where d.isFinite: v = Int(d)
        case .string(let s): v = Int(s.trimmingCharacters(in: .whitespaces)) ?? fallback
        default: v = fallback
        }
        return min(max(v, range.lowerBound), range.upperBound)
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    /// `modified` → `scanned`, `modified_iso` → `scanned_iso`.
    func mapKeysPrefix(_ prefix: String) -> [String: JSONValue] {
        Dictionary(uniqueKeysWithValues: map { (key, value) in
            (key.replacingOccurrences(of: "modified", with: prefix), value)
        })
    }
}
