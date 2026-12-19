import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        // CLI mode for testing the colour extraction: TapoTune --extract cover1.jpg cover2.png …
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--extract") {
            for path in args[(i + 1)...] {
                guard let data = FileManager.default.contents(atPath: path) else { print("\(path): non leggibile"); continue }
                guard let palette = ColorExtractor.extractPalette(from: data) else { print("\(path): immagine non valida"); continue }
                let text = palette.map { c -> String in
                    switch c {
                    case let .hsv(h, s, v):
                        let bulb = Int(BulbCalibration.default.bulbHue(for: h).rounded()) % 360
                        return String(format: "hue=%.0f (lampada %d) sat=%.0f bri=%.0f", h, bulb, s * 100, v * 100)
                    case .warmWhite: return "bianco caldo"
                    }
                }
                print("\(path): " + text.joined(separator: "  |  "))
            }
            exit(0)
        }
        #if DEBUG
        // Debug only: render the popover (and settings) to PNG files for visual checks.
        // Debug only: the Spotify session against a fake server.
        if args.contains("--check-spotify") {
            Task { await SpotifyChecks.run(); exit(0) }
            RunLoop.main.run()
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            MainActor.assumeIsolated { Snapshot.render(to: args[i + 1]) }
            exit(0)
        }
        #endif
        TapoTuneApp.main()
    }
}

struct TapoTuneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environmentObject(state)
                .onAppear { delegate.state = state }
        } label: {
            // Monochrome system symbol: macOS tints it like every other menu bar icon.
            Image(systemName: state.syncEnabled ? "lightbulb.fill" : "lightbulb")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var state: AppState?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { state?.shutdown() }
    }
}
