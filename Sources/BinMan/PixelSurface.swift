import AppKit
import SwiftUI

/// Somewhere to draw pixel art: rectangles, a soft glow, and a line of text. The same drawing code
/// paints into a SwiftUI `Canvas` (renders, icons, still sprites) and into `PixelCanvas`'s plain
/// `NSView` (the live street and the moving crab).
protocol PixelSurface {
    func fill(_ rect: CGRect, _ color: Color)
    /// A round glow fading out from the middle of `rect` (street lamps).
    func glow(_ rect: CGRect, _ color: Color)
    func measure(_ text: String, size: CGFloat, maxWidth: Double) -> CGSize
    func text(_ text: String, size: CGFloat, color: Color, in rect: CGRect)
}

struct CanvasSurface: PixelSurface {
    let ctx: GraphicsContext
    private static let crisp = FillStyle(antialiased: false)

    func fill(_ rect: CGRect, _ color: Color) {
        ctx.fill(Path(rect), with: .color(color), style: Self.crisp)
    }

    func glow(_ rect: CGRect, _ color: Color) {
        ctx.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [color, .clear]),
                                                               center: CGPoint(x: rect.midX, y: rect.midY),
                                                               startRadius: 0, endRadius: rect.width / 2))
    }

    private func resolved(_ text: String, _ size: CGFloat, _ color: Color) -> GraphicsContext.ResolvedText {
        ctx.resolve(Text(text).font(.system(size: size, weight: .medium, design: .monospaced)).foregroundStyle(color))
    }

    func measure(_ text: String, size: CGFloat, maxWidth: Double) -> CGSize {
        resolved(text, size, .black).measure(in: CGSize(width: maxWidth, height: 400))
    }

    func text(_ text: String, size: CGFloat, color: Color, in rect: CGRect) {
        ctx.draw(resolved(text, size, color), in: rect)
    }
}

/// Core Graphics, for `PixelCanvas`. Colours are converted once and kept.
final class CGSurface: PixelSurface {
    let cg: CGContext
    private static var colours: [Color: CGColor] = [:]

    init(_ cg: CGContext) {
        self.cg = cg
        cg.setShouldAntialias(false)
        cg.interpolationQuality = .none
    }

    private func cgColor(_ color: Color) -> CGColor {
        if let known = Self.colours[color] { return known }
        let made = NSColor(color).usingColorSpace(.sRGB)?.cgColor ?? NSColor(color).cgColor
        if Self.colours.count > 4000 { Self.colours.removeAll() }
        Self.colours[color] = made
        return made
    }

    func fill(_ rect: CGRect, _ color: Color) {
        cg.setFillColor(cgColor(color))
        cg.fill(rect)
    }

    func glow(_ rect: CGRect, _ color: Color) {
        // A radial gradient is dear to draw; the same glow comes round every frame, so it's drawn
        // once into an image and stamped after that.
        let scale = max(1, cg.userSpaceToDeviceSpaceTransform.a)
        let key = GlowKey(color: color, size: rect.size, scale: scale)
        let image: CGImage
        if let known = Self.glows[key] {
            image = known
        } else {
            guard let made = renderGlow(key) else { return }
            if Self.glows.count > 32 { Self.glows.removeAll() }
            Self.glows[key] = made
            image = made
        }
        cg.draw(image, in: rect)
    }

    private struct GlowKey: Hashable {
        let color: Color, size: CGSize, scale: CGFloat
        func hash(into h: inout Hasher) { h.combine(color); h.combine(size.width); h.combine(size.height); h.combine(scale) }
    }
    private static var glows: [GlowKey: CGImage] = [:]

