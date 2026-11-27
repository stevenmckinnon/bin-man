import AppKit
import UniformTypeIdentifiers

/// Turns a drag from Finder into file URLs.
enum FileDrop {
    /// Loads every file URL in the drop and hands them over on the main actor, in one go.
    static func load(_ providers: [NSItemProvider], then deliver: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let found = lock.withLock { urls }
            MainActor.assumeIsolated { deliver(found) }
        }
    }
}
