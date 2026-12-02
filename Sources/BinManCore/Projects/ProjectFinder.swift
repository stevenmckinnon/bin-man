import Foundation

/// One kind of build or dependency folder that a tool can make again, and what proves it.
///
/// A folder is only ever a candidate when the file that tells its tool how to rebuild it sits
/// right beside it (`manifests`, any one; plus every one of `alsoNeeds`, usually a lockfile), or,
/// for the few that carry their own proof, when that proof is inside it (`inside`). A folder that
/// merely has a familiar name (`build`, `target`, `vendor`) and no manifest is never listed, and
/// release output (`dist`, `out`) isn't in the table at all: it may be the only copy of something
/// that shipped.
public struct ProjectRule: Sendable, Equatable {
    /// The folder's name, or a short path below the project folder (`vendor/bundle`).
    public let folder: String
    /// Any one of these beside it. `*` matches anything (`*.xcodeproj`, `requirements*.txt`).
    public let manifests: [String]
    /// All of these beside it as well.
    public let alsoNeeds: [String]
    /// Alternative proof inside the folder itself (a file name), when no manifest is beside it.
    public let inside: String?
    /// Only `.pyc` files inside (Python's own bytecode cache): proof enough on its own.
    public let bytecodeOnly: Bool
    /// What it is, plainly: "npm packages".
    public let what: String
    /// How it comes back: "`npm install` brings them back."
    public let restore: String

    init(_ folder: String, beside manifests: [String], alsoNeeds: [String] = [], inside: String? = nil,
         bytecodeOnly: Bool = false, what: String, restore: String) {
        self.folder = folder
        self.manifests = manifests
        self.alsoNeeds = alsoNeeds
        self.inside = inside
        self.bytecodeOnly = bytecodeOnly
        self.what = what
        self.restore = restore
    }

    /// "npm packages. `npm install` brings them back."
    public var reason: String { "\(what). \(restore)" }
}

