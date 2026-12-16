import AppKit
import ApplicationServices

/// Finds the System & App Protection Override icon in the menu bar through the Accessibility API.
///
/// macOS shows it in one of three forms:
/// - a Live Activity pill among the menu bar items, hosted by MenuBarAgent;
/// - on a MacBook that shows activities around its camera, in the black capsule there, or in a round bubble beside
///   it while something else has the capsule. Both are in a window of MenuBarAgent that covers the screen;
/// - with its Live Activity turned off, a plain stack symbol: a status item of AXVisualSupportAgent itself.
enum IconFinder {
    struct Icon: Equatable {
        enum Form: Equatable { case pill, camera, symbol }
        var form: Form
        /// In global coordinates with a top-left origin, like every rectangle here.
        var frame: CGRect
        /// How much empty menu bar there is on each side of it.
        var spaceBefore: CGFloat = 0, spaceAfter: CGFloat = 0
        /// Where the empty stretch before every menu bar item ends, if this is known.
        var itemsStart: CGFloat?
        /// Around the camera: the other activities there, and where the menu bar items after them begin.
        var neighbours: [CGRect] = []
        var itemsAfter: CGFloat = .infinity
        /// The window level it is drawn at.
        var level: Int
    }

    private static let menuBarAgentID = "com.apple.MenuBarAgent"
    private static let systemAgentID = "com.apple.accessibility.AXVisualSupportAgent"
    private static let pillPrefix = "live-activity-pill-"
    private static let englishLabel = "System & App Protection Override"

    /// The agent that owns the plain symbol. Debug builds can point this at a stand-in app for testing.
    private static let agentID: String = {
        #if DEBUG
        if let id = UserDefaults.standard.string(forKey: "DebugAgentBundleID") { return id }
        #endif
        return systemAgentID
    }()

    /// The symbol's accessibility labels in the Mac's own language, read from the agent.
    private static let symbolLabels: Set<String> = {
        let path = "/System/Library/PrivateFrameworks/UniversalAccess.framework/Versions/A/Resources/AXVisualSupportAgent.app"
        guard let bundle = Bundle(path: path) else { return [] }
        return Set(["liveActivity.a11y.symbol", "menuExtra.a11y.recentActivity"].compactMap { key in
            let label = bundle.localizedString(forKey: key, value: nil, table: nil)
            return label == key ? nil : label
        })
    }()

