import SwiftUI
import AppKit

/// Renders a SwiftUI view into a PNG without needing screen-recording permission:
/// the view is hosted in an off-screen window and drawn with `cacheDisplay`.
@MainActor
enum Snapshotter {
    static func render<V: View>(_ view: V, size: CGSize, delay: TimeInterval = 1.0, to path: String, scale: CGFloat = 2) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let win = SnapshotWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(JColor.ink.color)
        win.contentView = host
        win.orderFrontRegardless()
        win.makeKey()
        let end = Date().addingTimeInterval(delay)
        while Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("snapshot written: \(path) (\(rep.pixelsWide)×\(rep.pixelsHigh))")
        }
        win.close()
    }
}

final class SnapshotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