    private func renderGlow(_ key: GlowKey) -> CGImage? {
        let width = Int(ceil(key.size.width * key.scale)), height = Int(ceil(key.size.height * key.scale))
        let inner = cgColor(key.color)
        guard width > 0, height > 0, let clear = inner.copy(alpha: 0),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space, colors: [inner, clear] as CFArray, locations: [0, 1]),
              let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let centre = CGPoint(x: Double(width) / 2, y: Double(height) / 2)
        bitmap.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre,
                                  endRadius: Double(width) / 2, options: [])
        return bitmap.makeImage()
    }

    private func attributed(_ text: String, _ size: CGFloat, _ color: Color) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor(color),
        ])
    }

    func measure(_ text: String, size: CGFloat, maxWidth: Double) -> CGSize {
        let bounds = attributed(text, size, .black).boundingRect(with: CGSize(width: maxWidth, height: 400),
                                                                 options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
    }

    /// Laying out text is the dearest thing in a frame, and a line only changes while it's being
    /// typed, so the last one drawn is kept as an image.
    private struct TextKey: Equatable {
        let text: String, size: CGFloat, color: Color, box: CGSize, scale: CGFloat
    }
    private static var lastText: (key: TextKey, image: CGImage)?

    func text(_ text: String, size: CGFloat, color: Color, in rect: CGRect) {
        let scale = max(1, cg.userSpaceToDeviceSpaceTransform.a)
        let key = TextKey(text: text, size: size, color: color, box: rect.size, scale: scale)
        let image: CGImage
        if let cached = Self.lastText, cached.key == key {
            image = cached.image
        } else {
            guard let made = renderText(key) else { return }
            Self.lastText = (key, made)
            image = made
        }
        // The view is flipped; images draw the other way up, so flip back for this one.
        cg.saveGState()
        cg.translateBy(x: rect.minX, y: rect.maxY)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(image, in: CGRect(origin: .zero, size: rect.size))
        cg.restoreGState()
    }

    private func renderText(_ key: TextKey) -> CGImage? {
        let width = Int(ceil(key.box.width * key.scale)), height = Int(ceil(key.box.height * key.scale))
        guard width > 0, height > 0,
              let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: key.scale, y: -key.scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        attributed(key.text, key.size, key.color).draw(with: CGRect(origin: .zero, size: key.box),
                                                        options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.makeImage()
    }
}

/// Animated pixel art without SwiftUI's per-frame cost. A `TimelineView` redraw makes AppKit and
/// SwiftUI lay out and diff the whole window, every frame; this plain layer-backed view only asks
/// to be redrawn, on its own timer, at whatever rate `interval` says (nil: stop). It stops by
/// itself whenever its window can't be seen. Clicks go straight through to SwiftUI.
struct PixelCanvas: NSViewRepresentable {
    let draw: (PixelSurface, CGSize, Date) -> Void
    /// Seconds to the next frame, given the time now; nil to hold the current frame.
    let interval: (Date) -> Double?
    /// Handed the view once it's made, for an owner that needs to start its clock again itself
    /// (SwiftUI skips `updateNSView` when nothing it can compare has changed, so a canvas that
    /// went to rest isn't woken by its parent redrawing).
    var made: ((PixelCanvasView) -> Void)?

    func makeNSView(context: Context) -> PixelCanvasView {
        let view = PixelCanvasView()
        view.drawer = draw
        view.interval = interval
        made?(view)
        return view
    }

    func updateNSView(_ view: PixelCanvasView, context: Context) {
        view.drawer = draw
        view.interval = interval
        view.needsDisplay = true
        view.schedule()
    }
}

final class PixelCanvasView: NSView {
    var drawer: ((PixelSurface, CGSize, Date) -> Void)?
    var interval: ((Date) -> Double?)?

    /// Starts the clock again after it came to rest (and draws now).
    func wake() {
        needsDisplay = true
        schedule()
    }
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Off by default since macOS 14, and leaves and raindrops would fall out of the street.
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.clip(to: bounds)
        let started = CACurrentMediaTime()
        drawer?(CGSurface(cg), bounds.size, Date())
        if Self.stats, bounds.width > 200 { Self.note(CACurrentMediaTime() - started, scale: cg.userSpaceToDeviceSpaceTransform.a, size: bounds.size) }
    }

    // `BINMAN_FRAME_STATS=1`: prints the street's frames per second, time per frame and pixel
    // scale every 5 seconds (run the binary from Terminal to see it).
    private static let stats = ProcessInfo.processInfo.environment["BINMAN_FRAME_STATS"] != nil
    private static var frames = 0, drawTime = 0.0, since = CACurrentMediaTime()
    private static func note(_ time: Double, scale: CGFloat, size: CGSize) {
        frames += 1
        drawTime += time
        let now = CACurrentMediaTime()
        guard now - since >= 5 else { return }
        print(String(format: "frames %.1f/s, %.2f ms each, scale %.0f, %.0fx%.0f", Double(frames) / (now - since), drawTime / Double(frames) * 1000, scale, size.width, size.height))
        fflush(stdout)
        frames = 0; drawTime = 0; since = now
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else {
            timer?.invalidate()
            return
        }
        observers = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.needsDisplay = true
                    self?.schedule()
                    // And once it's really on screen, in case that frame was drawn while hidden.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.needsDisplay = true }
                }
            }
        }
        schedule()
    }

    private var visible: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    private var running = false

    func schedule() {
        timer?.invalidate()
        timer = nil
        guard visible, let wait = interval?(Date()) else {
            // Coming to rest: one more frame, so it rests on the finished picture (the whole line
            // typed, him arrived), not the last frame before.
            if running, visible { needsDisplay = true }
            running = false
            return
        }
        running = true
        let next = Timer(timeInterval: max(1.0 / 60, wait), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.needsDisplay = true
                self?.schedule()
            }
        }
        next.tolerance = wait * 0.1
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    deinit {
        timer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
