import Foundation

/// Maps a screen (sRGB) hue to the hue the L530 must be sent to *look* the same.
///
/// The bulb's LEDs do not follow the sRGB hue wheel: with a strong red emitter, purples
/// come out magenta/fuchsia and oranges look yellowish. Each anchor below stores an offset
/// (bulb hue − screen hue); hues in between are interpolated linearly around the circle.
/// The defaults are a starting point; the user fine-tunes them live in Settings.
struct BulbCalibration: Equatable, Sendable {
    struct Anchor: Sendable { let name: String; let hue: Double; let defaultOffset: Double }

    static let anchors: [Anchor] = [
        .init(name: "Rosso", hue: 0, defaultOffset: 0),
        .init(name: "Arancione", hue: 30, defaultOffset: -6),
        .init(name: "Giallo", hue: 60, defaultOffset: -8),
        .init(name: "Verde", hue: 120, defaultOffset: -2),
        .init(name: "Ciano", hue: 180, defaultOffset: 0),
        .init(name: "Blu", hue: 240, defaultOffset: -2),
        .init(name: "Viola", hue: 275, defaultOffset: -17),
        .init(name: "Magenta", hue: 300, defaultOffset: -12),
        .init(name: "Rosa", hue: 330, defaultOffset: -5),
    ]

    static let offsetRange: ClosedRange<Double> = -40...40

    var offsets: [Double]

    static let `default` = BulbCalibration(offsets: anchors.map(\.defaultOffset))

    init(offsets: [Double]) {
        self.offsets = offsets.count == Self.anchors.count ? offsets : Self.anchors.map(\.defaultOffset)
    }

    /// Screen hue (0..<360) → bulb hue (0..<360).
    func bulbHue(for hue: Double) -> Double {
        let a = Self.anchors
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        // Find the segment [a[i], a[i+1]] containing h (the last one wraps to 360).
        var i = a.count - 1
        for k in 0..<a.count where a[k].hue <= h { i = k }
        let j = (i + 1) % a.count
        let start = a[i].hue
        let end = j == 0 ? 360 : a[j].hue
        let t = end > start ? (h - start) / (end - start) : 0
        let offset = offsets[i] + (offsets[j] - offsets[i]) * t
        return ((h + offset).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }
}
