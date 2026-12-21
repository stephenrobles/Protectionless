import Foundation
import notify

/// Turns the icon off in macOS's own settings, so there is nothing left to cover:
/// - com.apple.universalaccess lists the apps whose Live Activity is hidden. With every app in it, there is no pill,
///   and nothing around the camera of a MacBook with a Dynamic Island.
/// - macOS then shows a plain symbol instead. Control Center's list of menu bar items says whether it is allowed.
///
/// Both files are protected. Choosing each in an Open panel gives access to just that one, without Full Disk Access.
/// The method comes from Disbar by stuible (MIT, https://github.com/stuible/disbar) and the people it credits.
///
/// These calls read files, wait and start processes, so make them off the main thread, one at a time.
nonisolated enum OverrideSettings {
    /// `noAccess`: macOS refused. `unknownFormat`: a later macOS stores this in another way, so leave it alone.
    enum Failure: Error { case noAccess, unknownFormat }

    static let agentID = "com.apple.accessibility.AXVisualSupportAgent"
    static let menuBarFolder = URL.homeDirectory
        .appending(path: "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences", directoryHint: .isDirectory)
    static let activityFile = URL.homeDirectory.appending(path: "Library/Preferences/com.apple.universalaccess.plist", directoryHint: .notDirectory)

    /// Where everything is. Tests point this at made-up files, and then don't call macOS's own function.
    struct Files {
        var menuBar = menuBarFolder.appending(path: "group.com.apple.controlcenter").path
        var agent = agentID
        var activities = "com.apple.universalaccess"
        var isReal = true
        var backups = UserDefaults.standard
    }
    nonisolated(unsafe) static var files = Files()

    private static let itemsKey = "trackedApplications" as CFString
    private static let visibleKey = "NSStatusItem VisibleCC Item-0" as CFString
    private static var menuBarDomain: CFString { files.menuBar as CFString }
    private static var agentDomain: CFString { files.agent as CFString }
    private static var activityDomain: String { files.activities }
    private static let hiddenKey = "APIUsageLiveActivityHiddenClients"
    private static let user = kCFPreferencesCurrentUser

    // MARK: - Access

    /// Throws if macOS doesn't let the app change both files.
    static func checkAccess() throws {
        _ = try menuBarItems()
        // Anyone can read the other file, so only a write tells.
        let probe = "ProtectionlessAccessCheck"
        guard defaults(["write", activityDomain, probe, "-bool", "true"]) != nil else { throw Failure.noAccess }
        _ = defaults(["delete", activityDomain, probe])
    }

    // MARK: - Hiding

    /// Hides the Live Activity of every app that uses the override or has used it. Returns whether that changed anything.
    /// Being thorough starts a process to see what is really saved; otherwise that only happens when there is a new app.
    static func hideActivities(thorough: Bool) throws -> Bool {
        let domain = UserDefaults(suiteName: activityDomain)
        var clients = clients(in: domain?.data(forKey: "DisplayInUseState"))
        if let own = Bundle.main.bundleIdentifier { clients.append(own) }
        if !thorough, let known = domain?.stringArray(forKey: hiddenKey), clients.allSatisfy(known.contains) { return false }
        let hidden = try hiddenClients()
        let new = clients.filter { !hidden.contains($0) }
        guard !new.isEmpty else { return false }
        // Written down first: restoring one that didn't get hidden does no harm, but forgetting one would.
        let ours = files.backups.stringArray(forKey: Backup.activities) ?? []
        files.backups.set(ours + new.filter { !ours.contains($0) }, forKey: Backup.activities)
        try setActivities(new, hidden: true)
        return true
    }

    /// Takes the plain symbol out of the menu bar. Returns whether that changed anything.
    static func switchOffSymbol() throws -> Bool {
        let items = try menuBarItems()
        var changed = false
        for (host, backup) in [(kCFPreferencesCurrentHost, Backup.visibleHere), (kCFPreferencesAnyHost, Backup.visibleAnywhere)] {
            let value = CFPreferencesCopyValue(visibleKey, agentDomain, user, host)
            guard value == nil || value is Bool else { throw Failure.unknownFormat }
            if value as? Bool == false { continue }
            save(value == nil ? "missing" : "shown", as: backup)
            guard write(false as CFBoolean, visibleKey, agentDomain, host) else { throw Failure.noAccess }
            changed = true
        }
        guard MenuBarItems.isAllowed(agentID, in: items) != false else { return changed }
        save(MenuBarItems.entry(for: agentID, in: items) ?? [], as: Backup.item)
        try writeItems(MenuBarItems.setting(agentID, allowed: false, in: items))
        return true
    }

    /// The menu bar only drops the symbol when it sees it go from allowed to not allowed, so make that happen.
    static func nudge() throws {
        try writeItems(MenuBarItems.setting(agentID, allowed: true, in: menuBarItems()))
        Thread.sleep(forTimeInterval: 1.5)
        try writeItems(MenuBarItems.setting(agentID, allowed: false, in: menuBarItems()))
    }

    // MARK: - Restoring

    static var hasChanges: Bool { Backup.all.contains { files.backups.object(forKey: $0) != nil } }

    /// Puts back what was there before, and leaves everything else in these files as it is now.
    static func restore() throws {
        let store = files.backups
        for (host, backup) in [(kCFPreferencesCurrentHost, Backup.visibleHere), (kCFPreferencesAnyHost, Backup.visibleAnywhere)] {
            guard let value = store.string(forKey: backup) else { continue }
            guard write(value == "shown" ? true as CFBoolean : nil, visibleKey, agentDomain, host) else { throw Failure.noAccess }
            store.removeObject(forKey: backup)
        }
        if let entry = store.array(forKey: Backup.item) {
            // Allowed first, for the menu bar to notice and bring the symbol back.
            try writeItems(MenuBarItems.setting(agentID, allowed: true, in: menuBarItems()))
            Thread.sleep(forTimeInterval: 1)
            try writeItems(MenuBarItems.restoring(entry, for: agentID, in: menuBarItems()))
            store.removeObject(forKey: Backup.item)
        }
        if let ours = store.stringArray(forKey: Backup.activities) {
            let hidden = try hiddenClients()
            try setActivities(ours.filter { hidden.contains($0) }, hidden: false)
            store.removeObject(forKey: Backup.activities)
        }
    }

    private enum Backup {
        static let visibleHere = "OriginalSymbolVisibleHere", visibleAnywhere = "OriginalSymbolVisibleAnywhere"
        static let item = "OriginalMenuBarItem", activities = "HiddenActivities"
        static let all = [visibleHere, visibleAnywhere, item, activities]
    }

    /// Only the first value is the original one.
    private static func save(_ value: Any, as key: String) {
        if files.backups.object(forKey: key) == nil { files.backups.set(value, forKey: key) }
    }

    // MARK: - Control Center's list

    private static func menuBarItems() throws -> [Any] {
        let host = kCFPreferencesAnyHost
        guard CFPreferencesSynchronize(menuBarDomain, user, host),
              // Without access the file looks empty. Never take that for an empty list, or writing it would lose the real one.
              let keys = CFPreferencesCopyKeyList(menuBarDomain, user, host), CFArrayGetCount(keys) > 0 else { throw Failure.noAccess }
        guard let value = CFPreferencesCopyValue(itemsKey, menuBarDomain, user, host) else { return [] }
        guard let data = value as? Data, let items = MenuBarItems.decode(data) else { throw Failure.unknownFormat }
        return items
    }

    private static func writeItems(_ items: [Any]?) throws {
        guard let items, let data = MenuBarItems.encode(items) else { throw Failure.unknownFormat }
        guard write(data as CFData, itemsKey, menuBarDomain, kCFPreferencesAnyHost) else { throw Failure.noAccess }
    }

    private static func write(_ value: CFPropertyList?, _ key: CFString, _ domain: CFString, _ host: CFString) -> Bool {
        CFPreferencesSetValue(key, value, domain, user, host)
        return CFPreferencesSynchronize(domain, user, host)
    }

    // MARK: - Live Activities

    /// The apps in macOS's record of who uses the override, by bundle identifier or, without one, path.
    static func clients(in state: Data?) -> [String] {
        guard let state, let record = try? PropertyListSerialization.propertyList(from: state, format: nil) as? [String: Any] else { return [] }
        let now = (record["clients"] as? [[String: Any]] ?? []).map { $0["client"] }
        let before = (record["usage"] as? [[String: Any]] ?? []).map { $0["source"] }
        var seen = Set<String>()
        return (now + before).compactMap { client in
            guard let key = (client as? [String: Any])?["identityKey"] as? String,
                  let prefix = ["bundle:", "path:"].first(where: key.hasPrefix) else { return nil }
            let id = String(key.dropFirst(prefix.count))
            return !id.isEmpty && seen.insert(id).inserted ? id : nil
        }
    }

    /// Read by another process: after a refused write, this one would get its own value back as if it had been saved.
    private static func hiddenClients() throws -> [String] {
        guard let data = defaults(["export", activityDomain, "-"]),
              let domain = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw Failure.noAccess }
        guard let value = domain[hiddenKey] else { return [] }
        guard let hidden = value as? [String] else { throw Failure.unknownFormat }
        return hidden
    }

    private static func setActivities(_ clients: [String], hidden: Bool) throws {
        guard !clients.isEmpty else { return }
        // What System Settings uses. It saves the list and tells the agent.
        typealias Setter = @convention(c) (CFString, Bool) -> Bool
        if files.isReal, let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY),
           let symbol = dlsym(library, "_AXAPIUsageSetLiveActivityHiddenForClient") {
            let set = unsafeBitCast(symbol, to: Setter.self)
            for client in clients { _ = set(client as CFString, hidden) }
        }
        // It reports success even when macOS refuses to save, so check, and write the list another way if needed.
        let saved = try hiddenClients()
        guard clients.contains(where: { saved.contains($0) != hidden }) else { return }
        let list = hidden ? saved + clients.filter { !saved.contains($0) } : saved.filter { !clients.contains($0) }
        guard defaults(["write", activityDomain, hiddenKey, "-array"] + list) != nil else { throw Failure.noAccess }
        if files.isReal { notify_post("com.apple.accessibility.api-usage.live-activity-hidden-clients.changed") }
        let now = try hiddenClients()
        guard clients.allSatisfy({ now.contains($0) == hidden }) else { throw Failure.noAccess }
    }

    /// Runs /usr/bin/defaults and returns its output, or nil if it failed.
    private static func defaults(_ arguments: [String]) -> Data? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/defaults")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}

