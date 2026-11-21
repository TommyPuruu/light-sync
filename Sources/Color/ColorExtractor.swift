import CoreGraphics
import Foundation
import ImageIO

/// The colour the bulb should show.
enum LightColor: Equatable, Sendable {
    /// hue 0...360, saturation 0...1, value 0...1
    case hsv(hue: Double, saturation: Double, value: Double)
    /// Cover is (almost) black/white/grey: use warm white at medium brightness.
    case warmWhite
}

/// Finds the dominant *vivid* colour of an album cover.
///
/// Cheap by design: the cover is decoded straight to a 64 px thumbnail by ImageIO
/// (no full-size decode), then 4096 pixels are bucketed by hue. Runs once per track.
enum ColorExtractor {
    static let side = 64
    static let bucketCount = 36
    static let minSaturation = 0.25
    static let minBrightness = 0.20
    /// Below this share of vivid pixel weight the cover counts as monochrome.
    static let minVividShare = 0.06

    /// Decodes image data (JPEG/PNG) to a small thumbnail and extracts the colour.
    static func extract(from data: Data) -> LightColor? { extractPalette(from: data)?.first }

    /// Dominant colour first, then up to two other clearly distinct vivid colours (for effects).
    static func extractPalette(from data: Data) -> [LightColor]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return palette(from: thumb)
    }

    static func palette(from image: CGImage) -> [LightColor]? {
        let w = side, h = side
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return palette(rgba: pixels, count: w * h)
    }

    /// Core algorithm, separated from decoding so it can be tested with synthetic pixels.
    static func dominantColor(rgba: [UInt8], count: Int) -> LightColor {
        palette(rgba: rgba, count: count, maxColors: 1)[0]
    }

    /// Up to `maxColors` colours: the dominant vivid one first, then the next distinct hue groups
    /// that weigh at least 20% of the first. A monochrome cover gives `[.warmWhite]`.
    static func palette(rgba: [UInt8], count: Int, maxColors: Int = 3) -> [LightColor] {
        struct Bucket { var weight = 0.0, sinH = 0.0, cosH = 0.0, s = 0.0, v = 0.0 }
        var buckets = [Bucket](repeating: Bucket(), count: bucketCount)
        var totalWeight = 0.0

        for i in 0..<count {
            let o = i * 4
            let a = Double(rgba[o + 3]) / 255
            guard a > 0.5 else { continue }
            // Un-premultiply (alpha is ~1 for covers, but stay correct).
            let r = Double(rgba[o]) / 255 / a, g = Double(rgba[o + 1]) / 255 / a, b = Double(rgba[o + 2]) / 255 / a
            let (hue, s, v) = rgbToHSV(r, g, b)
            guard s >= minSaturation, v >= minBrightness else { continue }
            let weight = s  // vivid pixels count more
            let idx = min(bucketCount - 1, Int(hue / 360 * Double(bucketCount)))
            let rad = hue * .pi / 180
            buckets[idx].weight += weight
            buckets[idx].sinH += sin(rad) * weight
            buckets[idx].cosH += cos(rad) * weight
            buckets[idx].s += s * weight
            buckets[idx].v += v * weight
            totalWeight += weight
        }

        // Share of the whole image (max weight = 1 per pixel) that is vivid.
        guard totalWeight / Double(count) >= minVividShare else { return [.warmWhite] }

        // Score each bucket together with its two neighbours (circular), so a hue that sits on a
        // bucket edge (e.g. red at 359°/1°) is not split in two and beaten by a smaller colour.
        let n = bucketCount
        func score(_ i: Int) -> Double {
            buckets[(i + n - 1) % n].weight + buckets[i].weight + buckets[(i + 1) % n].weight
        }
        var colors: [LightColor] = []
        var firstWeight = 0.0
        while colors.count < maxColors {
            let winner = (0..<n).max { score($0) < score($1) }!
            var best = Bucket()
            for k in [winner + n - 1, winner, winner + 1] {
                let b = buckets[k % n]
                best.weight += b.weight; best.sinH += b.sinH; best.cosH += b.cosH; best.s += b.s; best.v += b.v
            }
            guard best.weight > 0, colors.isEmpty || best.weight >= firstWeight * 0.2 else { break }
            if colors.isEmpty { firstWeight = best.weight }
            var hue = atan2(best.sinH, best.cosH) * 180 / .pi  // circular mean of the winning hues
            if hue < 0 { hue += 360 }
            if hue >= 359.5 { hue = 0 }
            colors.append(.hsv(hue: hue, saturation: best.s / best.weight, value: best.v / best.weight))
            // Remove this group (and a margin) so the next colour is a clearly different hue.
            for k in -2...2 { buckets[(winner + k + n) % n] = Bucket() }
        }
        return colors.isEmpty ? [.warmWhite] : colors
    }

    static func rgbToHSV(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
        var h = 0.0
        if delta > 0 {
            if maxC == r { h = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxC == g { h = 60 * ((b - r) / delta + 2) }
            else { h = 60 * ((r - g) / delta + 4) }
        }
        if h < 0 { h += 360 }
        return (h, maxC == 0 ? 0 : delta / maxC, maxC)
    }
}