public enum ProjectRules {
    static let python = ["pyproject.toml", "setup.py", "setup.cfg", "Pipfile", "requirements*.txt"]
    static let xcode = ["*.xcodeproj", "*.xcworkspace"]
    static let gradle = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]

    /// Each pairing checked against the tool's own documentation of where it writes and what
    /// regenerates it. Left out on purpose: `dist`/`out` (release output), Maven/sbt `target`
    /// (not asked for, and sbt's sits beside other things), Go `vendor` (often committed on
    /// purpose), and a Rails app's whole `vendor` (it holds committed assets; only Bundler's own
    /// `vendor/bundle` is Bundler's).
    public static let all: [ProjectRule] = [
        ProjectRule("node_modules", beside: ["package.json"], what: "npm packages",
                    restore: "`npm install` (or yarn, pnpm, bun) brings them back."),
        ProjectRule(".build", beside: ["Package.swift"], what: "Swift package build products",
                    restore: "`swift build` makes them again."),
        ProjectRule("target", beside: ["Cargo.toml"], what: "Rust build output", restore: "`cargo build` makes it again."),
        ProjectRule("Pods", beside: ["Podfile"], what: "CocoaPods dependencies", restore: "`pod install` brings them back."),
        ProjectRule("DerivedData", beside: xcode, what: "Xcode build products", restore: "Xcode rebuilds them."),
        ProjectRule("build", beside: xcode, what: "Xcode build output", restore: "Xcode rebuilds it."),
        ProjectRule(".next", beside: ["package.json"], what: "Next.js build cache", restore: "The next build makes it again."),
        ProjectRule(".nuxt", beside: ["package.json"], what: "Nuxt build cache", restore: "The next build makes it again."),
        ProjectRule(".turbo", beside: ["package.json"], what: "Turborepo cache", restore: "Turbo fills it again."),
        ProjectRule(".parcel-cache", beside: ["package.json"], what: "Parcel cache", restore: "Parcel fills it again."),
        ProjectRule(".svelte-kit", beside: ["package.json"], what: "SvelteKit build output", restore: "The next build makes it again."),
        ProjectRule(".angular", beside: ["package.json"], what: "Angular CLI cache", restore: "The next build fills it again."),
        ProjectRule(".gradle", beside: gradle, what: "Gradle's project cache", restore: "Gradle makes it again."),
        ProjectRule("build", beside: gradle, what: "Gradle build output", restore: "The next Gradle build makes it again."),
        ProjectRule("__pycache__", beside: [], bytecodeOnly: true, what: "Python bytecode",
                    restore: "Python writes it again when the code runs."),
        ProjectRule(".venv", beside: python, inside: nil, what: "A Python virtual environment",
                    restore: "Make it again and reinstall from the requirements."),
        ProjectRule("venv", beside: python, what: "A Python virtual environment",
                    restore: "Make it again and reinstall from the requirements."),
        ProjectRule(".tox", beside: ["tox.ini", "pyproject.toml", "setup.cfg", "setup.py"], what: "tox's test environments",
                    restore: "tox makes them again."),
        ProjectRule(".mypy_cache", beside: python, inside: "CACHEDIR.TAG", what: "mypy's cache", restore: "mypy fills it again."),
        ProjectRule(".pytest_cache", beside: python, inside: "CACHEDIR.TAG", what: "pytest's cache", restore: "pytest fills it again."),
        ProjectRule("vendor", beside: ["composer.json"], alsoNeeds: ["composer.lock"], what: "Composer packages",
                    restore: "`composer install` brings them back from the lockfile."),
        ProjectRule("vendor/bundle", beside: ["Gemfile"], alsoNeeds: ["Gemfile.lock"], what: "Bundler's installed gems",
                    restore: "`bundle install` brings them back from the lockfile."),
        ProjectRule(".dart_tool", beside: ["pubspec.yaml"], what: "Dart tool cache", restore: "`dart pub get` makes it again."),
        ProjectRule("build", beside: ["pubspec.yaml"], what: "Flutter build output", restore: "The next Flutter build makes it again."),
        ProjectRule("elm-stuff", beside: ["elm.json"], what: "Elm build cache", restore: "The next `elm make` fills it again."),
        ProjectRule(".stack-work", beside: ["stack.yaml"], what: "Stack build output", restore: "`stack build` makes it again."),
        ProjectRule("_build", beside: ["mix.exs"], what: "Elixir build output", restore: "`mix compile` makes it again."),
        ProjectRule("_build", beside: ["dune-project"], what: "dune build output", restore: "`dune build` makes it again."),
    ]

    /// The first component of every rule's folder: never walked into, matched or not.
    public static let folderNames: Set<String> = Set(all.map { String($0.folder.split(separator: "/").first ?? "") })

    /// Files that make a folder a project.
    public static let manifestPatterns: [String] = {
        var seen = Set<String>(), out: [String] = []
        for rule in all { for m in rule.manifests + rule.alsoNeeds where seen.insert(m).inserted { out.append(m) } }
        for extra in ["elm.json", "stack.yaml"] where seen.insert(extra).inserted { out.append(extra) }
        return out
    }()

    /// `*` matches any run of characters; matching is exact otherwise (APFS is usually case-
    /// insensitive, but tools write these names in one spelling).
    static func matches(_ name: String, _ pattern: String) -> Bool {
        guard let star = pattern.firstIndex(of: "*") else { return name == pattern }
        let prefix = pattern[..<star], suffix = pattern[pattern.index(after: star)...]
        return name.count >= prefix.count + suffix.count && name.hasPrefix(prefix) && name.hasSuffix(suffix)
    }

    static func hasAny(_ patterns: [String], in names: Set<String>) -> String? {
        for pattern in patterns {
            if pattern.contains("*") {
                if let hit = names.sorted().first(where: { matches($0, pattern) }) { return hit }
            } else if names.contains(pattern) {
                return pattern
            }
        }
        return nil
    }

    static func isProject(_ names: Set<String>) -> Bool { hasAny(manifestPatterns, in: names) != nil }
}

