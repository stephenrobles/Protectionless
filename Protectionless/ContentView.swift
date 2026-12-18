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
            + IconFinder.diagnostics(status: "\(hider.status)")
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
                if hider.status == .needsAccess {
                    Button("Open System Settings…") { hider.requestAccess() }
                }
                if hider.status == .island {
                    Button("Open System Settings…") { hider.openLiveActivitySettings() }
                }
            }

            Section {
                Toggle(isOn: $hider.isOn) {
                    Text("Hide the icon")
                    Text("While it's hidden, the menu bar won't show you when an app is controlling your Mac. Protectionless counts as one of those apps, since it has to look for the icon.")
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
                        .disabled(hider.status == .needsAccess)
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
                    Text("The icon comes back. You can close this window and leave the app running; open it again to return here.")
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

    private var statusSymbol: String {
        switch hider.status {
        case .needsAccess, .island: "exclamationmark.triangle.fill"
        case .off: "pause.circle.fill"
        case .waiting, .hiding: "checkmark.circle.fill"
        }
    }

    private var statusColor: Color {
        switch hider.status {
        case .needsAccess, .island: .orange
        case .off: .secondary
        case .waiting, .hiding: .green
        }
    }

    private var statusTitle: String {
        switch hider.status {
        case .needsAccess: "Protectionless needs access"
        case .island: "One more step on this Mac"
        case .off: "Not hiding the icon"
        case .waiting: "Ready"
        case .hiding: "Hiding the icon"
        }
    }

    private var statusDetail: String {
        switch hider.status {
        case .needsAccess: "In Privacy & Security, open System & App Protection Override and turn on Protectionless. It needs that to find the icon, and starts right away."
        case .off: "The System & App Protection Override icon shows as usual."
        case .island: "macOS is showing the icon around your camera, where no app can cover it. In System & App Protection Override, click the details button for each app and turn off Live Activity. The icon then moves to the menu bar, and Protectionless hides it there."
        case .waiting: "The System & App Protection Override icon isn't in your menu bar right now. It will be hidden when it appears."
        case .hiding: "The System & App Protection Override icon is in your menu bar, out of sight."
        }
    }
}
