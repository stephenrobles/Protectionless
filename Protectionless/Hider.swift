import AppKit
import ApplicationServices
import Observation

/// Keeps a cover over the icon whenever it is in the menu bar.
@Observable
final class Hider {
    /// `island`: the icon is around the camera, where nothing can cover it.
    enum Status { case needsAccess, off, waiting, hiding, island }

    private(set) var status = Status.waiting

    var isOn = UserDefaults.standard.object(forKey: "HideIcon") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "HideIcon")
            update()
        }
    }

    @ObservationIgnored private var covers: [CoverWindow] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastAnswer = Date.distantPast
    @ObservationIgnored private var lastFrames: [CGRect] = []
    @ObservationIgnored private var follower: Timer?
    @ObservationIgnored private var followUntil = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func start() {
        // macOS sends no notice when menu bar items move, so look for them a few times a second.
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // A cover can be left blank or on another Space by these, so draw it again.
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.activeSpaceDidChangeNotification]
            .map { redraw(on: $0, from: workspace) }
            + [redraw(on: NSApplication.didChangeScreenParametersNotification, from: .default)]
        update()
    }

    private func redraw(on name: Notification.Name, from center: NotificationCenter) -> NSObjectProtocol {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.covers.forEach { $0.reset() }
                self?.update()
            }
        }
    }

    /// System Settings ▸ Privacy & Security ▸ System & App Protection Override. Each app's details there have a Live
    /// Activity switch. With it off, that app's activity only ever shows as the plain symbol in the menu bar.
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")

    func openLiveActivitySettings() {
        guard let url = Self.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func follow() {
        followUntil = .now + 1
        guard follower == nil else { return }
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date.now > self.followUntil {
                    self.follower?.invalidate()
                    self.follower = nil
                } else {
                    self.update()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        follower = timer
    }

    /// Shows macOS's own request, which adds Protectionless to the System & App Protection Override list, and opens that list.
    func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard !AXIsProcessTrustedWithOptions(options),
              let url = Self.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func update() {
        let trusted = AXIsProcessTrusted()
        var items: [IconFinder.Icon] = []
        if trusted && isOn {
            if let found = IconFinder.icons() {
                items = found
                lastAnswer = .now
            } else if Date.now.timeIntervalSince(lastAnswer) < 5 {
                return // A busy Mac can be slow to answer. Leave the covers where they are.
            }
        }
        let isInIsland = items.contains { $0.form == .island }
        items.removeAll { $0.form == .island }
        while covers.count < items.count { covers.append(CoverWindow()) }
        for (cover, item) in zip(covers, items) { cover.cover(item) }
        for cover in covers.dropFirst(items.count) where cover.isVisible { cover.remove() }

        // Items slide when the menu bar makes room, so keep up with them until they settle.
        let frames = items.map(\.frame)
        if frames != lastFrames {
            lastFrames = frames
            follow()
        }

        let new: Status = !trusted ? .needsAccess : !isOn ? .off : isInIsland ? .island : items.isEmpty ? .waiting : .hiding
        if new != status { status = new }
    }
}
