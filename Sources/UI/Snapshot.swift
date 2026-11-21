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
        renderWindow(PopoverView(startPage: .settings).environmentObject(state), "\(dir)/window-settings.png")
        renderWindow(PopoverView(startPage: .calibration).environmentObject(state), "\(dir)/window-calibration.png")
        func minWidth(_ name: String, _ view: some View) {
            let h = NSHostingController(rootView: view.environmentObject(state))
            print("min width \(name): \(h.sizeThatFits(in: CGSize(width: 10, height: 5000)).width)")
        }
        minWidth("popover settings", PopoverView(startPage: .settings))
        minWidth("settings", SettingsView())
        minWidth("settings (scroll)", ScrollView { SettingsView() })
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

    /// Hosts the popover in a real window (like MenuBarExtra does) and dumps the layout.
    static func renderWindow(_ view: some View, _ path: String) {
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -3000, y: 0, width: 330, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.setContentSize(hosting.view.fittingSize)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let v = hosting.view
        print("window \(window.frame.size) fitting \(v.fittingSize) scroller \(NSScroller.preferredScrollerStyle == .legacy ? "legacy" : "overlay")")
        func dump(_ view: NSView, _ depth: Int) {
            guard depth < 9 else { return }
            let name = "\(type(of: view))"
            if name.contains("TextField") || name.contains("Segmented") || name.contains("ScrollView") {
                print(String(repeating: " ", count: depth), name.prefix(60), view.frame)
            }
            view.subviews.forEach { dump($0, depth + 1) }
        }
        dump(v, 0)
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        window.orderOut(nil)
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
