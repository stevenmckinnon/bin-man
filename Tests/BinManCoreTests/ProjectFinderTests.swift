import Foundation
import Testing
@testable import BinManCore

/// The "Old projects" bin and `find_dev_leftovers`: what counts, what's old, where he looks.
@Suite struct ProjectFinderTests {
    let home: TempDir
    let old = daysAgo(200)

    init() throws { home = try TempDir() }

    var policy: PathPolicy { PathPolicy(home: home.url) }

    /// A project of old files, with these extra files (relative to it) and folders.
    @discardableResult
    func project(_ path: String, files: [String], modified: Date? = nil) throws -> URL {
        for file in files { try home.file("\(path)/\(file)", bytes: 4096, modified: modified ?? old) }
        return home.path(path)
    }

    func search(_ roots: [String] = ["Developer"], days: Int = 90, keep: KeepList = KeepList(),
                limits: ProjectFinder.Limits = ProjectFinder.Limits()) -> ProjectSearch {
        ProjectFinder(policy: PathPolicy(home: home.url, keep: keep), limits: limits)
            .search(roots: roots.map { home.path($0) }, olderThanDays: days, now: Date())
    }

    func relatives(_ s: ProjectSearch) -> [String] {
        s.projects.flatMap { p in p.candidates.map { "\(p.name)/\($0.relative)" } }.sorted()
    }

    // MARK: What counts (table-driven)

    @Test(arguments: [
        ("node_modules", ["package.json"], true),
        ("node_modules", ["README.md"], false),
        (".build", ["Package.swift"], true),
        ("target", ["Cargo.toml"], true),
        ("target", ["pom.xml"], false),            // left out: not confident enough
        ("Pods", ["Podfile"], true),
        ("DerivedData", ["App.xcodeproj/project.pbxproj"], true),
        ("build", ["App.xcworkspace/contents.xcworkspacedata"], true),
        ("build", ["Makefile"], false),             // a build folder with no manifest: never
        ("build", ["build.gradle.kts"], true),
        (".gradle", ["settings.gradle"], true),
        (".next", ["package.json"], true),
        (".svelte-kit", ["package.json"], true),
        (".angular", ["package.json"], true),
        (".dart_tool", ["pubspec.yaml"], true),
        ("build", ["pubspec.yaml"], true),
        ("elm-stuff", ["elm.json"], true),
        (".stack-work", ["stack.yaml"], true),
        ("_build", ["mix.exs"], true),
        ("_build", ["dune-project"], true),
        (".tox", ["tox.ini"], true),
        ("vendor", ["composer.json", "composer.lock"], true),
        ("vendor", ["composer.json"], false),       // no lockfile: can't be got back exactly
        ("vendor", ["Gemfile", "Gemfile.lock"], false), // a Rails vendor holds committed assets
        ("dist", ["package.json"], false),          // release output: never
        ("out", ["package.json"], false),
    ] as [(String, [String], Bool)])
    func pairings(folder: String, manifests: [String], listed: Bool) throws {
        try project("Developer/app", files: manifests + ["\(folder)/thing.bin"])
        let found = relatives(search())
        #expect(found.contains("app/\(folder)") == listed, "\(folder) beside \(manifests): \(found)")
    }

    @Test func aVirtualEnvironmentMustBeOne() throws {
        try project("Developer/py", files: ["pyproject.toml", ".venv/pyvenv.cfg", ".venv/lib/x.py", "venv/notes.txt"])
        #expect(relatives(search()) == ["py/.venv"]) // `venv` has no pyvenv.cfg: someone's folder
    }

    @Test func bundlerOnlyItsOwnFolder() throws {
        try project("Developer/rails", files: ["Gemfile", "Gemfile.lock", "vendor/bundle/ruby/x.rb", "vendor/assets/logo.png"])
        #expect(relatives(search()) == ["rails/vendor/bundle"])
    }

    @Test func pycacheOnlyWhenItsAllBytecode() throws {
        try project("Developer/tool", files: ["setup.py", "tool/__pycache__/a.cpython-312.pyc", "tool/main.py",
                                               "other/__pycache__/notes.txt"])
        #expect(relatives(search()) == ["tool/tool/__pycache__"])
    }