    /// Every form of the icon that is on screen, or nil when the menu bar didn't answer in time.
    static func icons() -> [Icon]? {
        #if DEBUG
        // "x y width height": pretend the camera capsule is there, to test its cover on a Mac without one.
        if let test = debugRect("DebugPill") {
            return [Icon(form: .pill, frame: test, spaceBefore: 16, spaceAfter: 8, itemsStart: test.minX - 62, level: 1400)]
        }
        if let test = debugRect("DebugCapsule") { return [debugCamera(test)] }
        #endif
        let windows = screenWindows()
        // Full-screen apps and auto-hide take the menu bar off screen, but its items keep reporting a position.
        let bars = windows.filter { $0.level == Int(CGWindowLevelForKey(.mainMenuWindow)) }
        func isInBar(_ frame: CGRect) -> Bool { bars.contains { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } }
        func level(at frame: CGRect) -> Int {
            // The window server draws some of the menu bar itself. Leave out its topmost windows: the privacy dots
            // and the pointer.
            windows.filter { isSystem($0) && $0.level < topmostLevel && $0.frame.height < 200 && $0.frame.intersects(frame) }
                .map(\.level).max() ?? 0
        }

        let windowsOfAgent = agentWindows()
        let items = statusItems(of: menuBarAgentID)
        // There is always at least a clock or Control Center, so nothing at all means no answer.
        guard !items.isEmpty else { return nil }
        // Activities around the camera are in a window of their own. They are also listed with the menu bar items.
        let cameraWindows = windowsOfAgent.filter { string($0, kAXIdentifierAttribute) == "ax-center-hud-window" }
        // The menu bar's own window holds a slot for every item, whichever app it belongs to.
        let slots = windowsOfAgent.filter { string($0, kAXIdentifierAttribute) != "ax-center-hud-window" }
            .flatMap { children($0) }.compactMap { self.frame($0) }.filter { $0.width < 600 }
        let cameraIcons = cameraWindows.flatMap { find(in: $0, depth: 0) }.compactMap { frame($0) }
            // The opened list is the same element, only taller. Leave that alone.
            .filter { $0.height <= 60 }
        // Other activities there have no identifier, but unlike menu bar items they don't start at the top edge.
        let neighbours = cameraIcons.first.map { icon in
            items.filter { !isIcon($0) }.compactMap { frame($0) }.filter { abs($0.minY - icon.minY) < 3 && $0.height >= icon.height - 6 }
        } ?? []
        let atCamera = cameraIcons.filter { icon in
            // Something else has opened over it.
            !neighbours.contains { $0.height > 60 && $0.intersects(icon) }
        }.map { icon in
            let end = (neighbours + [icon]).map(\.maxX).max() ?? icon.maxX
            return Icon(form: .camera, frame: icon, neighbours: neighbours.filter { $0.height <= 60 },
                        itemsAfter: slots.map(\.minX).filter { $0 >= end }.min() ?? .infinity, level: level(at: icon))
        }
        let pills = items.filter { isIcon($0) }.compactMap { frame($0) }
            .filter { pill in isInBar(pill) && !cameraIcons.contains { $0.intersects(pill) } && pill.height <= 60 }.map { frame in
            let before = slots.map(\.maxX).filter { $0 <= frame.minX + 1 }.max()
            let after = slots.map(\.minX).filter { $0 >= frame.maxX - 1 }.min()
            return Icon(form: .pill, frame: frame, spaceBefore: before.map { frame.minX - $0 } ?? .infinity,
                        spaceAfter: after.map { $0 - frame.maxX } ?? 0, itemsStart: slots.map(\.minX).min(), level: level(at: frame))
        }
        let symbols = statusItems(of: agentID).filter {
            let labels = labels($0)
            return labels.isEmpty || labels.contains(where: { isLabel($0) })
        }.compactMap { frame($0) }.filter { isInBar($0) }.map { Icon(form: .symbol, frame: $0, level: level(at: $0)) }
        return pills + atCamera + symbols
    }

    #if DEBUG
    private static func debugCamera(_ frame: CGRect) -> Icon {
        let other = debugRect("DebugNeighbour").map { [$0] } ?? []
        return Icon(form: .camera, frame: frame, neighbours: other, itemsAfter: frame.maxX + 200, level: 1400)
    }

    static func debugRect(_ key: String) -> CGRect? {
        guard let n = UserDefaults.standard.string(forKey: key)?.split(separator: " ").compactMap({ Double($0) }), n.count == 4 else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }
    #endif

    // MARK: - Matching

    private static func isIcon(_ element: AXUIElement) -> Bool {
        string(element, kAXIdentifierAttribute) == pillPrefix + systemAgentID || labels(element).contains(where: { isLabel($0) })
    }

    private static func isLabel(_ label: String) -> Bool { symbolLabels.contains(label) || label.hasPrefix(englishLabel) }

    private static func labels(_ element: AXUIElement) -> [String] {
        [kAXDescriptionAttribute, kAXTitleAttribute].compactMap { string(element, $0) }.filter { !$0.isEmpty }
    }

    /// The outermost matching elements inside `element`.
    private static func find(in element: AXUIElement, depth: Int) -> [AXUIElement] {
        if isIcon(element) { return [element] }
        guard depth < 8, !belongsToAnotherApp(element) else { return [] }
        return children(element).flatMap { find(in: $0, depth: depth + 1) }
    }

    /// The menu bar's window holds other apps' status items, and through them those apps' entire menus. Never go in.
    private static func belongsToAnotherApp(_ element: AXUIElement) -> Bool {
        [kAXApplicationRole, kAXMenuBarRole, kAXMenuRole].contains(string(element, kAXRoleAttribute) ?? "")
    }

