import Foundation
import Testing
@testable import Protectionless

/// Runs the whole cycle on made-up files in a temporary folder, which is deleted afterwards.
@Suite(.serialized)
final class SettingsFilesTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Protectionless-\(UUID().uuidString)")
    private var menuBar: String { folder.appending(path: "menubar").path }
    private var activities: String { folder.appending(path: "activities").path }
    /// Settings for just this Mac can't be kept in a folder of choice. macOS may leave an empty file with this name.
    private let agent = "test.protectionless.agent"
    private let user = kCFPreferencesCurrentUser, any = kCFPreferencesAnyHost
    private let visible = "NSStatusItem VisibleCC Item-0" as CFString
    private let other: [Any] = [["bundle": ["_0": "com.example.one"]], ["isAllowed": true, "extra": 7] as [String: Any]]

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        OverrideSettings.files = .init(menuBar: menuBar, agent: agent, activities: activities, isReal: false,
                                       backups: UserDefaults(suiteName: folder.appending(path: "backups").path)!)
        clearAgent()
        set("trackedApplications", MenuBarItems.encode(other)! as CFData, in: menuBar)
        let state: [String: Any] = ["clients": [["client": ["identityKey": "bundle:com.example.new"]]]]
        set("DisplayInUseState", try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0) as CFData, in: activities)
        set("APIUsageLiveActivityHiddenClients", ["com.example.earlier"] as CFArray, in: activities)
    }

    deinit {
        OverrideSettings.files = .init()
        try? FileManager.default.removeItem(at: folder)
        clearAgent()
    }

    private func clearAgent() {
        for host in [kCFPreferencesCurrentHost, any] {
            CFPreferencesSetValue(visible, nil, agent as CFString, user, host)
            CFPreferencesSynchronize(agent as CFString, user, host)
        }
    }

    private func set(_ key: String, _ value: CFPropertyList?, in domain: String) {
        CFPreferencesSetValue(key as CFString, value, domain as CFString, user, any)
        CFPreferencesSynchronize(domain as CFString, user, any)
    }

    private func value(_ key: String, in domain: String) -> Any? {
        CFPreferencesSynchronize(domain as CFString, user, any)
        return CFPreferencesCopyValue(key as CFString, domain as CFString, user, any)
    }

    private var items: [Any] { (value("trackedApplications", in: menuBar) as? Data).flatMap(MenuBarItems.decode) ?? [] }
    private var hidden: [String] { value("APIUsageLiveActivityHiddenClients", in: activities) as? [String] ?? [] }

    @Test func hidesThenPutsEverythingBack() throws {
        try OverrideSettings.checkAccess()
        #expect(value("ProtectionlessAccessCheck", in: activities) == nil)
        #expect(!OverrideSettings.hasChanges)

        #expect(try OverrideSettings.switchOffSymbol())
        #expect(try !OverrideSettings.switchOffSymbol())
        #expect(MenuBarItems.isAllowed(OverrideSettings.agentID, in: items) == false)
        #expect(value(visible as String, in: agent) as? Bool == false)
        #expect(try OverrideSettings.hideActivities(thorough: true))
        #expect(try !OverrideSettings.hideActivities(thorough: true))
        #expect(hidden.contains("com.example.new") && hidden.contains("com.example.earlier"))

        try OverrideSettings.nudge()
        #expect(MenuBarItems.isAllowed(OverrideSettings.agentID, in: items) == false)
        #expect(OverrideSettings.hasChanges)

        try OverrideSettings.restore()
        #expect(items as NSArray == other as NSArray)
        #expect(value(visible as String, in: agent) == nil)
        #expect(hidden == ["com.example.earlier"])
        #expect(!OverrideSettings.hasChanges)
    }

    @Test func leavesAnUnreadableListAlone() throws {
        let nonsense = Data("something newer".utf8)
        set("trackedApplications", nonsense as CFData, in: menuBar)
        #expect(throws: OverrideSettings.Failure.unknownFormat) { try OverrideSettings.switchOffSymbol() }
        #expect(value("trackedApplications", in: menuBar) as? Data == nonsense)
        #expect(!OverrideSettings.hasChanges)
    }

    @Test func doesNotTakeNoAccessForAnEmptyList() {
        OverrideSettings.files.menuBar = folder.appending(path: "missing").path
        #expect(throws: OverrideSettings.Failure.noAccess) { try OverrideSettings.switchOffSymbol() }
        #expect(!OverrideSettings.hasChanges)
    }
}
