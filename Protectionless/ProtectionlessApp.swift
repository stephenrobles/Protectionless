import AppKit
import SwiftUI

@main
enum ProtectionlessApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

/// The app has no menu bar icon of its own. Opening it shows its window; started at login, it stays out of sight.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let hider = Hider()
    private let updater = AppUpdater()
    private lazy var window: NSWindow = makeWindow()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if CommandLine.arguments.contains("-DebugPrint") { print(IconFinder.diagnostics(status: "debug")); exit(0) }
        #endif
        // Unit tests run inside the app: leave the menu bar and the screen alone.
        if isRunningTests { return }
        NSApp.mainMenu = makeMenu()
        hider.start()
        if !launchedAtLogin || hider.status == .needsAccess { showWindow() }
    }

    /// Quitting brings the icon back, so that nothing stays changed if the app is then deleted. Logging out, restarting
    /// and updating don't count: the app is back right after.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let isLoggingOut = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason) != nil
        guard !isRunningTests, !isLoggingOut, !updater.isRelaunching, hider.iconSwitch.needsRestoring else { return .terminateNow }
        hider.stop()
        hider.iconSwitch.restore { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    private var isRunningTests: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    private var launchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    private func showWindow() {
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // activate() is only a request that macOS can decline for a background app.
        window.orderFrontRegardless()
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: ContentView().environment(hider).environment(updater))
        controller.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: controller)
        window.title = "Protectionless"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior.formUnion([.moveToActiveSpace, .fullScreenAuxiliary])
        return window
    }

    /// Only seen while the window is in front; it gives the usual shortcuts (⌘W, ⌘Q) something to work with.
    private func makeMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Protectionless", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updates = appMenu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updates.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Protectionless", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let menu = NSMenu()
        for submenu in [appMenu, windowMenu] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }

    @objc private func checkForUpdates() { updater.checkForUpdates() }
}
