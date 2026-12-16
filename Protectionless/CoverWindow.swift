import AppKit

/// A window that makes the icon's spot look like empty menu bar.
///
/// The menu bar is see-through, so no fixed colour matches every wallpaper. Instead, the window server takes a patch
/// of the real bar beside the icon and repeats it across, every other copy mirrored so the edges meet. The app never
/// receives those pixels, so this needs no Screen Recording access.
final class CoverWindow: NSWindow {
    private var icon: IconFinder.Icon?
    private var camera: CGRect?
    /// Takes the clicks on the hidden spot. The cover itself can reach over other items, so it lets clicks through.
    private let blocker = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        setAccessibilityElement(false)
        ignoresMouseEvents = true
        blocker.isOpaque = false
        blocker.backgroundColor = .clear
        blocker.ignoresMouseEvents = false // Set outright, this also catches clicks where a window is clear.
        blocker.hasShadow = false
        blocker.isReleasedWhenClosed = false
        blocker.animationBehavior = .none
        blocker.hidesOnDeactivate = false
        blocker.collectionBehavior = collectionBehavior
        blocker.setAccessibilityElement(false)
        let view = NSView()
        view.wantsLayer = true
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Without this, AppKit pushes windows down out of the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func cover(_ icon: IconFinder.Icon) {
        let camera = icon.form == .capsule ? Self.cameraArea(near: icon.frame) : nil
        if icon != self.icon || camera != self.camera {
            self.icon = icon
            self.camera = camera
            level = NSWindow.Level(max(icon.level + 1, Int(CGWindowLevelForKey(.assistiveTechHighWindow))))
            blocker.level = level
            rebuild(icon, camera: camera)
        }
        if !isVisible {
            orderFrontRegardless()
            blocker.orderFrontRegardless()
        }
    }

    func remove() {
        orderOut(nil)
        blocker.orderOut(nil)
        icon = nil
    }

    /// Draws everything again at the next `cover(_:)`.
    func reset() { remove() }

