import AppKit
import Observation

/// Keeps the icon switched off in macOS's settings, once the user has given access to them. See `OverrideSettings`.
@Observable
final class IconSwitch {
    /// The app can change both settings files.
    private(set) var hasAccess = false
    private(set) var problem: OverrideSettings.Failure?

    @ObservationIgnored private let queue = DispatchQueue(label: "fm.beard.Protectionless.settings", qos: .utility)
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private var nextCheck = Date.distantPast
    @ObservationIgnored private var nextThoroughCheck = Date.distantPast
    @ObservationIgnored private var nudges = Nudges()
    /// Without a view of the menu bar: when the symbol is likely to be back.
    @ObservationIgnored private var expected: Date?

    private static let askedKey = "SettingsAccess"
    private enum Place: String, CaseIterable { case menuBar, activities }

    /// Uses the access from an earlier launch. Until the user has been asked, this leaves the files alone, because just
    /// looking at one makes macOS show a request.
    func start() {
        guard UserDefaults.standard.bool(forKey: Self.askedKey) else { return }
        for place in Place.allCases {
            guard let data = UserDefaults.standard.data(forKey: "Access.\(place.rawValue)") else { continue }
            var isStale = false
            let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
            _ = url?.startAccessingSecurityScopedResource()
        }
        checkAccess()
    }

    private func checkAccess() {
        do {
            try OverrideSettings.checkAccess()
            problem = nil
        } catch {
            problem = error as? OverrideSettings.Failure ?? .noAccess
        }
        hasAccess = problem == nil
        nextCheck = .distantPast
        nextThoroughCheck = .distantPast
    }

    /// Asks for both files, one Open panel each.
    func requestAccess() {
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        for place in Place.allCases { guard ask(for: place) else { return } }
        checkAccess()
    }

    private func ask(for place: Place) -> Bool {
        let target = place == .menuBar ? OverrideSettings.menuBarFolder : OverrideSettings.activityFile
        let panel = NSOpenPanel()
        let only = OnlyChoice(target)
        panel.delegate = only
        panel.canChooseFiles = place == .activities
        panel.canChooseDirectories = place == .menuBar
        panel.showsHiddenFiles = true
        panel.directoryURL = target
        panel.prompt = "Allow"
        switch place {
        case .menuBar:
            // Another app's folder: macOS asks about that first, and the panel can't open there without a yes.
            _ = try? FileManager.default.contentsOfDirectory(atPath: target.path)
            panel.message = "1 of 2: Click Allow to let Protectionless change which icons are in the menu bar. It only changes this one."
        case .activities:
            panel.message = "2 of 2: Select com.apple.universalaccess.plist and click Allow to let Protectionless hide the Live Activity."
        }
        NSApp.activate()
        let answer = withExtendedLifetime(only) { panel.runModal() }
        guard answer == .OK, let url = panel.url, OnlyChoice.isSame(url, target) else { return false }
        if let data = try? url.bookmarkData(options: .withSecurityScope) { UserDefaults.standard.set(data, forKey: "Access.\(place.rawValue)") }
        _ = url.startAccessingSecurityScopedResource()
        return true
    }

    /// Call often. `symbolIsVisible` is nil when the app can't look at the menu bar.
    func keepOff(symbolIsVisible: Bool?) {
        guard hasAccess, !isWorking else { return }
        let now = Date.now
        let agent = Self.menuBarProcess()
        let store = UserDefaults.standard, agentKey = "NudgedMenuBar"
        var nudge = false
        if let symbolIsVisible {
            nudge = nudges.isDue(symbolIsVisible: symbolIsVisible, at: now)
        } else {
            // A new menu bar process, as after logging in, may show the symbol again. Give it time to set itself up.
            if expected == nil, let agent, agent != store.string(forKey: agentKey) { expected = now + 4 }
            nudge = expected.map { $0 <= now } ?? false
        }
        guard nudge || now >= nextCheck else { return }
        nextCheck = now + 2
        isWorking = true
        if nudge { expected = nil }
        let thorough = now >= nextThoroughCheck
        if thorough { nextThoroughCheck = now + 60 }
        queue.async {
            var problem: OverrideSettings.Failure?, changed = false
            do {
                let hid = try OverrideSettings.hideActivities(thorough: thorough)
                let switchedOff = try OverrideSettings.switchOffSymbol()
                changed = hid || switchedOff
                if nudge { try OverrideSettings.nudge() }
            } catch {
                problem = error as? OverrideSettings.Failure ?? .noAccess
            }
            DispatchQueue.main.async { [problem, changed] in
                self.isWorking = false
                guard problem == nil else {
                    self.problem = problem
                    self.nextCheck = .now + 60
                    self.nextThoroughCheck = .distantPast
                    return
                }
                if thorough { self.problem = nil }
                if nudge { store.set(agent, forKey: agentKey) }
                // Hiding an app's Live Activity makes macOS show the symbol in its place a moment later.
                if changed && symbolIsVisible == nil { self.expected = .now + 3 }
            }
        }
    }

    /// The symbol can come back when the Mac wakes.
    func didWake() {
        nudges = Nudges()
        expected = .now + 3
    }

    /// A change that is still being made counts too: its original value may not be saved yet.
    var needsRestoring: Bool { isWorking || OverrideSettings.hasChanges }

    /// Puts macOS's settings back, after any change still being made. `completion` is called on the main thread.
    func restore(completion: @escaping () -> Void = {}) {
        guard needsRestoring else { return completion() }
        expected = nil
        nudges = Nudges()
        UserDefaults.standard.removeObject(forKey: "NudgedMenuBar")
        queue.async {
            var failed = false
            do { try OverrideSettings.restore() } catch { failed = true }
            DispatchQueue.main.async { [failed] in
                self.problem = failed ? .noAccess : nil
                completion()
            }
        }
    }

    /// Tells one run of the menu bar from the next.
    private static func menuBarProcess() -> String? {
        guard let id = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &info, size) == size else { return "\(id)" }
        return "\(id) \(info.pbi_start_tvsec)"
    }
}

/// When to nudge the menu bar about a symbol that is still there: soon at first, then less and less often.
nonisolated struct Nudges {
    private var seenSince: Date?
    private var lastSeen = Date.distantPast
    private var next = Date.distantPast
    private var count = 0

    mutating func isDue(symbolIsVisible: Bool, at now: Date) -> Bool {
        guard symbolIsVisible else {
            seenSince = nil
            // Gone for a minute means it worked, so start over next time.
            if now.timeIntervalSince(lastSeen) > 60 { count = 0; next = .distantPast }
            return false
        }
        lastSeen = now
        if seenSince == nil { seenSince = now }
        // The menu bar misses the change while it is still setting the symbol up.
        guard let seenSince, now.timeIntervalSince(seenSince) >= 1.5, now >= next else { return false }
        next = now + min(5 * pow(2, Double(count)), 300)
        count += 1
        return true
    }
}

/// Lets an Open panel choose one file or folder and nothing else.
private final class OnlyChoice: NSObject, NSOpenSavePanelDelegate {
    private let target: URL
    init(_ target: URL) { self.target = target }

    static func isSame(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.path == b.standardizedFileURL.path }
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool { Self.isSame(url, target) }
}
