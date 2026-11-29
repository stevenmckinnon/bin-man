import AppKit
import BinManCore

/// The tools `UISmoke` drives the real app with, from inside: synthetic events posted to the
/// app's own event queue (so they go through AppKit's normal hit testing, tracking loops and key
/// equivalents, exactly as a real click would), an in-process walk of the accessibility tree, and
/// window snapshots. Dev only; nothing here runs unless `--ui-smoke` is given.
@MainActor
enum SmokeKit {
    // MARK: Waiting

    static func sleep(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Polls until `condition` holds or `timeout` passes. Returns whether it held.
    @discardableResult
    static func wait(_ timeout: Double = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            await sleep(0.05)
        }
        return condition()
    }

    // MARK: Events

    /// Asks to be the active app once at the start. The run never insists after that: stealing
    /// the focus from someone using the Mac would send their typing into the test (it did, once).
    static func forceActivate() {
        NSApp.activate()
        _ = NSRunningApplication.current.perform(NSSelectorFromString("activateWithOptions:"), with: 2 as NSNumber) // ignoring other apps
        _ = NSApp.perform(NSSelectorFromString("activateIgnoringOtherApps:"), with: true as NSNumber)
    }

    private static var eventNumber = 1000

    static func mouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, clicks: Int = 1,
                      flags: NSEvent.ModifierFlags = []) -> NSEvent? {
        eventNumber += 1
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                  context: nil, eventNumber: eventNumber, clickCount: clicks,
                                  pressure: type == .leftMouseUp || type == .rightMouseUp ? 0 : 1)
    }

    /// A click at a point in the window's coordinates. Both halves go on the event queue, so a
    /// control's own tracking loop picks up the mouse-up the way it would from a real mouse.
    static func click(_ point: NSPoint, in window: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) async {
        // If someone's using the Mac and keeps the focus, a click on an inactive window would
        // only bring it forward. The run is about hit testing and actions, so take clicks first time.
        acceptFirstMouse(in: window)
        watchDelivery()
        let hit = window.contentView?.superview?.hitTest(point) ?? window.contentView?.hitTest(point)
        lastClick = ClickRecord(point: point, window: window.title, windowNumber: window.windowNumber,
                                hit: hit.map { String(describing: Swift.type(of: $0)) } ?? "nothing",
                                appActive: NSApp.isActive, key: window.isKeyWindow, downs: [])
        for n in 1...clicks {
            guard let down = mouse(.leftMouseDown, at: point, in: window, clicks: n, flags: flags),
                  let up = mouse(.leftMouseUp, at: point, in: window, clicks: n, flags: flags) else { return }
            lastClick?.downs.append(down.eventNumber)
            NSApp.postEvent(down, atStart: false)
            NSApp.postEvent(up, atStart: false)
        }
        await sleep(0.25)
    }

    /// What the last click was and whether AppKit was ever given it, for the log of a failed check.
    struct ClickRecord {
        let point: NSPoint
        let window: String
        let windowNumber: Int
        let hit: String
        let appActive: Bool
        let key: Bool
        var downs: [Int]

        @MainActor var words: String {
            let got = downs.filter { SmokeKit.delivered.contains($0) }.count
            return "last click \(Int(point.x)),\(Int(point.y)) in “\(window)” on \(hit), delivered \(got)/\(downs.count), app active \(appActive), window key \(key)"
        }
    }
    static var lastClick: ClickRecord?
    fileprivate static var delivered = Set<Int>()
    private static var monitor: Any?

    /// Notes each mouse-down of ours as the app takes it off its queue.
    private static func watchDelivery() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            delivered.insert(event.eventNumber)
            return event
        }
    }

    // MARK: The machine

    static var screenIsLocked: Bool {
        ((CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// Seconds since anyone touched the keyboard or mouse (posted events don't count).
    static var secondsSinceInput: Double {
        [CGEventType.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel].map {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0)
        }.min() ?? 0
    }

    /// Who has the keyboard, and what's in the way: one line, for failed checks.
    static var state: String {
        func name(_ w: NSWindow?) -> String { w.map { $0.title.isEmpty ? String(describing: Swift.type(of: $0)) : $0.title } ?? "none" }
        let main = mainWindow
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
        return "app active \(NSApp.isActive) (front \(front)), key “\(name(NSApp.keyWindow))”, main key \(main?.isKeyWindow ?? false), "
            + "responder \(main?.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "none"), "
            + "sheet “\(name(main?.attachedSheet))”, modal “\(name(NSApp.modalWindow))”, popovers \(popovers.count), settings \(settingsWindow != nil), "
            + "on screen \(main?.occlusionState.contains(.visible) ?? false), locked \(screenIsLocked), "
            + "last input \(String(format: "%.0f", secondsSinceInput)) s ago, mouse \(Int(NSEvent.mouseLocation.x)),\(Int(NSEvent.mouseLocation.y))"
    }

    private static var patched = Set<ObjectIdentifier>()

    /// Makes every view class in the window take the first click even when the window isn't key.
    static func acceptFirstMouse(in window: NSWindow) {
        guard let root = window.contentView?.superview ?? window.contentView else { return }
        let selector = #selector(NSView.acceptsFirstMouse(for:))
        let yes: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
        let imp = imp_implementationWithBlock(yes)
        func visit(_ v: NSView) {
            let cls: AnyClass = Swift.type(of: v)
            if patched.insert(ObjectIdentifier(cls)).inserted,
               let method = class_getInstanceMethod(cls, selector) {
                class_replaceMethod(cls, selector, imp, method_getTypeEncoding(method))
            }
            v.subviews.forEach(visit)
        }
        visit(root)
    }

    static func drag(from a: NSPoint, to b: NSPoint, in window: NSWindow, steps: Int = 8) async {
        acceptFirstMouse(in: window)
        guard let down = mouse(.leftMouseDown, at: a, in: window) else { return }
        NSApp.postEvent(down, atStart: false)
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let p = NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            if let drag = mouse(.leftMouseDragged, at: p, in: window) { NSApp.postEvent(drag, atStart: false) }
        }
        if let up = mouse(.leftMouseUp, at: b, in: window) { NSApp.postEvent(up, atStart: false) }
        await sleep(0.35)
    }

    static func scroll(at point: NSPoint, in window: NSWindow, deltaY: Int32) async {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: deltaY, wheel2: 0, wheel3: 0)
        else { return }
        let screen = window.convertPoint(toScreen: point)
        let flipped = NSPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
        cg.location = flipped
        guard let event = NSEvent(cgEvent: cg) else { return }
        window.sendEvent(event)
        await sleep(0.1)
    }

    enum Key {
        static let returnKey: (String, UInt16) = ("\r", 36)
        static let escape: (String, UInt16) = ("\u{1b}", 53)
        static let tab: (String, UInt16) = ("\t", 48)
        static let up: (String, UInt16) = (String(UnicodeScalar(NSUpArrowFunctionKey)!), 126)
    }

    /// `viaApp`: through `NSApplication.sendEvent`, exactly as a real key arrives (key equivalents
    /// included), when this app has the focus; straight to the window otherwise.
    static func key(_ characters: String, code: UInt16 = 0, flags: NSEvent.ModifierFlags = [], in window: NSWindow, viaApp: Bool = false) async {
        let ignoring = flags.contains(.shift) ? characters : characters.lowercased()
        // Straight to the window, not through the queue: the queue only reaches the key window, and
        // someone using the Mac at the same time may own the focus.
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            eventNumber += 1
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: characters, charactersIgnoringModifiers: ignoring,
                                           isARepeat: false, keyCode: code) else { continue }
            if viaApp, NSApp.isActive, window.isKeyWindow {
                NSApp.sendEvent(e)
            } else if flags.contains(.command) {
                guard type == .keyDown else { continue }
                // As NSApplication does it: the menus, then the window's key equivalents, then whoever
                // has the keyboard.
                if !(NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false), !window.performKeyEquivalent(with: e) { window.sendEvent(e) }
            } else {
                window.sendEvent(e)
            }
        }
        await sleep(0.12)
    }

    /// One key event (down or up) straight to the window, without waiting: for holding keys (Bin Run).
    static func keyEvent(_ type: NSEvent.EventType, _ characters: String, code: UInt16, in window: NSWindow, isRepeat: Bool = false) {
        eventNumber += 1
        guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                       isARepeat: isRepeat, keyCode: code) else { return }
        window.sendEvent(e)
    }

    static func type(_ text: String, in window: NSWindow) async {
        for ch in text { await key(String(ch), in: window) }
        await sleep(0.1)
    }

    // MARK: Accessibility

    /// SwiftUI only builds its accessibility tree once an assistive client says it's there. This
    /// is what VoiceOver and friends tell the app, said from inside.
    static func enableAccessibility() {
        for attribute in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
            // The attribute-setting API, called dynamically: it's deprecated, and the only way to say this.
            _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: attribute)
        }
    }

    /// One node of the accessibility tree, as an in-process client sees it.
    struct Node {
        let object: NSObject
        let depth: Int
        /// Read through KVC, so it works on any element class (SwiftUI's, AppKit's) without
        /// caring how each declares the NSAccessibility getters.
        private func read(_ key: String) -> Any? {
            if object.responds(to: NSSelectorFromString(key)), let v = object.value(forKey: key) { return v }
            // Older elements (table rows, title-bar buttons) only answer the attribute API.
            guard let attribute = Self.legacy[key] else { return nil }
            return SmokeKit.attribute(object, attribute)
        }
        private static let legacy = [
            "accessibilityRole": "AXRole", "accessibilityLabel": "AXDescription", "accessibilityTitle": "AXTitle",
            "accessibilityHelp": "AXHelp", "accessibilityValue": "AXValue", "accessibilityIdentifier": "AXIdentifier",
            "accessibilityCustomActions": "AXCustomActions",
        ]
        var role: String { read("accessibilityRole") as? String ?? "" }
        var isEnabled: Bool {
            if object.responds(to: NSSelectorFromString("isAccessibilityEnabled")) { return (object.value(forKey: "accessibilityEnabled") as? Bool) ?? true }
            return (SmokeKit.attribute(object, "AXEnabled") as? Bool) ?? true
        }
        var label: String { read("accessibilityLabel") as? String ?? "" }
        var title: String { read("accessibilityTitle") as? String ?? "" }
        var help: String { read("accessibilityHelp") as? String ?? "" }
        var value: String {
            let v = read("accessibilityValue")
            if let s = v as? String { return s }
            if let s = v as? NSAttributedString { return s.string }
            if let n = v as? NSNumber { return n.stringValue }
            return ""
        }
        var identifier: String { read("accessibilityIdentifier") as? String ?? "" }
        var frame: NSRect {
            if object.responds(to: NSSelectorFromString("accessibilityFrame")),
               let r = (object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue, r != .zero { return r }
            // Attribute API: top-left origin, flipped against the main screen.
            guard let p = (SmokeKit.attribute(object, "AXPosition") as? NSValue)?.pointValue,
                  let size = (SmokeKit.attribute(object, "AXSize") as? NSValue)?.sizeValue else { return .zero }
            let h = NSScreen.screens.first?.frame.height ?? 0
            return NSRect(x: p.x, y: h - p.y - size.height, width: size.width, height: size.height)
        }
        var enabled: Bool {
            guard object.responds(to: NSSelectorFromString("isAccessibilityEnabled")) else { return true }
            return (object.value(forKey: "accessibilityEnabled") as? NSNumber)?.boolValue ?? true
        }
        var name: String { [label, title, titleElementText].first { !$0.isEmpty } ?? "" }
        /// The text a control is labelled by (a Form row's label), as VoiceOver reads it.
        var titleElementText: String {
            let element = read("accessibilityTitleUIElement") ?? SmokeKit.attribute(object, "AXTitleUIElement")
            guard let o = element as? NSObject else { return "" }
            let n = Node(object: o, depth: 0)
            return [n.value, n.label, n.title].first { !$0.isEmpty } ?? ""
        }
        /// AppKit's own chrome (window buttons, scroller parts), which VoiceOver names by role.
        var isSystemChrome: Bool {
            let cls = String(describing: Swift.type(of: object))
            return cls.hasPrefix("_NSTheme") || cls.contains("ScrollerPart") || cls.contains("StepperArrow")
                || cls.contains("StepperCell")
        }
        var customActions: [NSAccessibilityCustomAction] {
            read("accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? []
        }
        /// What a screen reader would read for it.
        var spoken: String { [label, title, titleElementText, help].first { !$0.isEmpty } ?? "" }

        @discardableResult
        func press() -> Bool {
            let sel = NSSelectorFromString("accessibilityPerformPress")
            guard object.responds(to: sel) else { return false }
            _ = object.perform(sel)
            return true
        }

        func perform(customAction name: String) -> Bool {
            guard let action = customActions.first(where: { $0.name == name }) else { return false }
            if let handler = action.handler { return handler() }
            if let target = action.target as? NSObject, let selector = action.selector {
                _ = target.perform(selector, with: action)
                return true
            }
            return false
        }
    }

    static func children(of object: NSObject) -> [NSObject] {
        if object.responds(to: NSSelectorFromString("accessibilityChildren")),
           let kids = object.value(forKey: "accessibilityChildren") as? [Any], !kids.isEmpty {
            return kids.compactMap { $0 as? NSObject }
        }
        return (attribute(object, "AXChildren") as? [Any] ?? []).compactMap { $0 as? NSObject }
    }

    /// The old attribute API, called dynamically (it's deprecated, but table rows still use it).
    nonisolated static func attribute(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: name)?.takeUnretainedValue()
    }

    /// Every node under `root`, depth first, in reading order.
    static func walk(_ root: NSObject, maxDepth: Int = 60) -> [Node] {
        var out: [Node] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ o: NSObject, _ depth: Int) {
            guard depth < maxDepth, seen.insert(ObjectIdentifier(o)).inserted else { return }
            out.append(Node(object: o, depth: depth))
            for c in children(of: o) { visit(c, depth + 1) }
        }
        visit(root, 0)
        return out
    }

    static func find(_ root: NSObject, role: NSAccessibility.Role? = nil, where match: (Node) -> Bool = { _ in true }) -> Node? {
        walk(root).first { (role == nil || $0.role == role?.rawValue) && match($0) }
    }

    static func findAll(_ root: NSObject, role: NSAccessibility.Role? = nil, where match: (Node) -> Bool) -> [Node] {
        walk(root).filter { (role == nil || $0.role == role?.rawValue) && match($0) }
    }

    /// The centre of a node, in its window's coordinates.
    static func center(of node: Node, in window: NSWindow) -> NSPoint {
        let f = node.frame
        return window.convertPoint(fromScreen: NSPoint(x: f.midX, y: f.midY))
    }

    /// Controls a person can operate: these must all say what they are.
    static let interactiveRoles: Set<String> = [
        NSAccessibility.Role.button, .checkBox, .radioButton, .popUpButton, .menuButton, .slider,
        .textField, .textArea, .comboBox, .incrementor, .link, .disclosureTriangle,
    ].map(\.rawValue).reduce(into: []) { $0.insert($1) }

    /// Interactive nodes with nothing for VoiceOver to read.
    static func unlabeled(_ root: NSObject) -> [Node] {
        walk(root).filter {
            interactiveRoles.contains($0.role) && !$0.isSystemChrome && $0.spoken.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    // MARK: Snapshots

    /// The window as drawn, title bar and toolbar included, as a PNG.
    @discardableResult
    static func snapshot(_ window: NSWindow, to url: URL) -> Bool {
        guard let view = window.contentView?.superview ?? window.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }

    // MARK: Windows

    static var mainWindow: NSWindow? {
        NSApp.windows.first { ($0.identifier?.rawValue ?? "").hasPrefix("main") && $0.isVisible }
            ?? NSApp.windows.first { $0.title == "Bin Man" && $0.isVisible }
    }

    static var settingsWindow: NSWindow? {
        NSApp.windows.first { w in
            w.isVisible && ((w.identifier?.rawValue ?? "").contains("Settings")
                            || ["Bin day", "Keep list", "Scanning", "Head office", "General"].contains(w.title))
        }
    }

    static var aboutWindow: NSWindow? {
        NSApp.windows.first { ($0.identifier?.rawValue ?? "").hasPrefix("about") && $0.isVisible }
    }

    /// Popover windows currently showing.
    static var popovers: [NSWindow] {
        NSApp.windows.filter { $0.isVisible && String(describing: Swift.type(of: $0)).contains("Popover") }
    }
}

extension ProcessInfo {
    /// When this process started, from the kernel.
    var processStartDate: Date {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date() }
        let t = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6)
    }
}
