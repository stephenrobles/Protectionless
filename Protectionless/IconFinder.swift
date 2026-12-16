import AppKit
import ApplicationServices

/// Finds the System & App Protection Override icon in the menu bar through the Accessibility API.
///
/// macOS shows it in one of two forms: a Live Activity pill hosted by MenuBarAgent, or, when its Live Activity
/// is turned off, a plain stack symbol that is a status item of AXVisualSupportAgent itself.
enum IconFinder {
    private static let menuBarAgentID = "com.apple.MenuBarAgent"
    private static let systemAgentID = "com.apple.accessibility.AXVisualSupportAgent"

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

    /// Frames of every form on screen, in global coordinates with a top-left origin.
    static func frames() -> [CGRect] {
        let pills = statusItems(of: menuBarAgentID).filter {
            string($0, kAXIdentifierAttribute) == "live-activity-pill-" + systemAgentID
        }
        let symbols = statusItems(of: agentID).filter {
            let item = $0
            let labels = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap { string(item, $0) }.filter { !$0.isEmpty }
            return labels.isEmpty || labels.contains { symbolLabels.contains($0) || $0.hasPrefix("System & App Protection Override") }
        }
        let frames = (pills + symbols).compactMap { frame($0) }
        guard !frames.isEmpty else { return [] }
        // Full-screen apps and auto-hide take the menu bar off screen, but its items keep reporting a position.
        let bars = visibleMenuBars()
        return frames.filter { frame in bars.contains { $0.contains(CGPoint(x: frame.midX, y: frame.midY)) } }
    }

    private static func visibleMenuBars() -> [CGRect] {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.mainMenuWindow)),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }

    private static func statusItems(of bundleID: String) -> [AXUIElement] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).flatMap { app -> [AXUIElement] in
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.25)
            guard let bar = value(element, kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
            return value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []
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
}
