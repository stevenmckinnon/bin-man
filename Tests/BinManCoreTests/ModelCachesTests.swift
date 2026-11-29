import Foundation
import Testing
@testable import BinManCore

@Suite struct ModelCachesTests {
    let home: TempDir
    init() throws { home = try TempDir() }

    var policy: PathPolicy { PathPolicy(home: home.url, moveFacts: AlwaysMovable()) }
    func bin(_ env: [String: String] = [:]) -> CleanupCategory {
        CleanupCategory(id: "bigfiles", name: "", shortName: "", detail: "", quip: "", symbol: "", safety: .review,
                        sources: ModelCaches.sources(home: home.url, minBytes: 1_000_000, environment: env))
    }
    func items(_ env: [String: String] = [:]) async -> [ScanItem] {
        let bin = bin(env)
        return await DiskScanner(bins: [bin], policy: policy).scan(bin).items
    }

    func fixture() throws {
        let hub = ".cache/huggingface/hub/"
        try home.file(hub + "models--meta-llama--Llama-3/blobs/abc", bytes: 2_000_000)
        try home.file(hub + "models--meta-llama--Llama-3/refs/main", bytes: 40)
        try home.file(hub + "datasets--acme--words--v2/blobs/abc", bytes: 2_000_000)
        try home.file(hub + "models--gpt2/blobs/abc", bytes: 2_000_000)
        try home.file(hub + "models--tiny--thing/blobs/abc", bytes: 2_000)
        try home.file(hub + ".locks/models--x--y/l", bytes: 2_000_000)
        try home.file(hub + "other/big", bytes: 2_000_000)
        try home.file(".cache/huggingface/token", bytes: 40)
        try home.file(".cache/huggingface/stored_tokens", bytes: 40)
        try home.file(".lmstudio/models/acme/small-GGUF/w.gguf", bytes: 2_000_000)
        try home.file(".lmstudio/models/loose.gguf", bytes: 2_000_000)
        try home.file(".lmstudio/settings.json", bytes: 2_000_000)
        try home.file(".cache/lm-studio/models/acme/older-GGUF/w.gguf", bytes: 2_000_000)
        try home.file(".ollama/models/blobs/sha256-a", bytes: 2_000_000)
        try home.file(".ollama/models/manifests/registry/x", bytes: 40)
        for key in ["id_ed25519", "id_ed25519.pub", "history", "config.json"] { try home.file(".ollama/" + key, bytes: 40) }
    }

    @Test func wholeModelsByTheirOwnNames() async throws {
        try fixture()
        let found = await items()
        #expect(Set(found.map(\.name)) == ["meta-llama/Llama-3", "acme/words--v2 (dataset)", "gpt2", "acme/small-GGUF", "acme/older-GGUF", "Ollama models"])
        #expect(found.filter { $0.sourceID == "bigfiles.ollama" }.map(\.url.path) == [home.path(".ollama/models").path], "Ollama is one thing")
        #expect(found.allSatisfy { $0.modified != nil }, "no age filter, but a date")
    }

    @Test func theSizeInSettingsApplies() {
        let scan = ScanSettings(bigFileMinBytes: 5_000_000_000)
        let bin = CleanupCategory.catalog(home: home.url, scan: scan).first { $0.id == "bigfiles" }!
        let kinds = bin.sources.compactMap { source -> Int64? in if case .models(_, let min) = source.strategy { min } else { nil } }
        #expect(kinds.count == 4 && kinds.allSatisfy { $0 == 5_000_000_000 })
        #expect(bin.detail.contains("AI models"))
    }

    @Test func keysTokensConfigAndPartsAreRefused() throws {
        try fixture()
        try home.file(".huggingface/token", bytes: 10)
        try home.file(".lmstudio/credentials/lm.json", bytes: 10)
        for path in [".ollama/id_ed25519", ".ollama/id_ed25519.pub", ".ollama/history", ".ollama/config.json", ".ollama", ".ollama/models/blobs",
                     ".ollama/models/blobs/sha256-a", ".ollama/models/manifests", ".cache/huggingface", ".cache/huggingface/token",
                     ".cache/huggingface/stored_tokens", ".cache/huggingface/hub", ".cache/huggingface/hub/other", ".cache/huggingface/hub/.locks",
                     ".cache/huggingface/hub/models--gpt2/blobs", ".cache/huggingface/hub/models--gpt2/blobs/abc", ".huggingface/token",
                     ".lmstudio/settings.json", ".lmstudio/models", ".lmstudio/models/acme", ".lmstudio/models/loose.gguf",
                     ".lmstudio/models/acme/small-GGUF/w.gguf", ".lmstudio/credentials/lm.json", ".cache/lm-studio", ".cache/lm-studio/models",
                     ".OLLAMA/ID_ED25519"] {
            #expect(!policy.mayBin(home.path(path)).isAllowed, "\(path)")
        }
        for path in [".ollama/models", ".cache/huggingface/hub/models--gpt2", ".cache/huggingface/hub/datasets--acme--words--v2",
                     ".lmstudio/models/acme/small-GGUF", ".cache/lm-studio/models/acme/older-GGUF"] {
            #expect(policy.mayBin(home.path(path)).isAllowed, "\(path)")
        }
        // Nobody's business at all, whoever asks.
        for path in [".ollama/id_ed25519", ".cache/huggingface/token", ".cache/huggingface/stored_tokens", ".huggingface/token"] {
            #expect(!policy.mayList(home.path(path)).isAllowed, "\(path)")
        }
    }

