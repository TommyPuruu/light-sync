import SwiftUI

/// Colours of the popover. With the coloured background on, everything is white on a dark
/// gradient made from the cover; with it off, the popover uses the system material and accent.
struct Theme {
    var colored = false
    var gradient: [Color] = []
    /// Cover colour dark enough to be read on white (icons of the "on" controls).
    var ink: Color = .accentColor

    var on: Color { colored ? .white.opacity(0.95) : .accentColor }
    var onInk: Color { colored ? ink : .white }
    var text: Color { colored ? .white : .primary }
    var secondary: Color { colored ? .white.opacity(0.8) : .primary.opacity(0.68) }
    var track: Color { colored ? .white.opacity(0.24) : .primary.opacity(0.14) }
    var bar: Color { colored ? .white.opacity(0.95) : .accentColor }
    var surface: Color { colored ? .white.opacity(0.11) : .primary.opacity(0.055) }
    var line: Color { colored ? .white.opacity(0.14) : .primary.opacity(0.1) }

    init(colored: Bool, palette: [LightColor]) {
        self.colored = colored
        guard colored else { return }
        // Top to bottom, darker and darker. The luminance caps keep white text readable
        // whatever the cover (a plain brightness cap would not: yellow is far lighter than blue).
        let caps: [(brightness: Double, luminance: Double)] = [(0.8, 0.12), (0.62, 0.085), (0.36, 0.035)]
        gradient = caps.enumerated().map { i, cap in
            let c = Self.components(palette, i)
            return Self.color(hue: c.hue, saturation: c.saturation, brightness: cap.brightness, maxLuminance: cap.luminance)
        }
        let first = Self.components(palette, 0)
        ink = Self.color(hue: first.hue, saturation: first.saturation, brightness: 0.85, maxLuminance: 0.16)
    }

    private init() {}
    static let plain = Theme()

    /// The i-th cover colour, or a slight hue shift of the first one when the cover has fewer.
    private static func components(_ palette: [LightColor], _ i: Int) -> (hue: Double, saturation: Double) {
        guard let first = palette.first else { return (230, 0.12) }   // nothing playing: neutral
        if i < palette.count, case let .hsv(h, s, _) = palette[i] { return (darkHue(h), min(s, 0.8)) }
        if case let .hsv(h, s, _) = first { return (darkHue(h) + (isYellow(h) ? -10 : 14) * Double(i), min(s, 0.8)) }
        return (32, 0.3)   // warm white
    }

    /// Dark yellow looks olive green: use amber, which is how a yellow light looks when dimmed.
    private static func isYellow(_ h: Double) -> Bool { (40...72).contains(h) }
    private static func darkHue(_ h: Double) -> Double { isYellow(h) ? 36 : h }

    static func color(hue: Double, saturation: Double, brightness: Double, maxLuminance: Double) -> Color {
        var b = brightness
        while b > 0.05, luminance(hue: hue, saturation: saturation, brightness: b) > maxLuminance { b -= 0.01 }
        return Color(hue: wrap(hue) / 360, saturation: saturation, brightness: b)
    }

    /// WCAG relative luminance.
    static func luminance(hue: Double, saturation: Double, brightness: Double) -> Double {
        let h = wrap(hue) / 60
        func channel(_ n: Double) -> Double {
            let k = (n + h).truncatingRemainder(dividingBy: 6)
            let c = brightness - brightness * saturation * max(0, min(k, 4 - k, 1))
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(5) + 0.7152 * channel(3) + 0.0722 * channel(1)
    }

    private static func wrap(_ h: Double) -> Double {
        (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }
}

private struct ThemeKey: EnvironmentKey { static var defaultValue: Theme { .plain } }
extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
