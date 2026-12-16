// Renders the Protectionless app icon: a shield drawn only as a dashed outline.
//
// Usage: swift Tools/make-icon.swift <output-dir>
// Writes icon_<size>.png for 16…1024 into <output-dir>.
import AppKit

let canvas: CGFloat = 1024
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// macOS-style continuous-corner tile (superellipse) inside the standard 824pt icon grid.
func squircle(in rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    for i in 0...720 {
        let t = CGFloat(i) / 720 * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = rect.midX + a * copysign(pow(abs(c), 2 / n), c)
        let y = rect.midY + b * copysign(pow(abs(s), 2 / n), s)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
}

/// A heater shield: flat top with a small peak, sides curving to a point.
func shield(center c: CGPoint, width w: CGFloat, height h: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let top = c.y + h / 2, bottom = c.y - h / 2, l = c.x - w / 2, r = c.x + w / 2
    p.move(to: CGPoint(x: c.x, y: top))
    p.addCurve(to: CGPoint(x: r, y: top - h * 0.14), control1: CGPoint(x: c.x + w * 0.16, y: top - h * 0.09), control2: CGPoint(x: c.x + w * 0.34, y: top - h * 0.13))
    p.addLine(to: CGPoint(x: r, y: c.y + h * 0.02))
    p.addCurve(to: CGPoint(x: c.x, y: bottom), control1: CGPoint(x: r, y: c.y - h * 0.25), control2: CGPoint(x: c.x + w * 0.24, y: bottom + h * 0.09))
    p.addCurve(to: CGPoint(x: l, y: c.y + h * 0.02), control1: CGPoint(x: c.x - w * 0.24, y: bottom + h * 0.09), control2: CGPoint(x: l, y: c.y - h * 0.25))
    p.addLine(to: CGPoint(x: l, y: top - h * 0.14))
    p.addCurve(to: CGPoint(x: c.x, y: top), control1: CGPoint(x: c.x - w * 0.34, y: top - h * 0.13), control2: CGPoint(x: c.x - w * 0.16, y: top - h * 0.09))
    p.closeSubpath()
    return p
}

/// Length of a path, so a whole number of dashes fits around it.
func length(of path: CGPath) -> CGFloat {
    var total: CGFloat = 0, last = CGPoint.zero, start = CGPoint.zero
    path.applyWithBlock { e in
        let p = e.pointee.points
        func add(_ q: CGPoint) { total += hypot(q.x - last.x, q.y - last.y); last = q }
        switch e.pointee.type {
        case .moveToPoint: last = p[0]; start = p[0]
        case .addLineToPoint: add(p[0])
        case .addCurveToPoint:
            let a = last
            for i in 1...60 {
                let t = CGFloat(i) / 60, u = 1 - t
                add(CGPoint(x: u*u*u*a.x + 3*u*u*t*p[0].x + 3*u*t*t*p[1].x + t*t*t*p[2].x,
                            y: u*u*u*a.y + 3*u*u*t*p[0].y + 3*u*t*t*p[1].y + t*t*t*p[2].y))
            }
        case .closeSubpath: add(start)
        default: break
        }
    }
    return total
}

func draw(in ctx: CGContext, size: Int) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = squircle(in: tile)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(tilePath)
    ctx.setFillColor(color(0x0B5F66))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0x23B5A3), color(0x0E7C83), color(0x0A4A5C)], [0, 0.55, 1]),
                           start: CGPoint(x: 512, y: tile.maxY), end: CGPoint(x: 512, y: tile.minY), options: [])
    ctx.restoreGState()

    // The shield that isn't there: only its outline, and only in dashes. Fewer, thicker ones at small sizes.
    let small = size <= 32
    let path = shield(center: CGPoint(x: 512, y: 506), width: 420, height: 500)
    let count: CGFloat = small ? 8 : 14
    let period = length(of: path) / count
    let width: CGFloat = small ? 60 : 38
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0x06303A, 0.45))
    ctx.setStrokeColor(color(0xFFFFFF))
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let on = period * 0.64 - width // round caps add one width to each dash
    // A gap, not a dash, sits on the peak and on the point, where a dash would bend.
    ctx.setLineDash(phase: (period + on) / 2, lengths: [on, period - on])
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let ctx = context.cgContext
    ctx.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    ctx.interpolationQuality = .high
    draw(in: ctx, size: size)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    try render(size: size).write(to: output.appendingPathComponent("icon_\(size).png"))
}
print("Wrote icons to \(output.path)")