/// A folder that can go, inside an old project.
public struct ProjectCandidate: Sendable, Equatable {
    public let path: String
    /// Below the project folder: `node_modules`, `packages/web/node_modules`.
    public let relative: String
    public let rule: ProjectRule
    /// The manifest (or proof) that was found: `package.json`.
    public let evidence: String
}

/// A project nobody has worked on for a while, and what in it can be made again.
public struct OldProject: Sendable, Equatable {
    public let path: String
    public var name: String { (path as NSString).lastPathComponent }
    /// The newest change to the project's own files (see `ProjectActivity`).
    public let lastWorked: Date
    public let candidates: [ProjectCandidate]
}

public struct ProjectSearch: Sendable {
    public init() {}

    public mutating func merge(_ other: ProjectSearch) {
        projects += other.projects
        active += other.active
        tooBig += other.tooBig
        kept += other.kept
        complete = complete && other.complete
    }

    public var projects: [OldProject] = []
    /// Projects with something to offer that were worked on too recently.
    public var active = 0
    /// Projects too big to judge within the limits, treated as active.
    public var tooBig = 0
    /// Projects (or folders in them) on the keep list.
    public var kept = 0
    /// False when cancelled part-way.
    public var complete = true
}

/// The newest change among a project's own files.
///
/// "Own files" means everything in the project folder except: the candidate folders themselves
/// (they change whenever anything is installed or rebuilt, so a fresh `npm install` in an
/// abandoned project doesn't make it look worked on), version-control internals (a `.git`
/// folder rewrites itself on every fetch), and Finder's junk (`.DS_Store`, `._*`, `Icon\r`).
/// Version control does count in one way: a commit, a checkout or a staged change moves
/// `.git/HEAD`, `.git/index`, `.git/logs/HEAD` or a branch ref, and those times count as work.
/// Only files count, not folders: a folder's own date moves when a candidate inside it is made
/// or deleted. The walk is bounded by entries and time; a project too big to finish is treated
/// as active, because "I couldn't tell" must never turn into "nobody's touched it".
public enum ProjectActivity {
    public enum Verdict: Sendable, Equatable {
        /// Nothing newer than the cutoff: the newest change is this.
        case quiet(Date)
        /// Something changed after the cutoff.
        case active
        /// Hit the entry or time limit before finishing: treated as active.
        case tooBig
    }

    /// "today", "yesterday", "3 days ago", "5 weeks ago", "7 months ago", "2 years ago": for "last
    /// worked on …" (the system's relative format says "last year", which reads oddly there).
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        ToolFormat(home: URL(fileURLWithPath: "/"), now: now).ago(date)
    }

    static let junk: Set<String> = [".DS_Store", ".localized", "Icon\r", ".Spotlight-V100", ".fseventsd"]
    static let vcs: Set<String> = [".git", ".hg", ".svn", ".jj", ".bzr"]

    /// Names only tools ever write (a `node_modules` too deep to have been checked, say). Generic
    /// names (`build`, `target`, `vendor`, `_build`) aren't here: unqualified, they may be sources.
    static let generated: Set<String> = ProjectRules.folderNames.subtracting(["build", "target", "vendor", "_build", "venv"])

    static func isJunk(_ name: String) -> Bool { junk.contains(name) || name.hasPrefix("._") }

    /// `skip`: absolute paths not to walk (the candidates). Stops early at the first change after
    /// `cutoff`, since an active project needs no exact answer.
    /// Private places inside the project aren't opened and their dates don't count; a folder kept in
    /// the cloud can't be looked in, so the project can't be judged.
    static func judge(_ project: String, skip: Set<String>, cutoff: Date, limits: ProjectFinder.Limits,
                      policy: PathPolicy, cancel: CancellationFlag) -> Verdict {
        var newest = Date.distantPast
        var seen = 0
        let started = limits.clock()
        var stack = [project]
        var top = stat()
        guard lstat(project, &top) == 0 else { return .tooBig }
        func mtime(_ path: String) -> Date? {
            var st = stat()
            guard lstat(path, &st) == 0 else { return nil }
            return Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
        }
        while let folder = stack.popLast() {
            guard let names = try? QuietFolder.names(folder) else { continue }
            for name in names {
                seen += 1
                if seen > limits.maxProjectEntries { return .tooBig }
                if seen % 256 == 0 {
                    if cancel.isCancelled { return .tooBig }
                    if limits.clock().timeIntervalSince(started) > limits.projectSeconds { return .tooBig }
                }
                if isJunk(name) || PrivatePlaces.shared.why(name: name) != nil { continue }
                let path = (folder as NSString).appendingPathComponent(name)
                if skip.contains(path) { continue }
                var st = stat()
                guard lstat(path, &st) == 0 else { continue }
                let kind = st.st_mode & S_IFMT
                if kind == S_IFDIR {
                    if name == ".git" {
                        for inner in ["HEAD", "index", "logs/HEAD", "ORIG_HEAD", "packed-refs", "refs/heads"] {
                            if let m = mtime((path as NSString).appendingPathComponent(inner)), m > newest { newest = m }
                        }
                        if newest > cutoff { return .active }
                        continue
                    }
                    if vcs.contains(name) || generated.contains(name) { continue }
                    guard st.st_dev == top.st_dev, policy.mayListResolved(path) else { continue }
                    if st.st_flags & UInt32(SF_DATALESS) != 0 { return .tooBig }
                    stack.append(path)
                    continue
                }
                // Files and links (a link's own date: when it was made).
                let m = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
                if m > newest {
                    newest = m
                    if newest > cutoff { return .active }
                }
            }
        }
        return .quiet(newest)
    }
}

