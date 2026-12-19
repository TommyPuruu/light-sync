#if DEBUG
import AppKit
import SwiftUI

/// Debug-only: renders every page of the popover to PNG, with fake data and throwaway settings.
@MainActor
enum Snapshot {
    private static let orange: [LightColor] = [.hsv(hue: 12, saturation: 0.8, value: 1), .hsv(hue: 345, saturation: 0.75, value: 0.9), .hsv(hue: 280, saturation: 0.7, value: 0.5)]

    /// Fake settings, written before AppState exists: no observer runs and nothing reaches the bulbs.
    private static func prepare() {
        let defaults = UserDefaults(suiteName: AppState.snapshotSuite)!
        defaults.removePersistentDomain(forName: AppState.snapshotSuite)
        let bulbs = [BulbEntry(id: "a", name: "Scrivania", host: "192.168.1.50"), BulbEntry(id: "b", name: "Comodino", host: "192.168.1.51"),
                     BulbEntry(id: "c", name: "Salotto", host: "192.168.1.52", enabled: false)]
        defaults.set(try? JSONEncoder().encode(bulbs), forKey: "bulbs")
        defaults.set(true, forKey: "syncEnabled")
        defaults.set(true, forKey: "flashOnChange")
        defaults.set("breathe", forKey: "effect")
        defaults.set("tuamail@mail.com", forKey: "tapoEmail")
    }

    private static func cleanUp() { UserDefaults.standard.removePersistentDomain(forName: AppState.snapshotSuite) }