    @Test func theCollectorTakesOnlyWholeOnes() async throws {
        try fixture()
        let trasher = RecordingTrasher()
        let bin = bin()
        let collector = Collector(policy: policy, trasher: trasher)
        func run(_ path: String, _ source: String) -> Bool {
            collector.moveToTrash([.init(item: ScanItem(url: home.path(path), bytes: 1, modified: nil, sourceID: source), bin: bin)])[0].outcome.succeeded
        }
        #expect(!run(".ollama/models/blobs", "bigfiles.ollama"))
        #expect(!run(".ollama/id_ed25519", "bigfiles.ollama"))
        #expect(!run(".cache/huggingface/hub/models--gpt2/blobs", "bigfiles.huggingface"))
        #expect(!run(".lmstudio/models/acme", "bigfiles.lmstudio"))
        #expect(trasher.paths.isEmpty)
        #expect(run(".ollama/models", "bigfiles.ollama"))
        #expect(run(".cache/huggingface/hub/models--gpt2", "bigfiles.huggingface"))
        #expect(run(".lmstudio/models/acme/small-GGUF", "bigfiles.lmstudio"))
    }

    @Test func linksAreLeftAlone() async throws {
        let outside = try TempDir()
        try outside.file("models/blobs/a", bytes: 2_000_000)
        try outside.file("models/manifests/a", bytes: 10)
        try home.link(".ollama/models", to: outside.path("models"))
        try home.file("Other/w.bin", bytes: 2_000_000)
        try home.dir(".cache/huggingface/hub")
        try home.link(".cache/huggingface/hub/models--a--b", to: home.path("Other"))
        let bin = bin()
        let result = await DiskScanner(bins: [bin], policy: policy).scan(bin)
        #expect(result.items.isEmpty && result.unreadableSourceIDs.isEmpty)
    }

    @Test func movedOnesOnlyInsideHomeAndOnlyWhatTheyLookLike() async throws {
        try home.file("AI/ollama/blobs/a", bytes: 2_000_000)
        try home.file("AI/ollama/manifests/a", bytes: 10)
        try home.file("AI/hf/hub/models--a--b/blobs/x", bytes: 2_000_000)
        try home.file("AI/hf/token", bytes: 10)
        let env = ["OLLAMA_MODELS": home.path("AI/ollama").path, "HF_HOME": home.path("AI/hf").path]
        #expect(Set(await items(env).map(\.url.lastPathComponent)) == ["ollama", "models--a--b"])
        // Something else in there: not just Ollama's.
        try home.file("AI/ollama/thesis.txt", bytes: 10)
        #expect(await items(env).map(\.url.lastPathComponent) == ["models--a--b"])
        // Outside home, straight in home, or in a folder Big files already looks through: the usual place instead.
        let usual = home.path(".ollama/models").path
        for elsewhere in ["/tmp", home.path("AI").path, try home.dir("Documents/ollama").path, "relative/path"] {
            #expect(bin(["OLLAMA_MODELS": elsewhere]).source(id: "bigfiles.ollama")?.root.path == usual, "\(elsewhere)")
        }
    }

    @Test func headOfficeAgrees() throws {
        try fixture()
        let env = ToolEnvironment(home: home.url, supportDirectory: nil, appFolders: [])
        let out = try #require(MCPTools(environment: env).call("propose_cleanup", arguments: [
            "title": "Models", "summary": "x", "confidence": "high",
            "items": [["path": "~/.cache/huggingface/hub/models--gpt2", "reason": "big"], ["path": "~/.ollama/models/blobs", "reason": "big"],
                      ["path": "~/.cache/huggingface/token", "reason": "x"], ["path": "~/.ollama/models", "reason": "big"]],
        ]))
        #expect(out.result["accepted"] == 2)
        // And what it proposes joins the bin that lists it.
        var kerb = KerbStore(directory: nil)
        let bins = CleanupCategory.kerbBins(home: home.url)
        #expect(kerb.drop(home.path(".ollama/models"), bytes: 1, bins: bins, policy: policy).binID == "bigfiles")
        #expect(kerb.items.first?.name == "Ollama models")
    }

    @Test func modelsAreNeverRummageFinds() {
        let bin = CleanupCategory.catalog(home: home.url).first { $0.id == "bigfiles" }!
        let item = ScanItem(url: home.path(".cache/huggingface/hub/models--a--final-final"), bytes: 9_000_000_000, modified: nil, sourceID: "bigfiles.huggingface")
        #expect(Rummage.candidates(in: [ScanResult(category: bin, items: [item])], installedApps: [], seen: [], isOut: { _ in false }).isEmpty)
    }
}