/// Finds old projects under a few project folders, and the folders in them that can be made again.
/// Read-only. Shared by the "Old projects" bin and head office's `find_dev_leftovers`.
public struct ProjectFinder: Sendable {
    public struct Limits: Sendable {
        /// How far below a project folder (`~/Developer`) a project may sit.
        public var maxSearchDepth = 5
        /// How far inside a project candidates are looked for (monorepos nest a few deep).
        public var maxProjectDepth = 6
        /// Entries looked at when judging one project's activity before calling it active.
        public var maxProjectEntries = 30_000
        /// Seconds spent judging one project before calling it active.
        public var projectSeconds: TimeInterval = 4
        /// Projects examined at most, all roots together.
        public var maxProjects = 3_000
        public var clock: @Sendable () -> Date = { Date() }
        public init() {}
    }

    public let policy: PathPolicy
    public var limits: Limits

    public init(policy: PathPolicy, limits: Limits = Limits()) {
        self.policy = policy
        self.limits = limits
    }

    /// The conventional places people keep code, relative to home. Only the ones that exist are
    /// searched. (Xcode has no default project folder of its own: it offers the last one used.)
    public static let conventionalRoots = [
        "Developer", "Projects", "Code", "code", "src", "dev", "work", "repos", "git", "Sites",
        "Documents/GitHub", "Documents/Projects",
    ]

