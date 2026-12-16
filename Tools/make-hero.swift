// Draws the beard.fm hero: the same menu bar before and after, over the app's window.
//
// Usage: swift Tools/make-hero.swift Design/window.png <out.jpg>
// (window.png is `screencapture -o -l<window id>` of the app while it is hiding the icon.)
import AppKit

let args = CommandLine.arguments
let W: CGFloat = 1600, H: CGFloat = 1000
let window = NSImage(contentsOfFile: args[1])!
func c(_ h: UInt32, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGradient(colors: [c(0x23B5A3), c(0x0E7C83), c(0x0A4A5C)])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

func shadow(_ blur: CGFloat, _ y: CGFloat) { let s = NSShadow(); s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: -y); s.shadowColor = c(0x032028, 0.5); s.set() }
func symbol(_ name: String, at p: NSPoint, size: CGFloat) {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium).applying(.init(paletteColors: [.white]))
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    image.draw(in: NSRect(x: p.x - image.size.width / 2, y: p.y - image.size.height / 2, width: image.size.width, height: image.size.height))
}
func bar(_ title: String, y: CGFloat, showsIcon: Bool) {
    let r = NSRect(x: 150, y: y, width: 1300, height: 96)
    (title as NSString).draw(at: NSPoint(x: r.minX + 4, y: r.maxY + 12), withAttributes: [.font: NSFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: NSColor.white.withAlphaComponent(0.85)])
    let path = NSBezierPath(roundedRect: r, xRadius: 26, yRadius: 26)
    NSGraphicsContext.saveGraphicsState(); shadow(34, 14); c(0x2A2350).setFill(); path.fill(); NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [c(0x1D1B3A), c(0x3B2F6B), c(0x7A4B7E)])!.draw(in: path, angle: 0)
    let clock = "Tue Dec 15  9:41 AM" as NSString
    let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 38, weight: .medium), .foregroundColor: NSColor.white]
    let width = clock.size(withAttributes: font).width
    clock.draw(at: NSPoint(x: r.maxX - width - 36, y: r.midY - 23), withAttributes: font)
    var x = r.maxX - width - 100
    for name in ["switch.2", "magnifyingglass", "battery.75percent", "wifi"] { symbol(name, at: NSPoint(x: x, y: r.midY), size: 36); x -= 98 }
    if showsIcon {
        symbol("square.stack.3d.up.fill", at: NSPoint(x: x - 6, y: r.midY), size: 40)
        c(0xFFD35C).setStroke(); let ring = NSBezierPath(ovalIn: NSRect(x: x - 50, y: r.midY - 44, width: 88, height: 88)); ring.lineWidth = 6; ring.stroke()
    }
}
bar("Before", y: 806, showsIcon: true)
bar("After", y: 626, showsIcon: false)
let w: CGFloat = 820, h = w * window.size.height / window.size.width
NSGraphicsContext.saveGraphicsState(); shadow(50, 20)
window.draw(in: NSRect(x: (W - w) / 2, y: 572 - h, width: w, height: h))
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88])!.write(to: URL(fileURLWithPath: args[2]))
