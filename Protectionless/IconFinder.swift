import AppKit
import ApplicationServices

/// Finds the System & App Protection Override icon in the menu bar through the Accessibility API.
///
/// macOS shows it in one of three forms:
/// - a Live Activity pill among the menu bar items, hosted by MenuBarAgent;
/// - on a MacBook with a Dynamic Island, that activity in the black capsule around the camera or a bubble beside it.
///   macOS draws that area over every window, whatever its level or space, so it can be found but not covered;
/// - with its Live Activity turned off, a plain stack symbol: a status item of AXVisualSupportAgent itself.
///
/// With more than one display, each has a menu bar with its own copy of the icon. The lists of menu bar items only
/// give positions on the active display, but MenuBarAgent has a window for every display's bar.
enum IconFinder {
    struct Icon: Equatable {
        enum Form: Equatable { case pill, island, symbol }
        var form: Form
        /// In global coordinates with a top-left origin, like every rectangle here.
        var frame: CGRect
        /// How much empty menu bar there is on each side of it.
        var spaceBefore: CGFloat = 0, spaceAfter: CGFloat = 0
        /// Where the empty stretch before every menu bar item ends, if this is known.
        var itemsStart: CGFloat?
        /// The left end of the menu bar it is in.
        var barStart: CGFloat = 0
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
        // "x y width height": pretend the icon is there, to test its cover.
        if let test = debugRect("DebugPill") {
            return [Icon(form: .pill, frame: test, spaceBefore: 16, spaceAfter: 8, itemsStart: test.minX - 62, level: 1400)]
        }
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
        let listed = statusItems(of: menuBarAgentID)
        // There is always at least a clock or Control Center, so nothing at all means no answer.
        guard !listed.isEmpty else { return nil }
        // Activities around the camera have a window of their own. They are also listed with the menu bar items.
        func isIsland(_ window: AXUIElement) -> Bool { string(window, kAXIdentifierAttribute) == "ax-center-hud-window" }
        let island = windowsOfAgent.filter(isIsland).flatMap { find(in: $0, depth: 0) }.compactMap { frame($0) }
        let menuBars = windowsOfAgent.filter { !isIsland($0) }.compactMap { MenuBar($0) }

        func pill(_ frame: CGRect, in bar: MenuBar?) -> Icon {
            let slots = bar?.slots.map(\.frame).filter { $0.width < 600 } ?? []
            let before = slots.map(\.maxX).filter { $0 <= frame.minX + 1 }.max()
            let after = slots.map(\.minX).filter { $0 >= frame.maxX - 1 }.min()
            return Icon(form: .pill, frame: frame, spaceBefore: before.map { frame.minX - $0 } ?? .infinity,
                        spaceAfter: after.map { $0 - frame.maxX } ?? 0, itemsStart: slots.map(\.minX).min(),
                        barStart: bar?.frame.minX ?? 0, level: level(at: frame))
        }
        var pills = menuBars.flatMap { bar in bar.slots.filter { isIcon($0.element) }.map { pill($0.frame, in: bar) } }
        // The list of items should have nothing new, but don't miss the icon if a window couldn't be read.
        for frame in listed.filter({ isIcon($0) }).compactMap({ frame($0) }) where !pills.contains(where: { $0.frame.intersects(frame) }) {
            pills.append(pill(frame, in: menuBars.first { $0.frame.intersects(frame) }))
        }
        pills.removeAll { pill in !isInBar(pill.frame) || island.contains { $0.intersects(pill.frame) } }

        let ownItems = statusItems(of: agentID).compactMap { item in frame(item).map { (element: item, frame: $0) } }
            .sorted { $0.frame.minX < $1.frame.minX }
        var symbols: [CGRect] = []
        for (index, item) in ownItems.enumerated() {
            let labels = labels(item.element)
            guard labels.isEmpty || labels.contains(where: { isLabel($0) }) else { continue }
            symbols.append(item.frame)
            // The other displays' bars only say which app a slot belongs to, so go by the order of the agent's slots.
            for bar in menuBars where !bar.frame.intersects(item.frame) {
                let slots = bar.slots(of: agentID)
                guard slots.count == ownItems.count else { continue }
                let slot = slots[index]
                symbols.append(CGRect(x: slot.midX - item.frame.width / 2, y: slot.midY - item.frame.height / 2,
                                      width: item.frame.width, height: item.frame.height))
            }
        }
        return pills + symbols.filter { isInBar($0) }.map { Icon(form: .symbol, frame: $0, level: level(at: $0)) }
            + island.map { Icon(form: .island, frame: $0, level: level(at: $0)) }
    }

    #if DEBUG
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

    /// One display's menu bar, with a slot for every item, whichever app it belongs to.
    private struct MenuBar {
        var frame: CGRect
        var slots: [(element: AXUIElement, frame: CGRect)]

        init?(_ window: AXUIElement) {
            guard let frame = IconFinder.frame(window) else { return nil }
            self.frame = frame
            slots = children(window).compactMap { slot in IconFinder.frame(slot).map { (slot, $0) } }
        }

        /// The slots that hold an app's items, from left to right. This asks only whose they are, not what is in them.
        func slots(of bundleID: String) -> [CGRect] {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier)
            return slots.filter { slot in
                children(slot.element).contains { item in
                    var owner: pid_t = 0
                    return AXUIElementGetPid(item, &owner) == .success && apps.contains(owner)
                }
            }.map(\.frame).sorted { $0.minX < $1.minX }
        }
    }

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
        for window in screenWindows() where isSystem(window) && window.frame.minY < 60 && window.frame.height < 200 {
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
        lines += (icons() ?? []).map { "  \($0.form) \(text($0.frame)) space \($0.spaceBefore) \($0.spaceAfter) level \($0.level)" }
        lines.append("\nCovers")
        for window in screenWindows() where window.owner == "Protectionless" && window.level >= Int(CGWindowLevelForKey(.assistiveTechHighWindow)) {
            lines.append("  level \(window.level) \(text(window.frame))")
        }
        return lines.joined(separator: "\n")
    }
}