    /// The folders to search: the conventional ones that exist plus the user's own, resolved,
    /// without duplicates (`~/code` and `~/Code` are one folder on most Macs) and without any
    /// that sit inside another (it's searched already). Only folders `PathPolicy` lets us list.
    public static func roots(home: URL, extra: [String], policy: PathPolicy) -> [URL] {
        var candidates = conventionalRoots.map { home.appendingPathComponent($0, isDirectory: true).path }
        // `~` is the home being searched, not Foundation's idea of it (which the environment can move).
        candidates += extra.map { path in
            if path == "~" { return home.path }
            if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))).path }
            return path
        }
        var resolved: [String] = []
        for path in candidates {
            guard case .allowed(let url) = policy.mayList(URL(fileURLWithPath: path)),
                  Entry.at(url.path)?.kind == .folder,
                  let canonical = canonicalPath(url.path) else { continue }
            if canonical == policy.home.path { continue } // never the whole home folder
            // Never a hidden folder or one inside one (~/.cursor/extensions, ~/.config/…): tools
            // install packages there that no `npm install` of yours brings back.
            if let relative = policy.relativeToHome(canonical), relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
            if !resolved.contains(where: { $0.lowercased() == canonical.lowercased() }) { resolved.append(canonical) }
        }
        let lower = resolved.map { $0.lowercased() }
        return resolved.enumerated().filter { i, path in
            !lower.enumerated().contains { j, other in j != i && lower[i].hasPrefix(other + "/") }
        }.map { URL(fileURLWithPath: $0.element, isDirectory: true) }
    }

    /// The path as it's spelled on disk (`realpath` keeps the case it was given).
    static func canonicalPath(_ path: String) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return PathPolicy.realPath(path) }
        defer { close(fd) }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) != -1 else { return PathPolicy.realPath(path) }
        return String(cString: buffer)
    }

    /// No age asked for (0 days) means every project counts, however fresh.
    static func cutoff(days: Int, now: Date) -> Date {
        days <= 0 ? .distantFuture : now.addingTimeInterval(-Double(days) * 86_400)
    }

    /// Judges these project folders themselves (no searching for them).
    public func search(projects: [String], olderThanDays days: Int, now: Date, cancel: CancellationFlag = CancellationFlag()) -> ProjectSearch {
        var out = ProjectSearch()
        let cutoff = Self.cutoff(days: days, now: now)
        for project in projects { judge(project, cutoff: cutoff, into: &out, cancel: cancel) }
        if cancel.isCancelled { out.complete = false }
        return out
    }

    private func judge(_ project: String, cutoff: Date, into out: inout ProjectSearch, cancel: CancellationFlag) {
        if policy.keep.entry(coveringResolved: project) != nil { out.kept += 1; return }
        let found = candidates(in: project)
        let offered = found.filter { candidate in
            policy.keep.entry(coveringResolved: candidate.path) == nil && policy.mayBin(URL(fileURLWithPath: candidate.path)).isAllowed
        }
        if offered.count < found.count { out.kept += 1 }
        guard !offered.isEmpty else { return }
        switch ProjectActivity.judge(project, skip: Set(found.map(\.path)), cutoff: cutoff, limits: limits, policy: policy, cancel: cancel) {
        case .active: out.active += 1
        case .tooBig: out.tooBig += 1
        case .quiet(let date): out.projects.append(OldProject(path: project, lastWorked: date, candidates: offered))
        }
    }

    /// Every old project under `roots` with something to offer. `olderThanDays`: no change to the
    /// project's own files for at least this long.
    public func search(roots: [URL], olderThanDays days: Int, now: Date, cancel: CancellationFlag = CancellationFlag()) -> ProjectSearch {
        let cutoff = Self.cutoff(days: days, now: now)
        var out = ProjectSearch()
        var examined = 0
        for root in roots {
            for project in projectFolders(under: root.path, cancel: cancel) {
                if cancel.isCancelled { out.complete = false; return out }
                examined += 1
                if examined > limits.maxProjects { out.complete = false; return out }
                judge(project, cutoff: cutoff, into: &out, cancel: cancel)
            }
        }
        if cancel.isCancelled { out.complete = false }
        return out
    }

    /// The outermost project folders under `root`, at most `maxSearchDepth` down. A root itself is
    /// never a project (a stray `package.json` in `~/code` shouldn't make all of it one). Hidden
    /// folders, packages, candidate folders, links and anything `PathPolicy` keeps out of aren't
    /// entered. Once a folder is a project, the search doesn't go inside it: projects nested in it
    /// are part of it, and their candidates are found by `candidates(in:)`.
    func projectFolders(under root: String, cancel: CancellationFlag) -> [String] {
        var found: [String] = []
        guard policy.mayListResolved(root), let top = Entry.at(root) else { return [] }
        let device = top.device
        var queue: [(String, Int)] = [(root, 0)]
        var index = 0
        while index < queue.count {
            let (folder, depth) = queue[index]
            index += 1
            if cancel.isCancelled || found.count >= limits.maxProjects { break }
            guard let names = try? QuietFolder.names(folder) else { continue }
            if depth > 0, ProjectRules.isProject(Set(names)) {
                found.append(folder)
                continue
            }
            guard depth < limits.maxSearchDepth else { continue }
            for name in names.sorted() where !name.hasPrefix(".") && !ProjectRules.folderNames.contains(name) {
                let path = (folder as NSString).appendingPathComponent(name)
                guard let entry = Entry.at(path), entry.kind == .folder, !entry.isDataless, entry.device == device, policy.mayListResolved(path),
                      policy.keep.entry(coveringResolved: path) == nil else { continue }
                queue.append((path, depth + 1))
            }
        }
        return found
    }

    /// The candidate folders inside one project, each beside its own manifest (a monorepo's
    /// `packages/web/node_modules` sits beside `packages/web/package.json`). Never enters a
    /// candidate, a hidden folder or a package; never follows a link.
    public func candidates(in project: String) -> [ProjectCandidate] {
        var out: [ProjectCandidate] = []
        var stack: [(String, Int)] = [(project, 0)]
        var looked = 0
        let device = Entry.at(project)?.device
        while let (folder, depth) = stack.popLast() {
            looked += 1
            if looked > 5_000 { break }
            guard let list = try? QuietFolder.names(folder) else { continue }
            let names = Set(list)
            var claimed = Set<String>()
            for rule in ProjectRules.all {
                let parts = rule.folder.split(separator: "/").map(String.init)
                guard let first = parts.first, names.contains(first) else { continue }
                let path = (folder as NSString).appendingPathComponent(rule.folder)
                let kind = Entry.at(path)?.kind
                guard !claimed.contains(path), kind == .folder || kind == .package else { continue }
                if parts.count > 1, Entry.at((folder as NSString).appendingPathComponent(first))?.kind != .folder { continue }
                guard let evidence = Self.proof(for: rule, at: path, besideNames: names) else { continue }
                claimed.insert(path)
                let relative = String(path.dropFirst(project.count + 1))
                out.append(ProjectCandidate(path: path, relative: relative, rule: rule, evidence: evidence))
            }
            guard depth < limits.maxProjectDepth else { continue }
            // Never into a candidate-named folder, qualified or not: they're huge, never hold
            // projects, and an unqualified one (a `build` of sources) is left entirely alone.
            for name in list.sorted(by: >) where !name.hasPrefix(".") && !ProjectRules.folderNames.contains(name) {
                let path = (folder as NSString).appendingPathComponent(name)
                guard let entry = Entry.at(path), entry.kind == .folder, !entry.isDataless, entry.device == device,
                      policy.mayListResolved(path) else { continue }
                stack.append((path, depth + 1))
            }
        }
        return out.sorted { $0.relative < $1.relative }
    }

    /// What proves this folder can be made again, or nil.
    static func proof(for rule: ProjectRule, at path: String, besideNames names: Set<String>) -> String? {
        if rule.bytecodeOnly {
            guard let inside = try? QuietFolder.names(path), !inside.isEmpty,
                  inside.count <= 5_000, inside.allSatisfy({ $0.hasSuffix(".pyc") || ProjectActivity.isJunk($0) }) else { return nil }
            return "only Python bytecode inside"
        }
        // A virtual environment must also be one: `pyvenv.cfg` is what Python writes at its top.
        if rule.folder == "venv" || rule.folder == ".venv" {
            guard somethingExists(atPath: (path as NSString).appendingPathComponent("pyvenv.cfg")) else { return nil }
        }
        if let manifest = ProjectRules.hasAny(rule.manifests, in: names),
           rule.alsoNeeds.allSatisfy({ ProjectRules.hasAny([$0], in: names) != nil }) {
            return rule.alsoNeeds.isEmpty ? "next to \(manifest)" : "next to \(manifest) and \(rule.alsoNeeds.joined(separator: ", "))"
        }
        if let marker = rule.inside, somethingExists(atPath: (path as NSString).appendingPathComponent(marker)) {
            return "has \(marker) inside"
        }
        return nil
    }
}
