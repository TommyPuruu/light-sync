// Draws the TapoTune app icon (original artwork, no SF Symbols: their licence forbids app icons).
// Usage: swift Tools/make_icon.swift <AppIcon.appiconset dir>
import AppKit

let canvas: CGFloat = 1024

func drawIcon(in ctx: CGContext) {
    let cs = CGColorSpace(name: CGColorSpace.displayP3)!
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: cs, components: [r, g, b, a])!
    }

    // macOS icon grid: 824 pt rounded square centred on a 1024 canvas, with a soft drop shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.35))
    ctx.addPath(tilePath); ctx.setFillColor(color(0.1, 0.05, 0.2)); ctx.fillPath()
    ctx.restoreGState()

    // Background: night-club gradient (indigo → magenta → orange), like album art light.
    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [
        color(0.16, 0.10, 0.45), color(0.62, 0.13, 0.62), color(0.98, 0.42, 0.25),
    ] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 180, y: 924), end: CGPoint(x: 860, y: 100), options: [])

    // Warm glow behind the bulb.
    let glow = CGGradient(colorsSpace: cs, colors: [color(1, 0.93, 0.7, 0.75), color(1, 0.8, 0.5, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 590), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 590), endRadius: 360, options: [])

    // Subtle top highlight on the tile.
    let sheen = CGGradient(colorsSpace: cs, colors: [color(1, 1, 1, 0.16), color(1, 1, 1, 0)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
    ctx.restoreGState()

    // Bulb glass: a circle flowing into a tapered neck.
    let bulb = CGMutablePath()
    let c = CGPoint(x: 512, y: 600), r: CGFloat = 200
    let neckTop: CGFloat = 430, neckHalf: CGFloat = 92
    let startAngle = -CGFloat.pi / 2 - 0.62, endAngle = -CGFloat.pi / 2 + 0.62
    bulb.addArc(center: c, radius: r, startAngle: endAngle, endAngle: startAngle, clockwise: false)
    let leftJoin = CGPoint(x: c.x + r * cos(startAngle), y: c.y + r * sin(startAngle))
    bulb.addCurve(to: CGPoint(x: 512 - neckHalf, y: neckTop - 50),
                  control1: CGPoint(x: leftJoin.x + 18, y: leftJoin.y - 50),
                  control2: CGPoint(x: 512 - neckHalf, y: neckTop - 10))
    bulb.addLine(to: CGPoint(x: 512 + neckHalf, y: neckTop - 50))
    let rightJoin = CGPoint(x: c.x + r * cos(endAngle), y: c.y + r * sin(endAngle))
    bulb.addCurve(to: rightJoin,
                  control1: CGPoint(x: 512 + neckHalf, y: neckTop - 10),
                  control2: CGPoint(x: rightJoin.x - 18, y: rightJoin.y - 50))
    bulb.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40, color: color(1, 0.9, 0.6, 0.9))
    ctx.addPath(bulb)
    ctx.setFillColor(color(1, 0.98, 0.92))
    ctx.fillPath()
    ctx.restoreGState()

    // Soft inner shading for volume.
    ctx.saveGState()
    ctx.addPath(bulb); ctx.clip()
    let shade = CGGradient(colorsSpace: cs, colors: [color(1, 1, 1, 0), color(1, 0.78, 0.5, 0.45)] as CFArray,
                           locations: [0, 1])!
    ctx.drawRadialGradient(shade, startCenter: CGPoint(x: 470, y: 660), startRadius: 40,
                           endCenter: CGPoint(x: 512, y: 600), endRadius: 260, options: [])
    ctx.restoreGState()

    // Music note inside the bulb (two beamed eighth notes), coloured like the background.
    let note = CGMutablePath()
    let stemW: CGFloat = 22
    note.addEllipse(in: CGRect(x: 420, y: 515, width: 74, height: 56))      // left head
    note.addEllipse(in: CGRect(x: 548, y: 540, width: 74, height: 56))      // right head
    note.addRect(CGRect(x: 494 - stemW, y: 545, width: stemW, height: 160)) // left stem
    note.addRect(CGRect(x: 622 - stemW, y: 570, width: stemW, height: 160)) // right stem
    let beam = CGMutablePath()
    beam.move(to: CGPoint(x: 494 - stemW, y: 705)); beam.addLine(to: CGPoint(x: 622, y: 730))
    beam.addLine(to: CGPoint(x: 622, y: 690)); beam.addLine(to: CGPoint(x: 494 - stemW, y: 665)); beam.closeSubpath()
    note.addPath(beam)
    ctx.saveGState()
    ctx.addPath(note); ctx.clip()
    let noteGrad = CGGradient(colorsSpace: cs, colors: [color(0.35, 0.12, 0.62), color(0.85, 0.2, 0.5)] as CFArray,
                              locations: [0, 1])!
    ctx.drawLinearGradient(noteGrad, start: CGPoint(x: 420, y: 740), end: CGPoint(x: 630, y: 515), options: [])
    ctx.restoreGState()

    // Screw base: three rounded bands and a small tip.
    let baseColors = [color(0.93, 0.93, 0.96), color(0.80, 0.80, 0.86), color(0.93, 0.93, 0.96)]
    for (i, y) in [CGFloat(330), 288, 246].enumerated() {
        let w: CGFloat = 184 - CGFloat(i) * 14
        let band = CGPath(roundedRect: CGRect(x: 512 - w / 2, y: y, width: w, height: 36),
                          cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.addPath(band); ctx.setFillColor(baseColors[i]); ctx.fillPath()
    }
    let tip = CGPath(roundedRect: CGRect(x: 512 - 52, y: 212, width: 104, height: 40),
                     cornerWidth: 20, cornerHeight: 20, transform: nil)
    ctx.addPath(tip); ctx.setFillColor(color(0.55, 0.55, 0.62)); ctx.fillPath()
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gctx = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = gctx.cgContext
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
