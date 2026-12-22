import ServiceManagement
import SwiftUI

struct ContentView: View {
    @Environment(Hider.self) private var hider
    @Environment(AppUpdater.self) private var updater
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    @State private var copied = false

    private func copyDiagnostics() {
        var model = [CChar](repeating: 0, count: 64), size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let text = "Protectionless \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(String(cString: model))\n"
            + IconFinder.diagnostics(status: "\(hider.status), settings \(hider.iconSwitch.hasAccess ? "allowed" : "not allowed"), problem \(hider.iconSwitch.problem.map { "\($0)" } ?? "none")")
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(text, forType: .string)
    }

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        @Bindable var hider = hider
        @Bindable var updater = updater
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: statusSymbol)
                        .font(.title2)
                        .foregroundStyle(statusColor)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle).font(.headline)
                        Text(statusDetail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                if hider.status == .island, hider.iconSwitch.hasAccess {
                    Button("Open System Settings…") { hider.openLiveActivitySettings() }
                }
            }

            Section {
                access("Menu bar settings", isAllowed: hider.iconSwitch.hasAccess && hider.iconSwitch.problem != .noAccess, button: "Allow…",
                       detail: "Lets Protectionless switch the icon off in macOS itself, around a MacBook's camera too. You choose two settings files, one after the other. It doesn't need Full Disk Access.") {
                    hider.iconSwitch.requestAccess()
                }
                access("System & App Protection Override", isAllowed: hider.canLook, button: "Open System Settings…",
                       detail: "Optional with the access above. Lets Protectionless see if the icon comes back, and cover it until it's gone.") {
                    hider.requestAccess()
                }
            }

            Section {
                Toggle(isOn: $hider.isOn) {
                    Text("Hide the icon")
                    Text("While it's hidden, the menu bar won't show you when an app is controlling your Mac.")
                }
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }

            Section {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates)
                LabeledContent("Version \(version)") {
                    Button("Check Now") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                }
            }

            Section {
                LabeledContent {
                    Button(copied ? "Copied" : "Copy Diagnostics") { copyDiagnostics() }
                        .disabled(!hider.canLook)
                } label: {
                    Text("Still seeing the icon?")
                    Text("Copy details about where macOS puts it on this Mac, then paste them into a message to beard.fm support. Nothing is sent on its own.")
                }
            }

            Section {
                LabeledContent {
                    Button("Quit") { NSApp.terminate(nil) }
                } label: {
                    Text("Quit Protectionless")
                    Text("The icon comes back, and macOS's settings go back to how they were. You can close this window and leave the app running; open it again to return here.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func access(_ title: LocalizedStringKey, isAllowed: Bool, button: LocalizedStringKey, detail: LocalizedStringKey,
                        action: @escaping () -> Void) -> some View {
        LabeledContent {
            if isAllowed {
                Label("Allowed", systemImage: "checkmark").foregroundStyle(.secondary)
            } else {
                Button(button, action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }

    private var statusSymbol: String {
        switch hider.status {
        case _ where hider.isOn && hider.iconSwitch.problem != nil: "exclamationmark.triangle.fill"
        case .needsAccess, .island, .noAnswer: "exclamationmark.triangle.fill"
        case .off: "pause.circle.fill"
        case .waiting, .hiding, .switchedOff, .unchecked: "checkmark.circle.fill"
        }
    }

    private var statusColor: Color {
        switch hider.status {
        case _ where hider.isOn && hider.iconSwitch.problem != nil: .orange
        case .needsAccess, .island, .noAnswer: .orange
        case .off: .secondary
        case .waiting, .hiding, .switchedOff, .unchecked: .green
        }
    }

    private var statusTitle: String {
        switch hider.status {
        case _ where hider.isOn && hider.iconSwitch.problem != nil: "Can't change the menu bar settings"
        case .needsAccess: "Protectionless needs access"
        case .island: "One more step on this Mac"
        case .off: "Not hiding the icon"
        case .waiting: "Ready"
        case .hiding: "Hiding the icon"
        case .switchedOff: "The icon is off"
        case .unchecked: "The icon is switched off"
        case .noAnswer: "Can't read the menu bar"
        }
    }

    private var statusDetail: String {
        switch hider.status {
        case _ where hider.isOn && hider.iconSwitch.problem == .unknownFormat: "This version of macOS keeps them in a way Protectionless doesn't know, so it left them alone. If it can find the icon, it covers it instead."
        case _ where hider.isOn && hider.iconSwitch.problem == .noAccess: "macOS didn't let Protectionless in. Click Allow again and choose both files. If it can find the icon, it covers it in the meantime."
        case .needsAccess: "Click Allow next to Menu bar settings. Protectionless then switches the icon off right away."
        case .off: "The System & App Protection Override icon shows as usual."
        case .island where !hider.iconSwitch.hasAccess: "macOS is showing the icon around your camera, where no app can cover it. Click Allow next to Menu bar settings to switch it off."
        case .island: "macOS is showing the icon around your camera, where no app can cover it. In System & App Protection Override, click the details button for each app and turn off Live Activity. The icon then moves to the menu bar, and Protectionless hides it there."
        case .waiting: "The System & App Protection Override icon isn't in your menu bar right now. It will be hidden when it appears."
        case .hiding: "The System & App Protection Override icon is in your menu bar, out of sight."
        case .switchedOff: "Protectionless turned the System & App Protection Override icon off in macOS's settings. It isn't in your menu bar."
        case .unchecked: "Protectionless turned the System & App Protection Override icon off in macOS's settings. It can't see your menu bar, so it can't check that the icon is gone."
        case .noAnswer: "The menu bar isn't telling Protectionless what's in it, so the icon may still show. Click Allow next to Menu bar settings to switch it off instead."
        }
    }
}
