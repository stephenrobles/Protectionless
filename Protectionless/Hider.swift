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

    func start() {
        // macOS sends no notice when menu bar items move, so look for them a few times a second.
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        update()
    }

    /// Shows macOS's own request, which adds Protectionless to the Accessibility list, and opens that list.
    func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard !AXIsProcessTrustedWithOptions(options),
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    private func update() {
        let trusted = AXIsProcessTrusted()
        let items = trusted && isOn ? IconFinder.frames() : []
        while covers.count < items.count { covers.append(CoverWindow()) }
        for (cover, item) in zip(covers, items) { cover.cover(item) }
        for cover in covers.dropFirst(items.count) where cover.isVisible { cover.orderOut(nil) }

        let new: Status = !trusted ? .needsAccess : !isOn ? .off : items.isEmpty ? .waiting : .hiding
        if new != status { status = new }
    }
}
