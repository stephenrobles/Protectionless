import AppKit
import ApplicationServices
import Observation

/// Keeps a cover over the icon whenever it is in the menu bar.
@Observable
final class Hider {
    enum Status { case needsAccess, off, waiting, hiding }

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
    /// The lock screen and screen saver, when they are up. A cover on the top layer would show over them.
    @ObservationIgnored private var away: Set<String> = []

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
            + [("com.apple.screenIsLocked", "lock", true), ("com.apple.screenIsUnlocked", "lock", false),
               ("com.apple.screensaver.didstart", "saver", true), ("com.apple.screensaver.didstop", "saver", false)].map { name, reason, starts in
                DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        if starts { self?.away.insert(reason) } else { self?.away.remove(reason) }
                        self?.covers.forEach { $0.reset() }
                        self?.update()
                    }
                }
            }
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

    /// Shows macOS's own request, which adds Protectionless to the Accessibility list, and opens that list.
    func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard !AXIsProcessTrustedWithOptions(options),
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    private func update() {
        guard away.isEmpty else { return }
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
        while covers.count < items.count { covers.append(CoverWindow()) }
        for (cover, item) in zip(covers, items) { cover.cover(item) }
        for cover in covers.dropFirst(items.count) where cover.isVisible { cover.remove() }

        // Items slide when the menu bar makes room, so keep up with them until they settle.
        let frames = items.map(\.frame)
        if frames != lastFrames {
            lastFrames = frames
            follow()
        }

        let new: Status = !trusted ? .needsAccess : !isOn ? .off : items.isEmpty ? .waiting : .hiding
        if new != status { status = new }
    }
}
