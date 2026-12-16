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
        setAccessibilityElement(false)
        ignoresMouseEvents = true
        blocker.isOpaque = false
        blocker.backgroundColor = .clear
        blocker.ignoresMouseEvents = false // Set outright, this also catches clicks where a window is clear.
        blocker.hasShadow = false
        blocker.isReleasedWhenClosed = false
        blocker.animationBehavior = .none
        blocker.hidesOnDeactivate = false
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
        let camera = icon.form == .camera ? Self.cameraArea(near: icon.frame) : nil
        // Start over if the icon moves between the camera and the menu bar, as when a display is connected.
        if let old = self.icon, (old.form == .camera) != (icon.form == .camera) { remove() }
        if icon != self.icon || camera != self.camera {
            self.icon = icon
            self.camera = camera
            level = icon.form == .camera ? NSWindow.Level(Int(CGWindowLevelForKey(.maximumWindow)))
                : NSWindow.Level(max(icon.level + 1, Int(CGWindowLevelForKey(.assistiveTechHighWindow))))
            blocker.level = level
            // Mission Control puts the menu bar items away, so the cover has to go with them. The camera area stays.
            let inMissionControl: NSWindow.CollectionBehavior = icon.form == .camera ? .stationary : .transient
            collectionBehavior = [.canJoinAllSpaces, inMissionControl, .ignoresCycle, .fullScreenAuxiliary]
            blocker.collectionBehavior = collectionBehavior
            rebuild(icon, camera: camera)
        }
        if !isVisible {
            orderFrontRegardless()
            blocker.orderFrontRegardless()
            if icon.form == .camera { TopLayer.raise([self, blocker]) }
        }
    }

    func remove() {
        if icon?.form == .camera { TopLayer.lower([self, blocker]) }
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
        guard let root = contentView?.layer else { return }
        if icon.form == .camera { return rebuildAtCamera(icon, camera: camera) }
        // What to hide, and how much of the bar on each side of it to copy.
        var hidden = icon.frame.insetBy(dx: -1, dy: -1)
        var before = min(26, max(4, icon.spaceBefore - 3)), after = min(26, max(0, icon.spaceAfter - 3))
        if icon.form == .symbol {
            // Status items touch each other, so use the empty margin inside this one.
            (before, after) = (7, 7)
            hidden = icon.frame.insetBy(dx: 7, dy: 0)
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
        place(window, blocking: hidden)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        clear()
        let size = window.size
        let spot = CGRect(x: spotX, y: 0, width: hidden.width, height: size.height)
        if let wide = redrawAll(size) { root.addSublayer(wide) }

        guard let copy = tiles(of: CGRect(x: spotX - before, y: 0, width: before, height: size.height), over: spot, rightward: true) else {
            blur(spot)
            return
        }
        // Copy the bar from the left, and fade into a copy from the right near the end so both edges meet it.
        if after >= 3, let end = tiles(of: CGRect(x: spot.maxX, y: 0, width: after, height: size.height), over: spot, rightward: false) {
            root.addSublayer(end)
            copy.mask = Self.gradient(copy.bounds, alphas: [1, 1, 0], at: [0, copy.bounds.midX, copy.bounds.maxX])
        }
        root.addSublayer(copy)
        if let stretch, let whole = moved(CGRect(x: stretch.minX - window.minX, y: 0, width: stretch.width, height: size.height), to: spot) {
            root.addSublayer(whole)
        }
    }

    /// Around the camera the display always shows a black capsule, about 6 points wider than the camera area on each
    /// side. With the icon alone, the capsule grows to fit it: put the bar back at both ends and redraw the capsule at
    /// rest. With something else in the capsule, the icon is a bubble beside it: put the bar back there.
    private func rebuildAtCamera(_ icon: IconFinder.Icon, camera: CGRect?) {
        guard let root = contentView?.layer else { return }
        let hidden = icon.frame.insetBy(dx: -3, dy: -3) // The capsule and bubble have a faint 2-point rim.
        let isCapsule = camera.map { icon.frame.minX < $0.midX && icon.frame.maxX > $0.midX } ?? (icon.frame.width > 1.5 * icon.frame.height)
        let rest = camera.map { CGRect(x: $0.minX - 6, y: icon.frame.minY, width: $0.width + 12, height: icon.frame.height) }

        var spots = [hidden]
        var capsule: CGRect?
        if isCapsule {
            if let rest, rest.width < icon.frame.width {
                spots = [CGRect(x: hidden.minX, y: hidden.minY, width: rest.midX - hidden.minX, height: hidden.height),
                         CGRect(x: rest.midX, y: hidden.minY, width: hidden.maxX - rest.midX, height: hidden.height)]
                capsule = rest
            } else {
                spots = []
                capsule = icon.frame // The camera's size is unknown: keep the capsule and only blank it.
            }
        }

        // Copy bar from clear of everything around the camera, on the right if there is room before the menu bar items.
        let width = spots.map(\.width).max() ?? 0
        let taken = (icon.neighbours + [hidden] + (rest.map { [$0] } ?? [])).reduce(hidden) { $0.union($1) }
        // Beside a capsule, skip the width of a bubble as well, in case there is one that wasn't reported.
        let skip = isCapsule ? icon.frame.height + 14 : 4
        let onRight = CGRect(x: taken.maxX + skip, y: hidden.minY, width: width, height: hidden.height)
        let source = onRight.maxX + 2 <= icon.itemsAfter ? onRight : onRight.offsetBy(dx: taken.minX - 4 - onRight.maxX, dy: 0)

        // A strip right beside each spot, for the edges, where nothing else is in the way.
        let strip: CGFloat = isCapsule ? 4 : 10
        func isFree(_ r: CGRect) -> Bool { r.maxX <= icon.itemsAfter && !(icon.neighbours + (rest.map { [$0] } ?? [])).contains { $0.insetBy(dx: -3, dy: 0).intersects(r) } }
        let edges = spots.enumerated().map { index, spot -> (strip: CGRect, rightward: Bool)? in
            let left = CGRect(x: spot.minX - strip, y: spot.minY, width: strip, height: spot.height)
            let right = CGRect(x: spot.maxX, y: spot.minY, width: strip, height: spot.height)
            if isCapsule { return index == 0 ? (isFree(left) ? (left, true) : nil) : (isFree(right) ? (right, false) : nil) }
            return isFree(right) ? (right, false) : isFree(left) ? (left, true) : nil
        }

        let window = (spots + edges.compactMap { $0?.strip } + (spots.isEmpty ? [] : [source])).reduce(hidden) { $0.union($1) }
        place(window, blocking: hidden)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        clear()
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -window.minX, dy: -window.minY) }
        if let wide = redrawAll(window.size) { root.addSublayer(wide) }
        for (spot, edge) in zip(spots, edges) {
            if let edge, let copy = tiles(of: local(edge.strip), over: local(spot), rightward: edge.rightward) { root.addSublayer(copy) }
            let from = CGRect(x: source.minX, y: source.minY, width: spot.width, height: spot.height)
            if let copy = moved(local(from), to: local(spot), fading: edge != nil) {
                root.addSublayer(copy)
            } else if edge == nil {
                blur(local(spot))
            }
        }
        if let capsule {
            let layer = CALayer()
            layer.frame = local(capsule)
            layer.backgroundColor = CGColor(gray: 0, alpha: 1)
            layer.cornerRadius = layer.frame.height / 2
            root.addSublayer(layer)
        }
    }

    // MARK: - Pieces

    private func clear() {
        contentView?.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        contentView?.subviews.forEach { $0.removeFromSuperview() }
    }

    /// Both rectangles are in global coordinates with a top-left origin.
    private func place(_ window: CGRect, blocking hidden: CGRect) {
        guard let primary = NSScreen.screens.first else { return }
        func cocoa(_ r: CGRect) -> NSRect { NSRect(x: r.minX, y: primary.frame.height - r.maxY, width: r.width, height: r.height) }
        blocker.setFrame(cocoa(hidden), display: true)
        setFrame(cocoa(window), display: false)
    }

    private static func gradient(_ frame: CGRect, alphas: [CGFloat], at positions: [CGFloat]) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.frame = frame
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.colors = alphas.map { CGColor(gray: 0, alpha: $0) }
        layer.locations = positions.map { NSNumber(value: ($0 - frame.minX) / frame.width) }
        return layer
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

    /// Shows what is behind `source` over `spot`. With `fading`, both ends fade out over what is drawn below.
    private func moved(_ source: CGRect, to spot: CGRect, fading: Bool = true) -> CALayer? {
        guard let sample = Self.backdrop(source) else { return nil }
        // The first instance draws the source over itself. It has to be inside the mask for the second one to work.
        let all = CGRect(x: 0, y: 0, width: max(source.maxX, spot.maxX), height: spot.height)
        let pair = CAReplicatorLayer()
        pair.frame = all
        pair.instanceCount = 2
        pair.instanceTransform = CATransform3DMakeTranslation(spot.minX - source.minX, 0, 0)
        pair.addSublayer(sample)
        let edge: CGFloat = fading ? min(8, spot.width / 3) : 0
        let spotStops: [(CGFloat, CGFloat)] = [(0, spot.minX), (1, spot.minX + edge), (1, spot.maxX - edge), (0, spot.maxX)]
        let sourceStops: [(CGFloat, CGFloat)] = [(0, source.minX), (1, source.minX), (1, source.maxX), (0, source.maxX)]
        let stops = source.minX < spot.minX ? sourceStops + spotStops : spotStops + sourceStops
        pair.mask = Self.gradient(all, alphas: stops.map(\.0), at: stops.map(\.1))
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
