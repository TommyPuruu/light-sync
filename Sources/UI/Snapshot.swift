#if DEBUG
import AppKit
import SwiftUI

/// Debug-only: renders the popover and the settings page to PNG.
@MainActor
enum Snapshot {
    static func render(to dir: String) {
        _ = NSApplication.shared
        let state = AppState()
        write(PopoverView().environmentObject(state), "\(dir)/popover.png")
        write(SettingsView().environmentObject(state).padding(14).frame(width: 330), "\(dir)/settings.png")
        // Legacy (always visible) scroll bars take ~15 pt: the content must fit in 287 pt.
        write(SettingsView().environmentObject(state).padding(14).frame(width: 330 - 40), "\(dir)/settings-narrow.png")
        // Worst case for width: every optional row visible, inside the real popover.
        state.flashOnChange = true
        state.fadeEnabled = true
        for fx in LightEffect.allCases {
            state.effect = fx
            write(PopoverView(startPage: .settings).environmentObject(state), "\(dir)/popover-settings-\(fx.rawValue).png")
            write(SettingsView().environmentObject(state).padding(14).frame(width: 330), "\(dir)/settings-\(fx.rawValue).png")
        }
        write(CalibrationView(done: {}).environmentObject(state).padding(14).frame(width: 330), "\(dir)/calibration.png")
    }

    private static func write(_ view: some View, _ path: String) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("wrote \(path) \(host.bounds.size)")
    }
}
#endif
