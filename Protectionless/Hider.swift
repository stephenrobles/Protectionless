import AppKit
import ApplicationServices
import Observation

/// Keeps the icon out of sight: switched off in macOS's settings if the app may change them, and with a cover over it
/// whenever it is in the menu bar anyway.
@Observable
final class Hider {
    /// `island`: the icon is around the camera, where nothing can cover it. `switchedOff`: it is off in macOS's settings,
    /// and not in the menu bar. `unchecked`: it is off there, but the app can't see the menu bar. `noAnswer`: the app may
    /// look at the menu bar, but gets no answer from it, and that is the only way it has to hide the icon.
    enum Status { case needsAccess, off, waiting, hiding, island, switchedOff, unchecked, noAnswer }

    /// macOS's own settings for the icon.
    let iconSwitch = IconSwitch()
    /// The app can find the icon in the menu bar.
    private(set) var canLook = false

    private(set) var status = Status.waiting

    var isOn = UserDefaults.standard.object(forKey: "HideIcon") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "HideIcon")
            if !isOn { iconSwitch.restore() }
            update()
        }
    }

    @ObservationIgnored private var covers: [CoverWindow] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastAnswer = Date.now
    @ObservationIgnored private var lastFrames: [CGRect] = []
    @ObservationIgnored private var follower: Timer?
    @ObservationIgnored private var followUntil = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func start() {
        iconSwitch.start()
        if !isOn { iconSwitch.restore() }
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

    /// Leaves the menu bar to macOS, before quitting.
    func stop() {
        timer?.invalidate()
        follower?.invalidate()
        covers.forEach { $0.remove() }
    }

    private func redraw(on name: Notification.Name, from center: NotificationCenter) -> NSObjectProtocol {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.covers.forEach { $0.reset() }
                if name == NSWorkspace.didWakeNotification { self?.iconSwitch.didWake() }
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
        if trusted != canLook { canLook = trusted }
        let isSwitchedOff = iconSwitch.hasAccess && iconSwitch.problem == nil
        var found: [IconFinder.Icon]?
        if trusted && isOn {
            found = IconFinder.icons(isSwitchedOff: isSwitchedOff)
            if found == nil, Date.now.timeIntervalSince(lastAnswer) < 5 {
                return // A busy Mac can be slow to answer. Leave the covers where they are.
            }
        }
        if found != nil || !trusted || !isOn { lastAnswer = .now }
        // No answer isn't the same as no icon: without one, the symbol has to be switched off unseen.
        if isOn { iconSwitch.keepOff(symbolIsVisible: found.map { $0.contains { $0.form == .symbol } }) }
        var items = found ?? []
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

        let new = Self.status(isOn: isOn, canLook: trusted, hasSettings: iconSwitch.hasAccess, isSwitchedOff: isSwitchedOff,
                              isAnswered: found != nil, isInIsland: isInIsland, isInMenuBar: !items.isEmpty)
        if new != status { status = new }
    }

    /// `isAnswered`: the menu bar said what is in it. Only then does not finding the icon mean that it isn't there.
    nonisolated static func status(isOn: Bool, canLook: Bool, hasSettings: Bool, isSwitchedOff: Bool,
                                   isAnswered: Bool, isInIsland: Bool, isInMenuBar: Bool) -> Status {
        if !canLook && !hasSettings { return .needsAccess }
        if !isOn { return .off }
        if isInIsland { return .island }
        if isInMenuBar { return .hiding }
        if isSwitchedOff { return isAnswered ? .switchedOff : .unchecked }
        return isAnswered ? .waiting : .noAnswer
    }
}