    // MARK: - Reading the screen

    private struct Window { var owner: String, level: Int, frame: CGRect }

    private static let topmostLevel = Int(CGWindowLevelForKey(.maximumWindow)) - 1

    private static func isSystem(_ window: Window) -> Bool { ["MenuBarAgent", "Window Server"].contains(window.owner) }

    private static func screenWindows() -> [Window] {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard let level = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Window(owner: window[kCGWindowOwnerName as String] as? String ?? "", level: level, frame: frame)
        }
    }

    private static func menuBarAgents() -> [AXUIElement] {
        NSRunningApplication.runningApplications(withBundleIdentifier: menuBarAgentID).map { element(for: $0) }
    }

    private static func element(for app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }

    /// MenuBarAgent's windows: the menu bar's items and, on some Macs, the capsule around the camera.
    private static func agentWindows() -> [AXUIElement] {
        menuBarAgents().flatMap { value($0, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func statusItems(of bundleID: String) -> [AXUIElement] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).flatMap { app -> [AXUIElement] in
            guard let bar = value(element(for: app), kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
            return children(bar as! AXUIElement)
        }
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? { value(element, name) as? String }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let value = value(element, "AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }

    // MARK: - Diagnostics

    /// Where macOS puts the icon on this Mac, for support. Everything that belongs to another app is left out.
    static func diagnostics() -> String {
        func text(_ r: CGRect) -> String { String(format: "(%.1f, %.1f, %.1f x %.1f)", r.minX, r.minY, r.width, r.height) }
        var lines: [String] = []
        for screen in NSScreen.screens {
            lines.append("Screen \(text(screen.frame)) scale \(screen.backingScaleFactor) safe top \(screen.safeAreaInsets.top)"
                + " left \(screen.auxiliaryTopLeftArea.map(text) ?? "-") right \(screen.auxiliaryTopRightArea.map(text) ?? "-")")
        }
        lines.append("\nMenu bar windows")
        for window in screenWindows() where isSystem(window) && window.frame.minY < 60 && (window.frame.height < 200 || window.level > 24) {
            lines.append("  \(window.owner) level \(window.level) \(text(window.frame))")
        }
        // Only identifiers known to be the system's own are printed; an app's can name the app.
        func describe(_ element: AXUIElement, depth: Int) {
            let isWindow = string(element, kAXRoleAttribute) == kAXWindowRole
            let found = isIcon(element)
            if isWindow || found {
                let id = string(element, kAXIdentifierAttribute)
                let known = id.map { $0 == "ax-center-hud-window" || $0 == pillPrefix + systemAgentID } ?? false
                lines.append(String(repeating: "  ", count: depth + 1) + "\(isWindow ? "Window" : "ICON") id \(known ? id! : id == nil ? "-" : "(other)") \(frame(element).map(text) ?? "-")")
            }
            guard depth < 8, !belongsToAnotherApp(element) else { return }
            children(element).prefix(60).forEach { describe($0, depth: depth + 1) }
        }
        lines.append("\nMenuBarAgent windows")
        agentWindows().forEach { describe($0, depth: 0) }
        lines.append("\nMenuBarAgent items")
        statusItems(of: menuBarAgentID).forEach { describe($0, depth: 0) }
        lines.append("\nAXVisualSupportAgent items")
        statusItems(of: agentID).forEach { describe($0, depth: 0) }
        lines.append("\nFound")
        lines += (icons() ?? []).map { "  \($0.form) \(text($0.frame)) space \($0.spaceBefore) \($0.spaceAfter) level \($0.level) neighbours \($0.neighbours.map(text)) items after \($0.itemsAfter)" }
        lines.append("\nCovers")
        for window in screenWindows() where window.owner == "Protectionless" && window.level >= Int(CGWindowLevelForKey(.assistiveTechHighWindow)) {
            lines.append("  level \(window.level) \(text(window.frame))")
        }
        return lines.joined(separator: "\n")
    }
}
