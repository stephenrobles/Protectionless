import AppKit

/// A window that makes the icon's spot look like empty menu bar.
///
/// The menu bar is see-through, so no fixed colour matches every wallpaper. Instead, the window server takes a patch
/// of the real bar beside the icon and repeats it across, every other copy mirrored so the edges meet. The app never
/// receives those pixels, so this needs no Screen Recording access.
final class CoverWindow: NSWindow {
    private var icon: IconFinder.Icon?
    private var camera: CGRect?

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        setAccessibilityElement(false)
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
            rebuild(icon, camera: camera)
        }
        if !isVisible { orderFrontRegardless() }
    }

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
        let window = CGRect(x: hidden.minX - before, y: hidden.minY, width: before + hidden.width + after, height: hidden.height)
        setFrame(NSRect(x: window.minX, y: primary.frame.height - window.maxY, width: window.width, height: window.height), display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        contentView?.subviews.forEach { $0.removeFromSuperview() }
        let size = window.size
        let spot = CGRect(x: before, y: 0, width: hidden.width, height: size.height)

        guard icon.form == .capsule else {
            if let copy = tiles(of: CGRect(x: 0, y: 0, width: before, height: size.height), over: spot, rightward: true) {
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
