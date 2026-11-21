// Draws the TapoTune app icon (original artwork, no SF Symbols: their licence forbids app icons).
// Black framed tile with a violet gradient, a vinyl record and a glowing light bulb.
// Usage: swift Tools/make_icon.swift <AppIcon.appiconset dir>
import AppKit

let canvas: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.displayP3)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations)!
}

func roundedRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// MARK: - Tile

func drawTile(_ ctx: CGContext) -> CGPath {
    // macOS icon grid: 824 pt tile centred on 1024, soft drop shadow.
    let outer = CGRect(x: 100, y: 100, width: 824, height: 824)
    let outerPath = roundedRect(outer, 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0, 0, 0, 0.45))
    ctx.addPath(outerPath); ctx.setFillColor(color(0.035, 0.035, 0.045)); ctx.fillPath()
    ctx.restoreGState()

    // Satin sheen on the black frame.
    ctx.saveGState()
    ctx.addPath(outerPath); ctx.clip()
    ctx.drawLinearGradient(gradient([color(1, 1, 1, 0.10), color(1, 1, 1, 0)], [0, 1]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 700), options: [])
    ctx.restoreGState()

    // Inner screen: deep indigo at the top fading to light lilac at the bottom.
    let inner = outer.insetBy(dx: 58, dy: 58)
    let innerPath = roundedRect(inner, 132)
    ctx.saveGState()
    ctx.addPath(innerPath); ctx.clip()
    ctx.drawLinearGradient(gradient([color(0.20, 0.11, 0.52), color(0.42, 0.22, 0.78),
                                     color(0.70, 0.42, 0.90), color(0.90, 0.70, 0.98)],
                                    [0, 0.45, 0.8, 1]),
                           start: CGPoint(x: 512, y: inner.maxY), end: CGPoint(x: 512, y: inner.minY), options: [])
    // Inner vignette so the screen looks recessed into the frame.
    ctx.drawRadialGradient(gradient([color(0, 0, 0, 0), color(0.05, 0, 0.15, 0.35)], [0.6, 1]),
                           startCenter: CGPoint(x: 512, y: 470), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 470), endRadius: 520, options: [])
    ctx.restoreGState()
    // Thin bevel line between frame and screen.
    ctx.addPath(innerPath); ctx.setStrokeColor(color(1, 1, 1, 0.12)); ctx.setLineWidth(3); ctx.strokePath()
    return innerPath
}

// MARK: - Vinyl record

func drawVinyl(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat) {
    let disc = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 36, color: color(0.05, 0, 0.15, 0.6))
    ctx.addPath(disc); ctx.setFillColor(color(0.06, 0.05, 0.08)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(disc); ctx.clip()
    // Grooves.
    ctx.setLineWidth(2)
    var rr = r - 14
    while rr > r * 0.40 {
        ctx.setStrokeColor(color(1, 1, 1, rr.truncatingRemainder(dividingBy: 24) < 12 ? 0.07 : 0.035))
        ctx.strokeEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr))
        rr -= 9
    }
    // Two light reflections across the disc (opposite wedges), like a real record.
    for angle in [CGFloat.pi * 0.25, CGFloat.pi * 1.25] {
        let wedge = CGMutablePath()
        wedge.move(to: c)
        wedge.addArc(center: c, radius: r, startAngle: angle - 0.28, endAngle: angle + 0.28, clockwise: false)
        wedge.closeSubpath()
        ctx.saveGState()
        ctx.addPath(wedge); ctx.clip()
        let dir = CGPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r)
        ctx.drawLinearGradient(gradient([color(1, 1, 1, 0), color(0.85, 0.75, 1, 0.22)], [0, 1]),
                               start: c, end: dir, options: [])
        ctx.restoreGState()
    }
    ctx.restoreGState()
    // Rim highlight.
    ctx.addPath(disc); ctx.setStrokeColor(color(1, 1, 1, 0.14)); ctx.setLineWidth(3); ctx.strokePath()

    // Label: warm gradient, with a small spindle hole.
    let lr = r * 0.34
    let label = CGPath(ellipseIn: CGRect(x: c.x - lr, y: c.y - lr, width: 2 * lr, height: 2 * lr), transform: nil)
    ctx.saveGState()
    ctx.addPath(label); ctx.clip()
    ctx.drawLinearGradient(gradient([color(1.0, 0.45, 0.55), color(0.98, 0.62, 0.30)], [0, 1]),
                           start: CGPoint(x: c.x - lr, y: c.y + lr), end: CGPoint(x: c.x + lr, y: c.y - lr), options: [])
    ctx.setStrokeColor(color(1, 1, 1, 0.35)); ctx.setLineWidth(2)
    ctx.strokeEllipse(in: CGRect(x: c.x - lr * 0.72, y: c.y - lr * 0.72, width: lr * 1.44, height: lr * 1.44))
    ctx.restoreGState()
    let hole: CGFloat = r * 0.045
    ctx.setFillColor(color(0.06, 0.05, 0.08))
    ctx.fillEllipse(in: CGRect(x: c.x - hole, y: c.y - hole, width: 2 * hole, height: 2 * hole))
}