    /// The part of the display taken up by the camera, in global coordinates with a top-left origin.
    private static func cameraArea(near icon: CGRect) -> CGRect? {
        #if DEBUG
        if let test = IconFinder.debugRect("DebugCamera") { return test }
        #endif
        guard let primary = NSScreen.screens.first else { return nil }
        for screen in NSScreen.screens {
            guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, right.minX > left.maxX else { continue }
            let top = primary.frame.height - screen.frame.maxY
            let area = CGRect(x: left.maxX, y: top, width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
            if area.intersects(icon) { return area }
        }
        return nil
    }

    // MARK: - Drawing

    private func rebuild(_ icon: IconFinder.Icon, camera: CGRect?) {
        guard let primary = NSScreen.screens.first, let root = contentView?.layer else { return }
        // What to hide, and how much of the bar before it (and, around the camera, after it) to copy.
        var hidden = icon.frame, before: CGFloat, after: CGFloat = 0
        switch icon.form {
        case .pill:
            hidden = hidden.insetBy(dx: -1, dy: -1)
            before = min(26, max(4, icon.spaceBefore - 3))
            after = min(26, max(0, icon.spaceAfter - 3))
        case .symbol:
            // Status items touch each other, so use the empty margin inside this one.
            before = 7
            after = 7
            hidden = hidden.insetBy(dx: 7, dy: 0)
        case .capsule:
            hidden = hidden.insetBy(dx: -3, dy: -2)
            before = 12
            after = 12
        }
        var window = CGRect(x: hidden.minX - before, y: hidden.minY, width: before + hidden.width + after, height: hidden.height)
        // Best of all is one unbroken stretch of empty bar, as wide as the spot, from before all the items.
        var stretch: CGRect?
        if icon.form == .pill, let start = icon.itemsStart {
            let source = CGRect(x: start - 4 - hidden.width, y: hidden.minY, width: hidden.width, height: hidden.height)
            if source.maxX <= hidden.minX, source.minX > (NSScreen.screens.first { $0.frame.minX...$0.frame.maxX ~= hidden.midX }?.frame.minX ?? 0) + 200 {
                stretch = source
                window = window.union(source)
            }
        }
        let spotX = hidden.minX - window.minX
        func cocoa(_ r: CGRect) -> NSRect { NSRect(x: r.minX, y: primary.frame.height - r.maxY, width: r.width, height: r.height) }
        blocker.setFrame(cocoa(hidden), display: true)
        setFrame(cocoa(window), display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        contentView?.subviews.forEach { $0.removeFromSuperview() }
        let size = window.size
        let spot = CGRect(x: spotX, y: 0, width: hidden.width, height: size.height)
        if let wide = redrawAll(size) { root.addSublayer(wide) }

        guard icon.form == .capsule else {
            if let copy = tiles(of: CGRect(x: spotX - before, y: 0, width: before, height: size.height), over: spot, rightward: true) {
                // Copy the bar from the left, and fade into a copy from the right near the end so both edges meet it.
                if after >= 3, let end = tiles(of: CGRect(x: spot.maxX, y: 0, width: after, height: size.height), over: spot, rightward: false) {
                    root.addSublayer(end)
                    let fade = CAGradientLayer()
                    fade.frame = copy.bounds
                    fade.startPoint = CGPoint(x: 0, y: 0.5)
                    fade.endPoint = CGPoint(x: 1, y: 0.5)
                    fade.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
                    fade.locations = [0, 0.5, 1]
                    copy.mask = fade
                }
                root.addSublayer(copy)
                if let stretch, let whole = moved(CGRect(x: stretch.minX - window.minX, y: 0, width: stretch.width, height: size.height), to: spot) {
                    root.addSublayer(whole)
                }
            } else {
                blur(spot)
            }
            return
        }

        // Around the camera there is always a black capsule. Put back the bar on both sides of it, and redraw the
        // capsule at the size of the camera area. If that area is unknown, blank the capsule and keep its size.
        let drawn = CGRect(x: before + 3, y: 2, width: icon.frame.width, height: icon.frame.height)
        var core = drawn
        if let camera, camera.width < icon.frame.width, icon.frame.minX <= camera.minX, icon.frame.maxX >= camera.maxX {
            core.origin.x = camera.minX - window.minX
            core.size.width = camera.width
            let left = CGRect(x: before, y: 0, width: core.midX - before, height: size.height)
            let right = CGRect(x: core.midX, y: 0, width: spot.maxX - core.midX, height: size.height)
            for copy in [tiles(of: CGRect(x: 0, y: 0, width: before, height: size.height), over: left, rightward: true),
                         tiles(of: CGRect(x: spot.maxX, y: 0, width: after, height: size.height), over: right, rightward: false)] {
                if let copy { root.addSublayer(copy) } else { core = drawn }
            }
        }
        let capsule = CALayer()
        capsule.frame = core
        capsule.backgroundColor = CGColor(gray: 0, alpha: 1)
        capsule.cornerRadius = min(core.width, core.height) / 2
        root.addSublayer(capsule)
    }

    /// Fills `spot` with copies of `patch`, which touches it on the left (`rightward`) or on the right.
    private func tiles(of patch: CGRect, over spot: CGRect, rightward: Bool) -> CALayer? {
        guard let sample = Self.backdrop(CGRect(x: rightward ? 0 : patch.width, y: 0, width: patch.width, height: patch.height)) else { return nil }
        // Two patches side by side, the second a mirror image: a replicator's transform is about its own center.
        let pair = CAReplicatorLayer()
        pair.frame = CGRect(x: rightward ? patch.minX : patch.minX - patch.width, y: 0, width: 2 * patch.width, height: patch.height)
        pair.instanceCount = 2
        pair.instanceTransform = CATransform3DMakeScale(-1, 1, 1)
        pair.addSublayer(sample)

        let area = spot.union(patch)
        let row = CAReplicatorLayer()
        row.frame = CGRect(origin: .zero, size: area.size)
        row.instanceCount = Int((area.width / pair.frame.width).rounded(.up))
        row.instanceTransform = CATransform3DMakeTranslation((rightward ? 1 : -1) * pair.frame.width, 0, 0)
        pair.frame.origin.x -= area.minX
        row.addSublayer(pair)

        let clip = CALayer()
        clip.frame = area
        clip.masksToBounds = true
        clip.addSublayer(row)
        return clip
    }

    /// When only the icon changes, the window server redraws just that area. The patches being copied are then not part
    /// of the drawing, and the copies show what is under them instead: the icon. Blurring needs the surroundings, so a
    /// blurred layer in the same group, too faint to see, makes every redraw take in the whole window.
    ///
    /// This only shows on the live display. Screenshots redraw everything, so test it with a screen recording.
    private func redrawAll(_ size: CGSize) -> CALayer? {
        guard let layer = Self.backdrop(CGRect(origin: .zero, size: size)),
              let type = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let make = NSSelectorFromString("filterWithType:")
        guard type.responds(to: make), let blur = type.perform(make, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return nil }
        blur.setValue(max(25, size.width / 2), forKey: "inputRadius")
        layer.filters = [blur]
        layer.opacity = 0.004
        return layer
    }

    /// Shows what is behind `source` over `spot`, fading out at both ends into the copies of the bar right beside it.
    private func moved(_ source: CGRect, to spot: CGRect) -> CALayer? {
        guard let sample = Self.backdrop(source) else { return nil }
        // The first instance draws the source over itself. It has to be inside the mask for the second one to work.
        let all = CGRect(x: 0, y: 0, width: spot.maxX, height: spot.height)
        let pair = CAReplicatorLayer()
        pair.frame = all
        pair.instanceCount = 2
        pair.instanceTransform = CATransform3DMakeTranslation(spot.minX - source.minX, 0, 0)
        pair.addSublayer(sample)
        let fade = CAGradientLayer()
        fade.frame = all
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [1, 1, 0, 0, 1, 1, 0].map { CGColor(gray: 0, alpha: $0) }
        fade.locations = [0, source.maxX, source.maxX, spot.minX, spot.minX + 8, spot.maxX - 8, spot.maxX].map { NSNumber(value: $0 / all.width) }
        pair.mask = fade
        return pair
    }

    /// For a later macOS without the layer below: blur the spot instead. Less tidy, but still hidden.
    private func blur(_ spot: CGRect) {
        let view = NSVisualEffectView(frame: spot)
        view.material = .menu
        view.blendingMode = .behindWindow
        view.state = .active
        contentView?.addSubview(view)
    }

    /// The layer behind NSVisualEffectView's behind-window blending, without its blur and tint. It is not public
    /// API, so everything is checked before use.
    private static func backdrop(_ frame: CGRect) -> CALayer? {
        guard let type = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return nil }
        let names = ["windowServerAware", "groupName", "scale"]
        guard names.allSatisfy({ class_getProperty(type, $0) != nil }) else { return nil }
        let layer = type.init()
        layer.frame = frame
        layer.setValue(true, forKey: "windowServerAware")
        layer.setValue("NSCGSWindowBehindWindowCaptureBackdropGroup", forKey: "groupName")
        layer.setValue(1, forKey: "scale")
        return layer
    }
}
