import Foundation

/// Maps a screen (sRGB) hue to the hue the L530 must be sent to *look* the same.
///
/// The bulb's LEDs do not follow the sRGB hue wheel: with a strong red emitter, purples
/// come out magenta/fuchsia and oranges look yellowish. Each anchor below stores an offset
/// (bulb hue − screen hue); hues in between are interpolated linearly around the circle.
///
/// The drift also depends on brightness: at very low levels the LED channels no longer mix
/// linearly (orange turns deep red, violet turns blue). So there are two sets of offsets,
/// one measured at normal brightness and one at `lowReference`, blended in between.
/// The defaults are a starting point; the user fine-tunes both live in Settings.
struct BulbCalibration: Equatable, Sendable {
    struct Anchor: Sendable {
        let name: String
        let hue: Double
        let defaultOffset: Double
        let defaultLowOffset: Double
    }

    static let anchors: [Anchor] = [
        .init(name: "Rosso", hue: 0, defaultOffset: 0, defaultLowOffset: 0),
        .init(name: "Arancione", hue: 30, defaultOffset: -6, defaultLowOffset: 6),
        .init(name: "Giallo", hue: 60, defaultOffset: -8, defaultLowOffset: 0),
        .init(name: "Verde", hue: 120, defaultOffset: -2, defaultLowOffset: -2),
        .init(name: "Ciano", hue: 180, defaultOffset: 0, defaultLowOffset: 0),
        .init(name: "Blu", hue: 240, defaultOffset: -2, defaultLowOffset: 2),
        .init(name: "Viola", hue: 275, defaultOffset: -17, defaultLowOffset: 0),
        .init(name: "Magenta", hue: 300, defaultOffset: -12, defaultLowOffset: -4),
        .init(name: "Rosa", hue: 330, defaultOffset: -5, defaultLowOffset: 0),
    ]

    static let offsetRange: ClosedRange<Double> = -40...40
    /// Brightness (%) at which the low set is measured, and from which the normal set applies alone.
    static let lowReference: Double = 5
    static let normalFrom: Double = 25

    var offsets: [Double]
    var lowOffsets: [Double]

    static let `default` = BulbCalibration(offsets: [], lowOffsets: [])

    init(offsets: [Double], lowOffsets: [Double]) {
        self.offsets = offsets.count == Self.anchors.count ? offsets : Self.anchors.map(\.defaultOffset)
        self.lowOffsets = lowOffsets.count == Self.anchors.count ? lowOffsets : Self.anchors.map(\.defaultLowOffset)
    }

    /// Weight of the normal set at a given bulb brightness (0 = only low, 1 = only normal).
    static func normalWeight(brightness: Double) -> Double {
        min(1, max(0, (brightness - lowReference) / (normalFrom - lowReference)))
    }

    /// Screen hue (0..<360) at a bulb brightness (1...100 %) → bulb hue (0..<360).
    func bulbHue(for hue: Double, brightness: Double = 100) -> Double {
        let w = Self.normalWeight(brightness: brightness)
        let normal = offset(for: hue, in: offsets)
        let low = w < 1 ? offset(for: hue, in: lowOffsets) : 0
        let o = normal * w + low * (1 - w)
        return ((hue + o).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    private func offset(for hue: Double, in values: [Double]) -> Double {
        let a = Self.anchors
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        // Find the segment [a[i], a[i+1]] containing h (the last one wraps to 360).
        var i = a.count - 1
        for k in 0..<a.count where a[k].hue <= h { i = k }
        let j = (i + 1) % a.count
        let start = a[i].hue
        let end = j == 0 ? 360 : a[j].hue
        let t = end > start ? (h - start) / (end - start) : 0
        return values[i] + (values[j] - values[i]) * t
    }
}