// MARK: - Light bulb

func drawBulb(_ ctx: CGContext, center: CGPoint, scale s: CGFloat) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.scaleBy(x: s, y: s)
    // Local coordinates: glass centre at (0, 0), radius 200, base below.

    // Warm halo.
    ctx.drawRadialGradient(gradient([color(1, 0.92, 0.65, 0.85), color(1, 0.75, 0.45, 0)], [0, 1]),
                           startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 400, options: [])

    let r: CGFloat = 200
    let a0 = -CGFloat.pi / 2 - 0.62, a1 = -CGFloat.pi / 2 + 0.62
    let neckY: CGFloat = -220, neckHalf: CGFloat = 92
    let glass = CGMutablePath()
    glass.addArc(center: .zero, radius: r, startAngle: a1, endAngle: a0, clockwise: false)
    let left = CGPoint(x: r * cos(a0), y: r * sin(a0))
    glass.addCurve(to: CGPoint(x: -neckHalf, y: neckY),
                   control1: CGPoint(x: left.x + 18, y: left.y - 50),
                   control2: CGPoint(x: -neckHalf, y: neckY + 40))
    glass.addLine(to: CGPoint(x: neckHalf, y: neckY))
    let right = CGPoint(x: r * cos(a1), y: r * sin(a1))
    glass.addCurve(to: right,
                   control1: CGPoint(x: neckHalf, y: neckY + 40),
                   control2: CGPoint(x: right.x - 18, y: right.y - 50))
    glass.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 50, color: color(1, 0.88, 0.55, 1))
    ctx.addPath(glass); ctx.setFillColor(color(1, 0.98, 0.90)); ctx.fillPath()
    ctx.restoreGState()

    // Volume: warmer towards the edge, bright spot top-left.
    ctx.saveGState()
    ctx.addPath(glass); ctx.clip()
    ctx.drawRadialGradient(gradient([color(1, 1, 1, 0), color(1, 0.72, 0.42, 0.5)], [0.3, 1]),
                           startCenter: CGPoint(x: -40, y: 50), startRadius: 20,
                           endCenter: .zero, endRadius: 270, options: [])
    ctx.drawRadialGradient(gradient([color(1, 1, 1, 0.95), color(1, 1, 1, 0)], [0, 1]),
                           startCenter: CGPoint(x: -80, y: 90), startRadius: 0,
                           endCenter: CGPoint(x: -80, y: 90), endRadius: 70, options: [])
    ctx.restoreGState()

    // Filament: a simple glowing loop.
    let fil = CGMutablePath()
    fil.move(to: CGPoint(x: -40, y: -170))
    fil.addLine(to: CGPoint(x: -40, y: -40))
    fil.addCurve(to: CGPoint(x: 40, y: -40), control1: CGPoint(x: -40, y: 40), control2: CGPoint(x: 40, y: 40))
    fil.addLine(to: CGPoint(x: 40, y: -170))
    ctx.addPath(fil)
    ctx.setStrokeColor(color(0.98, 0.55, 0.20, 0.9)); ctx.setLineWidth(10); ctx.setLineCap(.round)
    ctx.strokePath()

    // Screw base.
    let bandFill = [color(0.94, 0.94, 0.97), color(0.78, 0.78, 0.85), color(0.94, 0.94, 0.97)]
    for (i, y) in [CGFloat(-262), -304, -346].enumerated() {
        let w: CGFloat = 184 - CGFloat(i) * 14
        ctx.addPath(roundedRect(CGRect(x: -w / 2, y: y, width: w, height: 38), 19))
        ctx.setFillColor(bandFill[i]); ctx.fillPath()
    }
    ctx.addPath(roundedRect(CGRect(x: -52, y: -382, width: 104, height: 40), 20))
    ctx.setFillColor(color(0.50, 0.48, 0.58)); ctx.fillPath()
    ctx.restoreGState()
}

func drawIcon(in ctx: CGContext) {
    let screen = drawTile(ctx)
    ctx.saveGState()
    ctx.addPath(screen); ctx.clip()            // keep the artwork inside the screen
    drawVinyl(ctx, center: CGPoint(x: 445, y: 560), radius: 250)
    drawBulb(ctx, center: CGPoint(x: 640, y: 470), scale: 0.62)
    ctx.restoreGState()
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    drawIcon(in: ctx)
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var images: [[String: String]] = []
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = pt * scale
        let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
        try render(size: px).write(to: out.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(scale)x", "filename": name])
    }
}
let json: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    .write(to: out.appendingPathComponent("Contents.json"))
print("icone scritte in \(out.path)")