    @Test func cachesWithTheirOwnProof() throws {
        try project("Developer/lib", files: ["requirements-dev.txt", ".pytest_cache/v/x", ".mypy_cache/CACHEDIR.TAG"])
        #expect(relatives(search()) == ["lib/.mypy_cache", "lib/.pytest_cache"])
    }

    @Test func monoreposEachBesideItsOwnManifest() throws {
        try project("Developer/mono", files: ["package.json", "node_modules/a/index.js",
                                               "packages/web/package.json", "packages/web/node_modules/b/index.js",
                                               "packages/docs/node_modules/c/index.js"]) // no package.json there
        #expect(relatives(search()) == ["mono/node_modules", "mono/packages/web/node_modules"])
        #expect(search().projects.count == 1) // one project, the outermost
    }

    // MARK: Not worked on

    @Test func aProjectWhoseOnlyChangeIsInsideNodeModulesIsOld() throws {
        try project("Developer/old", files: ["package.json", "src/index.js"])
        try home.file("Developer/old/node_modules/x/fresh.js") // written today
        let s = search()
        #expect(relatives(s) == ["old/node_modules"])
        #expect(s.projects.first.map { abs($0.lastWorked.timeIntervalSince(old)) < 2 } == true)
    }

    @Test func aFileSavedYesterdayMakesItActive() throws {
        try project("Developer/busy", files: ["package.json", "node_modules/x/a.js"])
        try home.file("Developer/busy/src/today.js", modified: daysAgo(1))
        let s = search()
        #expect(s.projects.isEmpty)
        #expect(s.active == 1)
    }

    @Test func aRecentCommitCountsAndGitInternalsOtherwiseDont() throws {
        try project("Developer/repo", files: ["Cargo.toml", "target/debug/x", ".git/objects/ab/cdef"])
        try home.file("Developer/repo/.git/objects/ff/new") // a fetch: not work
        #expect(relatives(search()) == ["repo/target"])
        try home.file("Developer/repo/.git/HEAD", modified: daysAgo(2)) // a checkout: work
        #expect(search().projects.isEmpty)
    }

    @Test func junkDoesntCount() throws {
        try project("Developer/j", files: ["package.json", "node_modules/a"])
        try home.file("Developer/j/.DS_Store")
        try home.file("Developer/j/._index.js")
        #expect(relatives(search()) == ["j/node_modules"])
    }

    @Test func theAgeIsAChoice() throws {
        try project("Developer/m", files: ["package.json", "node_modules/a"], modified: daysAgo(60))
        #expect(search(days: 30).projects.count == 1)
        #expect(search(days: 90).projects.isEmpty)
    }

    @Test func tooBigToJudgeIsActive() throws {
        try project("Developer/huge", files: ["package.json", "node_modules/a"] + (0..<40).map { "src/f\($0).js" })
        var limits = ProjectFinder.Limits()
        limits.maxProjectEntries = 10
        let s = search(limits: limits)
        #expect(s.projects.isEmpty)
        #expect(s.tooBig == 1)
    }

    // MARK: Where he looks

    @Test func rootsAreTheConventionalOnesThatExistPlusTheUsersOwn() throws {
        try home.dir("Developer")
        try home.dir("src")
        try home.dir("Elsewhere/clients")
        let roots = ProjectFinder.roots(home: home.url, extra: [home.path("Elsewhere/clients").path, home.path("Developer/inner").path],
                                        policy: policy).map { $0.lastPathComponent }
        #expect(roots == ["Developer", "src", "clients"])
    }

    @Test func aTildeInTheUsersOwnFoldersIsTheHomeBeingSearched() throws {
        try home.dir("Elsewhere/clients")
        let roots = ProjectFinder.roots(home: home.url, extra: ["~/Elsewhere/clients"], policy: policy)
        #expect(roots.map(\.lastPathComponent) == ["clients"])
        #expect(roots.first.map { $0.path.hasSuffix("/Elsewhere/clients") } == true)
    }

    @Test func rootsNeverIncludeHomeOrPrivatePlaces() throws {
        try home.dir(".ssh")
        try home.dir(".cursor/extensions")
        let roots = ProjectFinder.roots(home: home.url, extra: [home.url.path, home.path(".ssh").path,
                                                                home.path(".cursor/extensions").path], policy: policy)
        #expect(roots.isEmpty)
    }

    @Test func aRootIsNeverItselfAProject() throws {
        try project("Developer", files: ["package.json", "node_modules/a"])
        #expect(search().projects.isEmpty)
    }

