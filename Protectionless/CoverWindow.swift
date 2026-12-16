import AppKit

/// A window that makes one menu bar item look like empty menu bar.
///
/// The menu bar is see-through, so no fixed colour matches every wallpaper. Instead, the window server samples a
/// thin sliver of the real bar on each side of the item and repeats it across, fading from one to the other. The
/// app never receives those pixels, so this needs no Screen Recording access.
final class CoverWindow: NSWindow {
    /// How far the cover reaches past the item, so its outline is hidden too.
    private static let bleed: CGFloat = 1
    /// Width of each sampled sliver, and how far outside the cover it sits.
    private static let sliver: CGFloat = 2
    private static let gap: CGFloat = 1
    private static let margin = bleed + gap + sliver

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = NSWindow.Level(Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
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

    /// Covers `item`, given in global coordinates with a top-left origin.
    func cover(_ item: CGRect) {
        guard let primary = NSScreen.screens.first else { return }
        let target = NSRect(x: item.minX, y: primary.frame.height - item.maxY, width: item.width, height: item.height)
            .insetBy(dx: -Self.margin, dy: -Self.bleed)
        if frame != target {
            setFrame(target, display: false)
            rebuild(size: target.size)
        }
        if !isVisible { orderFrontRegardless() }
    }

    private func rebuild(size: CGSize) {
        guard let root = contentView?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        contentView?.subviews.forEach { $0.removeFromSuperview() }
        if let left = spread(from: 0, direction: 1, fades: false, size: size),
           let right = spread(from: size.width - Self.sliver, direction: -1, fades: true, size: size) {
            root.addSublayer(left)
            root.addSublayer(right)
        } else {
            // A later macOS without the layer below: blur the spot instead. Less tidy, but still hidden.
            let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: size).insetBy(dx: Self.margin - Self.bleed, dy: 0))
            blur.material = .menu
            blur.blendingMode = .behindWindow
            blur.state = .active
            contentView?.addSubview(blur)
        }
        CATransaction.commit()
    }

    /// Repeats the sliver at `x` across the window. With `fades`, copies get fainter the further they go.
    private func spread(from x: CGFloat, direction: CGFloat, fades: Bool, size: CGSize) -> CALayer? {
        guard let sample = Self.backdrop(CGRect(x: x, y: 0, width: Self.sliver, height: size.height)) else { return nil }
        let copies = Int((size.width / Self.sliver).rounded(.down))
        let layer = CAReplicatorLayer()
        layer.frame = CGRect(origin: .zero, size: size)
        layer.masksToBounds = true
        layer.instanceCount = copies
        layer.instanceTransform = CATransform3DMakeTranslation(direction * Self.sliver, 0, 0)
        if fades { layer.instanceAlphaOffset = -1 / Float(copies) }
        layer.addSublayer(sample)
        return layer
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
