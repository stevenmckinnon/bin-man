import Foundation

/// The tools head office may call through `BinMan --mcp`. All of them only look: they read names,
/// sizes, dates and kinds, never what's inside a file, and none of them changes anything on disk.
/// `propose_cleanup` included: it checks and measures, and the app shows the result as a card.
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
            symlink), size on disk (folders measured recursively) and when it was last modified. Never shows \
            what's inside a file. Items marked `kept` are on the user's keep list: never propose them. Items \
            marked `off_limits` are private (keys, mail, browser profiles) and can't be looked into. Says \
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
            was last modified, whether it's kept, and whether Bin Man would accept it in a proposal (and if \
            not, why). Symlinks are reported, never followed.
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
            above it), so the sizes add up to the total. Use it to find where the space went before \
            drilling in with list_folder.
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
            Hunts for rebuildable developer clutter inside projects nobody has touched for a while: \
            node_modules, .build, target, Pods, DerivedData, .venv/venv, dist/build output, .next, .gradle, \
            .dart_tool and similar. Each is only reported when the project marker that makes it rebuildable \
            sits next to it (package.json, Package.swift, Cargo.toml, Podfile, pyvenv.cfg…), with that \
            evidence, the project's last activity and the size. Skips ~/Library and hidden folders.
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
            confidence: check the evidence before proposing, and treat `low` as a question for the user.
            """,
            inputSchema: ["type": "object", "properties": [:], "additionalProperties": false]),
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
            the ones it accepts, and shows the user a card where they tick what they agree with and put it on \
            the kerb. The result tells you which items were accepted and which were turned down and why; \
            tell the user honestly. Use one well-evidenced proposal rather than several guesses. Give each \
            item a short, specific reason (what it is and why it's safe), and paths exactly as the tools \
            reported them.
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
        case "propose_cleanup": return proposeCleanup(args)
        case "memory_overview": return memoryOverview()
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
                let items = bin.items.filter { keep.entry(coveringResolved: $0.path) == nil }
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
        let policy = environment.policy, format = format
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
            names = try FileManager.default.contentsOfDirectory(atPath: path)
        } catch {
            return Self.refusal("macOS wouldn't let Bin Man look in \(format.display(path)). Full Disk Access in System Settings would let him in.",
                                headline: "Couldn't get into \(format.display(path))")
        }
        let deadline = Deadline(seconds: environment.timeBudget)
        var timedOut = 0
        struct Row { var fields: [String: JSONValue]; var bytes: Int64 }
        var rows: [Row] = []
        for name in names {
            let child = (path as NSString).appendingPathComponent(name)
            guard let e = Entry.at(child) else { continue }
            var fields: [String: JSONValue] = ["name": .string(name), "kind": .string(e.kind.rawValue)]
            fields.merge(format.dateFields(e.modified)) { a, _ in a }
            if !policy.mayListResolved(child) {
                fields["off_limits"] = true
                rows.append(Row(fields: fields, bytes: -1))
                continue
            }
            if policy.keep.entry(coveringResolved: child) != nil { fields["kept"] = true }
            var bytes: Int64? = e.fileBytes
            if e.isDirectoryLike {
                bytes = deadline.expired ? nil : BulkSizer.allocatedSize(atPath: child, threads: 4, cancel: deadline.flag)
                if bytes == nil { timedOut += 1 }
            }
            fields.merge(format.sizeFields(bytes)) { a, _ in a }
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
        let m = BulkSizer.measure(atPath: path, threads: 4, cancel: deadline.flag)
        var out: [String: JSONValue] = [
            "path": .string(format.display(path)), "kind": .string(entry.kind.rawValue),
            "size": .string(ToolFormat.size(m.bytes) + (m.complete ? "" : " or more")),
            "bytes": .int(m.bytes), "files": .int(Int64(m.files)), "folders": .int(Int64(m.folders)),
            "complete": .bool(m.complete),
        ]
        out.merge(format.dateFields(entry.modified)) { a, _ in a }
        if policy.keptEntry(for: URL(fileURLWithPath: path)) != nil { out["kept"] = true }
        switch policy.mayBin(URL(fileURLWithPath: path)) {
        case .allowed: out["proposable"] = true
        case .denied(let why): out["proposable"] = false; out["not_proposable_because"] = .string(why)
        }
        if entry.kind == .symlink { out["note"] = "It's a symlink; Bin Man doesn't follow those, so this is the link itself." }
        if !m.complete { out["note"] = "Ran out of time; the size is at least this much." }
        out["headline"] = .string("Measured \(format.display(path)) · \(ToolFormat.spoken(m.bytes))\(m.complete || m.bytes == 0 ? "" : "+")")
        return Self.success(out)
    }

    // MARK: largest_items

    func largestItems(_ args: Args) -> Outcome {
        let policy = environment.policy, format = format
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
        let walk = FileWalker.buckets(under: path, depth: depth, cancel: deadline.flag) { policy.mayListResolved($0) }
        let sorted = walk.buckets.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        let shown = sorted.prefix(limit)
        let total = walk.buckets.reduce(Int64(0)) { $0 + $1.bytes }
        let items: [JSONValue] = shown.map { b in
            var f: [String: JSONValue] = [
                "path": .string(format.display(b.path)),
                "kind": .string(b.isPackage ? (b.path.lowercased().hasSuffix(".app") ? "app" : "package") : (b.isDirectory ? "folder" : "file")),
            ]
            f.merge(format.sizeFields(b.bytes)) { a, _ in a }
            f.merge(format.dateFields(b.modified)) { a, _ in a }
            if b.isDirectory { f["files"] = .int(Int64(b.files)) }
            if policy.keep.entry(coveringResolved: b.path) != nil { f["kept"] = true }
            return .object(f)
        }
        var out: [String: JSONValue] = [
            "path": .string(format.display(path)), "depth": .int(Int64(depth)),
            "total_size": .string(ToolFormat.size(total) + (walk.complete ? "" : " or more")), "total_bytes": .int(total),
            "pieces": .int(Int64(sorted.count)), "shown": .int(Int64(shown.count)),
            "truncated": .bool(shown.count < sorted.count), "complete": .bool(walk.complete),
            "items": .array(items),
        ]
        if walk.skipped > 0 { out["off_limits_skipped"] = .int(Int64(walk.skipped)) }
        if !walk.complete { out["note"] = "Ran out of time part-way: sizes are a floor and some things may be missing. Narrow the path for a full answer." }
        let biggest = shown.first.map { " · biggest is \(format.display($0.path)) (\(ToolFormat.spoken($0.bytes)))" } ?? ""
        out["headline"] = .string("Sized up \(format.display(path))\(biggest)")
        return Self.success(out)
    }

    // MARK: find_dev_leftovers

    /// Rebuildable folders and the files that prove they're rebuildable (any one will do).
    static let devLeftovers: [String: [String]] = [
        "node_modules": ["package.json"],
        ".build": ["Package.swift"],
        "target": ["Cargo.toml", "pom.xml", "build.sbt"],
        "Pods": ["Podfile"],
        "DerivedData": [],
        ".venv": ["@pyvenv.cfg"],
        "venv": ["@pyvenv.cfg"],
        "dist": ["package.json", "pyproject.toml", "setup.py"],
        "build": ["package.json", "build.gradle", "build.gradle.kts", "setup.py", "pyproject.toml"],
        ".next": ["package.json"],
        ".nuxt": ["package.json"],
        ".svelte-kit": ["package.json"],
        ".angular": ["package.json", "angular.json"],
        ".turbo": ["package.json"],
        ".parcel-cache": ["package.json"],
        ".gradle": ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"],
        ".dart_tool": ["pubspec.yaml"],
        ".tox": ["tox.ini", "pyproject.toml", "setup.py"],
    ]

    func findDevLeftovers(_ args: Args) -> Outcome {
        let env = environment, policy = env.policy, format = format
        let root: String
        switch resolveListable(args.string("root"), default: "~", policy: policy) {
        case .ok(let p): root = p
        case .refused(let outcome): return outcome
        }
        let staleDays = args.int("stale_days", default: 90, in: 0...3650)
        let now = env.now()
        let cutoff = now.addingTimeInterval(-Double(staleDays) * 86_400)
        let deadline = Deadline(seconds: env.timeBudget)
        let library = (policy.home.path as NSString).appendingPathComponent("Library")
        let trash = (policy.home.path as NSString).appendingPathComponent(".Trash")
        let maxLevel = 8, maxFinds = 400
        struct Find { let path: String; let project: String; let evidence: String }
        var finds: [Find] = []

        let walked = FileWalker.visit(root, cancel: deadline.flag) { path, name, level, isDirectory in
            guard isDirectory, level > 0 else { return .descend }
            if path == library || path == trash || !policy.mayListResolved(path) { return .skip }
            if let markers = Self.devLeftovers[name] {
                let project = (path as NSString).deletingLastPathComponent
                if let evidence = Self.evidence(for: name, at: path, project: project, markers: markers), finds.count < maxFinds {
                    finds.append(Find(path: path, project: project, evidence: evidence))
                }
                return .skip // never into one of these, matched or not: they're huge and never hold projects
            }
            if name.hasPrefix(".") || level >= maxLevel || FileWalker.isPackage(path: path) { return .skip }
            return .descend
        }

        var rows: [(fields: [String: JSONValue], bytes: Int64)] = []
        var fresh = 0, timedOut = 0
        var projectActivity: [String: Date] = [:]
        for find in finds {
            let touched = projectActivity[find.project] ?? Self.lastActivity(of: find.project)
            projectActivity[find.project] = touched
            if touched > cutoff { fresh += 1; continue }
            let bytes = deadline.expired ? nil : BulkSizer.allocatedSize(atPath: find.path, threads: 4, cancel: deadline.flag)
            if bytes == nil { timedOut += 1 }
            var f: [String: JSONValue] = [
                "path": .string(format.display(find.path)), "kind": .string((find.path as NSString).lastPathComponent),
                "project": .string(format.display(find.project)), "evidence": .string(find.evidence),
                "project_last_activity": .string(format.ago(touched)),
                "project_last_activity_iso": .string(ToolFormat.iso.string(from: touched)),
            ]
            f.merge(format.sizeFields(bytes)) { a, _ in a }
            if policy.keep.entry(coveringResolved: find.path) != nil { f["kept"] = true }
            rows.append((f, bytes ?? -1))
        }
        rows.sort { $0.bytes > $1.bytes }
        let limit = 50
        let shown = rows.prefix(limit)
        let total = rows.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        var out: [String: JSONValue] = [
            "root": .string(format.display(root)), "stale_days": .int(Int64(staleDays)),
            "found": .int(Int64(rows.count)), "shown": .int(Int64(shown.count)), "truncated": .bool(shown.count < rows.count),
            "total_size": .string(ToolFormat.size(total)), "total_bytes": .int(total),
            "skipped_recently_active": .int(Int64(fresh)),
            "complete": .bool(walked && timedOut == 0),
            "items": .array(shown.map { .object($0.fields) }),
            "headline": .string("Went looking for builder's rubble in \(format.display(root)) · \(rows.count) pile\(rows.count == 1 ? "" : "s"), \(ToolFormat.spoken(total, zero: "nothing"))"),
        ]
        if !walked { out["note"] = "Ran out of time before looking everywhere. Try a narrower root (e.g. ~/Developer) for a full answer." }
        else if timedOut > 0 { out["note"] = .string("Ran out of time measuring \(timedOut) of them.") }
        return Self.success(out)
    }

    /// Why `name` at `path` is rebuildable, or nil if nothing proves it. `@file` means a file inside
    /// the folder itself rather than next to it.
    static func evidence(for name: String, at path: String, project: String, markers: [String]) -> String? {
        if markers.isEmpty { return "\(name) is always rebuildable" }
        for marker in markers {
            if marker.hasPrefix("@") {
                let file = String(marker.dropFirst())
                if somethingExists(atPath: (path as NSString).appendingPathComponent(file)) { return "contains \(file)" }
            } else if somethingExists(atPath: (project as NSString).appendingPathComponent(marker)) {
                return "next to \(marker)"
            }
        }
        return nil
    }

    /// The newest modification among a project's own files, two levels down, leaving out the
    /// rebuildable folders (they change whenever anything is rebuilt). A folder's own date moves
    /// when things are added or removed in it, so this catches most real work cheaply.
    static func lastActivity(of project: String) -> Date {
        var newest = Date.distantPast
        var looked = 0
        func consider(_ path: String) {
            var st = stat()
            guard lstat(path, &st) == 0 else { return }
            let m = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec))
            if m > newest { newest = m }
        }
        consider(project)
        let skip = Set(devLeftovers.keys)
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: project) else { return newest }
        for child in children where !skip.contains(child) {
            let path = (project as NSString).appendingPathComponent(child)
            consider(path)
            looked += 1
            guard looked < 2_000, let entry = Entry.at(path), entry.kind == .folder,
                  !child.hasPrefix(".") || child == ".git",
                  let grand = try? FileManager.default.contentsOfDirectory(atPath: path) else { continue }
            for g in grand.prefix(200) where !skip.contains(g) {
                consider((path as NSString).appendingPathComponent(g))
                looked += 1
            }
        }
        return newest
    }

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
            } else {
                switch policy.mayBin(URL(fileURLWithPath: expanded)) {
                case .denied(let why):
                    item.rejection = why
                case .allowed(let url):
                    item.resolved = url.path
                    if url.path == trash || url.path.hasPrefix(trash + "/") {
                        item.rejection = "It's already in the Trash. Emptying the Trash is the user's own job."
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
            if let parent = acceptedPaths.first(where: { path.lowercased().hasPrefix($0.lowercased() + "/") }) {
                checked[i].rejection = "Already covered by \(format.display(parent)) on this card."
            } else if !seen.insert(path.lowercased()).inserted {
                checked[i].rejection = "Listed twice."
            }
        }

        let deadline = Deadline(seconds: env.timeBudget)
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
                let bytes = deadline.expired ? nil : BulkSizer.allocatedSize(atPath: item.resolved, threads: 4, cancel: deadline.flag)
                f.merge(format.sizeFields(bytes)) { a, _ in a }
                if kerb?.contains(path: item.resolved) == true { f["already_on_kerb"] = true }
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
            "note": "Nothing has been moved. The user sees this as a card, ticks what they agree with and puts it on the kerb; collection moves it to the Trash later, and it can be put back.",
            "headline": .string(headline),
        ])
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