    @Test func linksArentFollowed() throws {
        let outside = try TempDir()
        try outside.file("proj/package.json", modified: old)
        try outside.file("proj/node_modules/a", modified: old)
        try home.dir("Developer")
        try home.link("Developer/linked", to: outside.path("proj"))
        #expect(search().projects.isEmpty)
    }

    @Test func keptProjectsAndFoldersStayOut() throws {
        try project("Developer/a", files: ["package.json", "node_modules/x"])
        try project("Developer/b", files: ["Cargo.toml", "target/x"])
        var keep = KeepList()
        keep.add(home.path("Developer/a"))
        keep.add(home.path("Developer/b/target"))
        let s = search(keep: keep)
        #expect(s.projects.isEmpty)
        #expect(s.kept >= 1) // a kept project isn't even entered; a kept folder in another is counted
    }

    // MARK: Through the scanner and the bin

    @Test func theBinGroupsByProject() async throws {
        try project("Developer/alpha", files: ["package.json", "node_modules/x/a.js", "Podfile", "Pods/y/b.m"])
        try project("Developer/beta", files: ["Package.swift", ".build/debug/z"])
        let bins = CleanupCategory.catalog(home: home.url).filter { $0.id == CleanupCategory.projectsID }
        #expect(bins.first?.sources.map(\.name) == ["~/Developer"])
        #expect(bins.first?.safety == .review)
        let results = await collect(DiskScanner(bins: bins, policy: policy))
        let result = try #require(results[CleanupCategory.projectsID])
        #expect(result.projectGroups.map(\.name).sorted() == ["alpha", "beta"])
        let alpha = try #require(result.projectGroups.first { $0.name == "alpha" })
        #expect(alpha.items.map { $0.project?.relative ?? "" }.sorted() == ["Pods", "node_modules"])
        #expect(alpha.items.allSatisfy { $0.project?.reason.isEmpty == false })
        // Saved and loaded with the project details intact.
        let file = LastScanFile(results: [result])
        let back = file.results(for: bins).first
        #expect(back?.projectGroups.map(\.name).sorted() == ["alpha", "beta"])
    }

    @Test func noFoldersMeansAFriendlyEmptyBin() async throws {
        let bins = CleanupCategory.catalog(home: home.url).filter { $0.id == CleanupCategory.projectsID }
        #expect(bins.first?.sources.isEmpty == true)
        let result = await collect(DiskScanner(bins: bins, policy: policy))[CleanupCategory.projectsID]
        #expect(result?.items.isEmpty == true)
        #expect(result?.note?.isEmpty == false)
    }

    @Test func theCollectorAcceptsAProjectFolderFromTheKerb() throws {
        try project("Developer/gone", files: ["package.json", "node_modules/x"])
        let bins = CleanupCategory.catalog(home: home.url)
        let projects = try #require(bins.first { $0.id == CleanupCategory.projectsID })
        let source = try #require(projects.sources.first)
        var kerb = KerbStore(directory: nil)
        let item = ScanItem(url: home.path("Developer/gone/node_modules"), bytes: 10, modified: nil, sourceID: source.id)
        #expect(kerb.add(item, bin: projects, policy: policy) == .added)
        let trash = try TempDir()
        var history = HaulHistory(directory: nil)
        let summary = Lorry(collector: Collector(policy: policy, trasher: FakeTrasher(trashDir: trash.url)), bins: bins)
            .collect(kerb: &kerb, history: &history, trigger: .manual)
        #expect(summary.collected.count == 1)
        #expect(!home.exists("Developer/gone/node_modules"))
        #expect(home.exists("Developer/gone/package.json"))
    }

    @Test func settingsRoundTripAndDefaults() throws {
        let s = ScanSettings(projectsAgeDays: 180, projectFolders: ["/a", "/A", "", "/b"])
        #expect(s.projectFolders == ["/a", "/b"])
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(ScanSettings.self, from: data) == s)
        let old = try JSONDecoder().decode(ScanSettings.self, from: Data(#"{"downloadsAgeDays": 30}"#.utf8))
        #expect(old.projectsAgeDays == 90 && old.projectFolders.isEmpty)
        #expect(ScanSettings.projectsAgeChoices == [30, 90, 180, 365])
    }
}