    static func render(to dir: String) {
        _ = NSApplication.shared
        prepare()
        defer { cleanUp() }

        let state = AppState()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))   // let its login check finish first
        let art = cover(orange)
        let ok = ConnectionStatus.ok("Connessa")
        state.loadDemo(artwork: art, palette: orange, bulb: ok)
        let pages: [(String, Page)] = [("home", .home), ("effects", .effects), ("more", .more), ("bulbs", .bulbs), ("bulb", .bulb("a")),
                                       ("transition", .transition), ("calibration", .calibration), ("account", .account),
                                       ("spotify", .spotify), ("tapo", .tapo), ("general", .general)]
        for (name, page) in pages { window(page, state, "\(dir)/colored-\(name).png", dark: false) }
        for (name, hue) in [("yellow", 55.0), ("green", 120), ("cyan", 180), ("blue", 235)] {
            let p: [LightColor] = [.hsv(hue: hue, saturation: 0.95, value: 1)]
            state.loadDemo(artwork: cover(p), palette: p, bulb: ok)
            window(.home, state, "\(dir)/cover-\(name).png", dark: false)
        }
        state.loadDemo(artwork: nil, palette: [], bulb: ok)
        window(.home, state, "\(dir)/cover-none.png", dark: false)
        state.loadDemo(artwork: art, palette: orange, bulb: .error("macOS blocca la rete locale: Impostazioni di Sistema → Privacy e sicurezza → Rete locale → attiva Light Sync"))
        window(.home, state, "\(dir)/notice-home.png", dark: false)
        window(.bulb("a"), state, "\(dir)/notice-bulb.png", dark: false)
        state.loadDemo(artwork: art, palette: orange, bulb: ok)
        state.coloredBackground = false
        for (name, page) in pages {
            window(page, state, "\(dir)/light-\(name).png", dark: false)
            window(page, state, "\(dir)/dark-\(name).png", dark: true)
        }
        interactions(state)
        print("worst contrast of white text: \(String(format: "%.2f", worstContrast()))")
    }

    // Coordinates from the top left, as in the pictures.
    private static func mouse(_ w: NSWindow, _ points: [(Double, Double)]) {
        for (i, p) in ([points[0]] + points + [points.last!]).enumerated() {
            let type: NSEvent.EventType = i == 0 ? .leftMouseDown : i == points.count + 1 ? .leftMouseUp : .leftMouseDragged
            let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.0, y: w.frame.height - p.1), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                       eventNumber: i, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            w.sendEvent(e)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // The test windows follow the page like the real one, which resizes by itself.
        if let host = w.contentView as? NSHostingView<HostedPopover> { w.setContentSize(host.fittingSize) }
    }

    /// Real mouse events on a real window: do the hand-drawn controls respond?
    private static func interactions(_ state: AppState) {
        func with(_ page: Page, _ body: (NSWindow) -> Void) {
            let w = NSWindow(contentRect: NSRect(x: 60, y: 60, width: PopoverView.width, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: HostedPopover(state: state, page: page))
            w.contentView = host
            w.setContentSize(host.fittingSize)
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            body(w)
            w.close()
        }
        func check(_ name: String, _ ok: Bool) { print("\(ok ? "ok  " : "FAIL") \(name)") }

        with(.home) { w in
            mouse(w, [(80, 216), (100, 216), (112, 216)])
            check("brightness drag (\(state.maxBrightness))", (45...65).contains(state.maxBrightness))
            mouse(w, [(50, 216), (15, 216)])
            check("brightness minimum (\(state.maxBrightness))", state.maxBrightness == 1)
        }
        with(.effects) { w in
            mouse(w, [(198, 65)]); check("effect choice", state.effect == .cycle)
        }
        with(.general) { w in
            let before = state.coloredBackground
            mouse(w, [(207, 64)]); check("coloured background off/on", state.coloredBackground != before)
            mouse(w, [(60, 219)]); check("pause choice", state.pauseBehavior == .turnOff)
        }
        with(.transition) { w in
            mouse(w, [(203, 175)]); check("smoothness", state.fadeSmoothness == .max)
        }
        with(.bulbs) { w in
            mouse(w, [(33, 63)]); check("exclude a bulb", !state.bulbs[0].enabled)
        }
        with(.home) { w in
            mouse(w, [(122, 253)]); check("sync off", !state.syncEnabled)
        }
        with(.home) { w in   // Altro → Generale → Sfondo colorato
            let before = state.coloredBackground
            mouse(w, [(175, 253)]); mouse(w, [(122, 220)]); mouse(w, [(207, 64)])
            check("navigation", state.coloredBackground != before)
        }
    }

    /// White text on the lightest background colour, over every cover hue and saturation.
    private static func worstContrast() -> Double {
        var worst = Double.infinity
        for hue in stride(from: 0.0, to: 360, by: 3) {
            for sat in stride(from: 0.15, through: 1, by: 0.05) {
                let theme = Theme(colored: true, palette: [.hsv(hue: hue, saturation: sat, value: 1)])
                for color in theme.gradient {
                    guard let c = NSColor(color).usingColorSpace(.sRGB) else { continue }
                    func lin(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                    let l = 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
                    worst = min(worst, 1.05 / (l + 0.05))
                }
            }
        }
        return worst
    }

    private static func cover(_ palette: [LightColor]) -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            let colors = palette.map(\.nsColor)
            NSGradient(colors: colors.count > 1 ? colors : [colors[0], colors[0].blended(withFraction: 0.5, of: .black)!])?.draw(in: rect, angle: -60)
            NSColor.white.withAlphaComponent(0.55).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 80, dy: 80)).fill()
            return true
        }
    }

    /// Hosts the page in a real window, over the menu material, like MenuBarExtra does.
    private static func window(_ page: Page, _ state: AppState, _ path: String, dark: Bool) {
        let hosting = NSHostingView(rootView: HostedPopover(state: state, page: page))
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: PopoverView.width, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // A vivid wallpaper seen through the menu: the hard case for the plain background.
        window.backgroundColor = NSColor(patternImage: NSImage(size: NSSize(width: PopoverView.width, height: 400), flipped: false) { rect in
            let vivid = NSColor(srgbRed: 0.62, green: 0.2, blue: 0.88, alpha: 1)
            let base = NSColor(srgbRed: 0.22, green: 0.16, blue: 0.28, alpha: 1)
            let colors = [base, vivid, base, vivid].map { dark ? $0 : $0.blended(withFraction: 0.6, of: .white)! }
            NSGradient(colors: colors)?.draw(in: rect, angle: -35)
            return true
        })
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        let fitting = hosting.fittingSize
        print("\((path as NSString).lastPathComponent): \(Int(fitting.width))×\(Int(fitting.height))")
        // The window server's own picture includes Liquid Glass; cacheDisplay is the fallback.
        if let image = capture(window) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        } else if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            print("fallback \(path)")
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        window.close()
    }

    /// Picture of one of our own windows (no Screen Recording permission needed for those).
    private static func capture(_ window: NSWindow) -> CGImage? {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: Create.self)
        return create(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue()   // including this window, no framing
    }
}

private struct HostedPopover: View {
    let state: AppState
    let page: Page
    var body: some View { PopoverView(path: page == .home ? [] : [page]).environmentObject(state) }
}
#endif
