import AppKit

/// Apps' icons at the size rows use, each drawn once: a whole icon set per row is slow to scroll.
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    /// `folder`'s own icon, should the app have gone since.
    static func icon(_ app: String, folder: String) -> NSImage {
        if let known = cache[app] { return known }
        guard FileManager.default.fileExists(atPath: app) else { return NSWorkspace.shared.icon(forFile: folder) }
        // Enough for a 20 pt row on any screen.
        let size = NSSize(width: 20, height: 20)
        let whole = NSWorkspace.shared.icon(forFile: app)
        let small = NSImage(size: size)
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSGraphicsContext.current?.imageInterpolation = .high
            whole.draw(in: NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            small.addRepresentation(rep)
        }
        let icon = small.representations.isEmpty ? whole : small
        cache[app] = icon
        return icon
    }
}
