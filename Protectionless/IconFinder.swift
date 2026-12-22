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

    /// The symbol's accessibility labels in every language, read from the agent.
    ///
    /// The agent labels it in the Mac's language, but a plain lookup would give the label in a language this app
    /// has, which is only English. So take every language the agent has.
    static let symbolLabels: Set<String> = {
        let path = "/System/Library/PrivateFrameworks/UniversalAccess.framework/Versions/A/Resources/AXVisualSupportAgent.app"
        guard let bundle = Bundle(path: path) else { return [] }
        return Set(bundle.localizations.flatMap { language in
            ["liveActivity.a11y.symbol", "menuExtra.a11y.recentActivity"].compactMap { key in
                let label = bundle.localizedString(forKey: key, value: nil, table: nil,
                                                   localizations: [Locale.Language(identifier: language)])
                return label == key || label.isEmpty ? nil : label
            }
        })
    }()

    /// Every form of the icon that is on screen, or nil when the menu bar didn't answer in time.
    /// `isSwitchedOff`: the symbol is off in macOS's settings. The agent may then still list it, so also check that the
    /// menu bar has a slot for it. Otherwise it's safer to go by the agent alone.
    static func icons(isSwitchedOff: Bool = false) -> [Icon]? {
        #if DEBUG
        // "x y width height": pretend the icon is there, to test its cover.
        if let test = debugRect("DebugPill") {
            return [Icon(form: .pill, frame: test, spaceBefore: 16, spaceAfter: 8, itemsStart: test.minX - 62, level: 1400)]
        }
        // Pretend the menu bar never answers.
        if UserDefaults.standard.bool(forKey: "DebugNoAnswer") { return nil }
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
            if isSwitchedOff, let bar = menuBars.first(where: { $0.frame.intersects(item.frame) }),
               !bar.slots(of: agentID).contains(where: { $0.intersects(item.frame) }) { continue }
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

    static func isLabel(_ label: String) -> Bool { symbolLabels.contains(label) || label.hasPrefix(englishLabel) }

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

    /// How long to wait for an app to answer. Kept short because the menu bar is read several times a second.
    private static var timeout: Float = 0.25

    private static func element(for app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, timeout)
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

    /// Where macOS puts the icon on this Mac, for support. Everything that belongs to another app is left out:
    /// only counts, frames and the system's own identifiers and labels are printed.
    static func diagnostics(status: String) -> String {
        func text(_ r: CGRect) -> String { String(format: "(%.1f, %.1f, %.1f x %.1f)", r.minX, r.minY, r.width, r.height) }
        // Wait longer than usual, so a slow answer shows up as slow rather than as nothing.
        let usual = timeout
        timeout = 1
        defer { timeout = usual }

        var lines = [
            "Accessibility \(AXIsProcessTrusted() ? "allowed" : "not allowed"), status \(status)",
            "Language \(Locale.preferredLanguages.prefix(3).joined(separator: ", ")), icon labels known in \(symbolLabels.count) forms",
        ]
        for screen in NSScreen.screens {
            lines.append("Screen \(text(screen.frame)) scale \(screen.backingScaleFactor) safe top \(screen.safeAreaInsets.top)"
                + " left \(screen.auxiliaryTopLeftArea.map(text) ?? "-") right \(screen.auxiliaryTopRightArea.map(text) ?? "-")")
        }
        lines.append("\nMenu bar windows")
        for window in screenWindows() where isSystem(window) && window.frame.minY < 60 && window.frame.height < 200 {
            lines.append("  \(window.owner) level \(window.level) \(text(window.frame))")
        }

        /// Reads an attribute and says how it went: how many came back, or why nothing did, and how long it took.
        func read(_ element: AXUIElement, _ name: String) -> (value: CFTypeRef?, note: String) {
            var value: CFTypeRef?
            let start = Date.now
            let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
            let time = String(format: "%.0f ms", Date.now.timeIntervalSince(start) * 1000)
            guard error == .success else { return (nil, "\(describe(error)) (\(time))") }
            let count = (value as? [AXUIElement]).map { "\($0.count)" } ?? "1"
            return (value, "\(count) (\(time))")
        }
        // Only identifiers known to be the system's own are printed; an app's can name the app.
        func tree(_ element: AXUIElement, depth: Int) {
            let isWindow = string(element, kAXRoleAttribute) == kAXWindowRole
            let found = isIcon(element)
            if isWindow || found {
                let id = string(element, kAXIdentifierAttribute)
                let known = id.map { $0 == "ax-center-hud-window" || $0 == pillPrefix + systemAgentID } ?? false
                let slots = isWindow ? " slots \(children(element).count)" : ""
                lines.append(String(repeating: "  ", count: depth + 2) + "\(isWindow ? "Window" : "ICON") id \(known ? id! : id == nil ? "-" : "(other)") \(frame(element).map(text) ?? "-")\(slots)")
            }
            guard depth < 8, !belongsToAnotherApp(element) else { return }
            children(element).prefix(60).forEach { tree($0, depth: depth + 1) }
        }
        func items(of app: AXUIElement) -> [AXUIElement] {
            let (bar, note) = read(app, kAXExtrasMenuBarAttribute)
            guard let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else {
                lines.append("  items: \(note)")
                return []
            }
            let (list, listNote) = read(bar as! AXUIElement, kAXChildrenAttribute)
            lines.append("  items: \(listNote)")
            return list as? [AXUIElement] ?? []
        }

        let menuBarAgents = NSRunningApplication.runningApplications(withBundleIdentifier: menuBarAgentID)
        lines.append("\nMenuBarAgent: \(menuBarAgents.isEmpty ? "not running" : "running")")
        for app in menuBarAgents.map({ element(for: $0) }) {
            let (windows, note) = read(app, kAXWindowsAttribute)
            lines.append("  windows: \(note)")
            (windows as? [AXUIElement] ?? []).forEach { tree($0, depth: 0) }
            items(of: app).forEach { tree($0, depth: 0) }
        }
        let agents = NSRunningApplication.runningApplications(withBundleIdentifier: agentID)
        lines.append("\nAXVisualSupportAgent: \(agents.isEmpty ? "not running" : "running")")
        for app in agents.map({ element(for: $0) }) {
            // The agent is part of macOS, so its own labels can be printed.
            for item in items(of: app) {
                let labels = labels(item)
                let matches = labels.isEmpty || labels.contains(where: { isLabel($0) })
                lines.append("    item \(frame(item).map(text) ?? "-") \(matches ? "matches" : "doesn't match"): \(labels.map { "\"\($0)\"" }.joined(separator: ", "))")
            }
        }

        lines.append("\nFound")
        if let icons = icons() {
            if icons.isEmpty { lines.append("  nothing") }
            lines += icons.map { "  \($0.form) \(text($0.frame)) space \($0.spaceBefore) \($0.spaceAfter) level \($0.level)" }
        } else {
            lines.append("  no answer from the menu bar")
        }
        lines.append("\nCovers")
        for window in screenWindows() where window.owner == "Protectionless" && window.level >= Int(CGWindowLevelForKey(.assistiveTechHighWindow)) {
            lines.append("  level \(window.level) \(text(window.frame))")
        }
        return lines.joined(separator: "\n")
    }

    private static func describe(_ error: AXError) -> String {
        switch error {
        case .apiDisabled: "error: accessibility is off for this app"
        case .cannotComplete: "error: no answer"
        case .noValue: "none"
        case .attributeUnsupported: "error: not supported"
        case .invalidUIElement: "error: gone"
        case .notImplemented: "error: not implemented"
        default: "error \(error.rawValue)"
        }
    }
}