/// Control Center's list of menu bar items: a flat array in which each app's key is followed by its settings.
nonisolated enum MenuBarItems {
    static func decode(_ data: Data) -> [Any]? {
        guard let items = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any], items.count.isMultiple(of: 2) else { return nil }
        return items
    }

    static func encode(_ items: [Any]) -> Data? { try? PropertyListSerialization.data(fromPropertyList: items, format: .binary, options: 0) }

    private static func index(of app: String, in items: [Any]) -> Int? {
        stride(from: 0, to: items.count - 1, by: 2).first {
            ((items[$0] as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String == app
        }
    }

    /// The app's key and settings, whatever is in them.
    static func entry(for app: String, in items: [Any]) -> [Any]? { index(of: app, in: items).map { Array(items[$0...$0 + 1]) } }

    static func isAllowed(_ app: String, in items: [Any]) -> Bool? {
        index(of: app, in: items).flatMap { (items[$0 + 1] as? [String: Any])?["isAllowed"] as? Bool }
    }

    /// Changes only `isAllowed`, or adds the app. Nil if its settings aren't in the known format.
    static func setting(_ app: String, allowed: Bool, in items: [Any]) -> [Any]? {
        var items = items
        if let index = index(of: app, in: items) {
            guard var settings = items[index + 1] as? [String: Any] else { return nil }
            settings["isAllowed"] = allowed
            items[index + 1] = settings
        } else {
            let key = ["bundle": ["_0": app]]
            items = [key, ["isAllowed": allowed, "location": key, "menuItemLocations": [key]] as [String: Any]] + items
        }
        return items
    }

    /// Puts an earlier `entry` back, or takes the app out if it had none.
    static func restoring(_ entry: [Any], for app: String, in items: [Any]) -> [Any]? {
        guard entry.isEmpty || entry.count == 2 else { return nil }
        var items = items
        if let index = index(of: app, in: items) { items.replaceSubrange(index...index + 1, with: entry) } else { items = entry + items }
        return items
    }
}
