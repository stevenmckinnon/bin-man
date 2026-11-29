import Foundation

/// Downloaded AI models: exactly where three tools keep them, and what one whole model is in each.
/// Only whole ones are ever offered (a model's parts are shared and mean nothing on their own), and
/// nothing beside them: no keys, tokens, settings or chats.
public enum ModelCaches {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        /// `models--org--name`, `datasets--org--name` and `spaces--org--name` folders in the hub.
        case huggingFace
        /// `publisher/model` folders.
        case lmStudio
        /// Everything, as one thing: its blobs are shared between models.
        case ollama

        /// Is this path (resolved, as is `root`) one whole model of this kind?
        public func isWhole(_ path: String, root: String) -> Bool {
            if self == .ollama { return PathPolicy.samePath(path, root) }
            guard path.hasPrefix(root + "/") else { return false }
            let parts = path.dropFirst(root.count + 1).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return false }
            switch self {
            case .huggingFace: return parts.count == 1 && ModelCaches.hubName(parts[0]) != nil
            case .lmStudio: return parts.count == 2
            case .ollama: return false
            }
        }
    }

    /// "Downloading it again takes a while", for every row.
    public static let restore = "Downloading it again takes a while."

    /// "models--meta-llama--Llama-3" → "meta-llama/Llama-3". Nil for anything else in a hub.
    static func hubName(_ folder: String) -> String? {
        for prefix in ["models--", "datasets--", "spaces--"] where folder.hasPrefix(prefix) {
            let rest = String(folder.dropFirst(prefix.count))
            guard !rest.isEmpty else { return nil }
            // Only the first "--" separates the owner; a name may have its own.
            guard let range = rest.range(of: "--") else { return rest }
            let owner = rest[..<range.lowerBound], name = rest[range.upperBound...]
            return owner.isEmpty || name.isEmpty ? nil : "\(owner)/\(name)"
        }
        return nil
    }

    /// A model's own name, from its path alone, or nil when it isn't one.
    public static func name(forPath path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let last = parts.last else { return nil }
        if let hub = hubName(last) {
            return last.hasPrefix("datasets--") ? "\(hub) (dataset)" : last.hasPrefix("spaces--") ? "\(hub) (space)" : hub
        }
        if parts.count >= 2, parts[parts.count - 2] == ".ollama", last == "models" { return "Ollama models" }
        if parts.count >= 4, parts[parts.count - 3] == "models", [".lmstudio", "lm-studio"].contains(parts[parts.count - 4]) {
            return "\(parts[parts.count - 2])/\(last)"
        }
        return nil
    }

    /// Why something in one of these tools' own folders may not be binned, or nil when the rest of
    /// `PathPolicy` decides. `parts`: below home, lowercased.
    static func refusal(parts: [String]) -> String? {
        let whole = "Only whole models can go, not parts of one."
        let own = "That's the app's own: settings, keys and the like. Only its models are fair game."
        func name(_ i: Int) -> String? { parts.indices.contains(i) ? parts[i] : nil }
        switch name(0) {
        case ".ollama":
            if parts.count == 2, parts[1] == "models" { return nil }
            return name(1) == "models" ? whole : own
        case ".lmstudio":
            guard name(1) == "models" else { return own }
            return parts.count == 4 && !parts[2].hasPrefix(".") && !parts[3].hasPrefix(".") ? nil : whole
        case ".huggingface":
            return own
        case ".cache" where name(1) == "lm-studio":
            guard name(2) == "models" else { return own }
            return parts.count == 5 && !parts[3].hasPrefix(".") && !parts[4].hasPrefix(".") ? nil : whole
        case ".cache" where name(1) == "huggingface":
            // The folder itself holds the sign-in token. Its other caches are as binnable as ever.
            guard let third = name(2) else { return own }
            if third.hasPrefix("token") || third.hasPrefix("stored_tokens") { return own }
            guard third == "hub" else { return nil }
            return parts.count == 4 && hubName(parts[3]) != nil ? nil : whole
        default:
            return nil
        }
    }

    /// The Big files bin's model sources. Somewhere else is believed only when the tool's own
    /// environment variable says so (nothing is read to find out), it's inside home, and it isn't in
    /// a folder the bin already looks through.
    public static func sources(home: URL, minBytes: Int64, environment: [String: String] = ProcessInfo.processInfo.environment) -> [CleanupSource] {
        func source(_ id: String, _ name: String, _ root: URL, _ kind: Kind) -> CleanupSource {
            CleanupSource(id: id, name: name, root: root, strategy: .models(kind, minBytes: minBytes))
        }
        let homePath = PathPolicy.realPath(home.path) ?? home.path
        func moved(_ path: String?) -> URL? {
            guard let path, path.hasPrefix("/"), let resolved = PathPolicy.realPath(path), resolved.hasPrefix(homePath + "/") else { return nil }
            let parts = resolved.dropFirst(homePath.count + 1).split(separator: "/").map { $0.lowercased() }
            guard parts.count >= 2, !["movies", "documents", "desktop", "downloads", "library"].contains(parts[0]) else { return nil }
            return URL(fileURLWithPath: resolved, isDirectory: true)
        }
        let hub = moved(environment["HF_HUB_CACHE"]) ?? moved(environment["HF_HOME"].map { $0 + "/hub" })
        return [
            source("bigfiles.huggingface", "Hugging Face models", hub ?? home.appendingPathComponent(".cache/huggingface/hub"), .huggingFace),
            source("bigfiles.lmstudio", "LM Studio models", home.appendingPathComponent(".lmstudio/models"), .lmStudio),
            source("bigfiles.lmstudio-old", "LM Studio models (older folder)", home.appendingPathComponent(".cache/lm-studio/models"), .lmStudio),
            source("bigfiles.ollama", "Ollama models", moved(environment["OLLAMA_MODELS"]) ?? home.appendingPathComponent(".ollama/models"), .ollama),
        ]
    }

    /// The whole models under a source's root. A root that's a link to somewhere else, or (for a
    /// moved Ollama) that holds anything but Ollama's own folders, gives nothing.
    static func found(in source: CleanupSource, kind: Kind) -> [String] {
        let root = source.root.path
        guard let resolved = PathPolicy.realPath(root), PathPolicy.samePath(resolved, root),
              let names = try? FileManager.default.contentsOfDirectory(atPath: resolved) else { return [] }
        func folder(_ path: String) -> Bool {
            var st = stat()
            return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
        }
        switch kind {
        case .ollama:
            let own = Set(names.filter { !ProjectActivity.isJunk($0) })
            return own == ["blobs", "manifests"] ? [resolved] : []
        case .huggingFace:
            return names.sorted().map { resolved + "/" + $0 }.filter { kind.isWhole($0, root: resolved) && folder($0) }
        case .lmStudio:
            return names.sorted().filter { !$0.hasPrefix(".") }.flatMap { publisher -> [String] in
                let path = resolved + "/" + publisher
                guard folder(path) else { return [] }
                return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted().map { path + "/" + $0 }
                    .filter { kind.isWhole($0, root: resolved) && folder($0) }
            }
        }
    }

    /// The newest change to a model's files, as far as a short look tells. Its folder's date otherwise.
    static func lastModified(_ path: String) -> Date? {
        let cutoff = Date.distantFuture
        if case .quiet(let date) = MovedOutFinder.lastChange(in: path, cutoff: cutoff) { return date }
        return Entry.at(path)?.modified
    }
}
