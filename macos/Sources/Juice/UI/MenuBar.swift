import SwiftUI
import AppKit

/// The menu bar label: one tiny tumbler per enabled provider, filled to its level in its colour.
enum MenuBarGlyphs {
    static func tumblerPath(in r: CGRect) -> NSBezierPath {
        let topInset: CGFloat = 0
        let botInset: CGFloat = r.width * 0.16
        let rad: CGFloat = 1.8
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX + topInset, y: r.maxY))
        p.line(to: NSPoint(x: r.minX + botInset, y: r.minY + rad))
        p.curve(to: NSPoint(x: r.minX + botInset + rad, y: r.minY),
                controlPoint1: NSPoint(x: r.minX + botInset, y: r.minY), controlPoint2: NSPoint(x: r.minX + botInset, y: r.minY))
        p.line(to: NSPoint(x: r.maxX - botInset - rad, y: r.minY))
        p.curve(to: NSPoint(x: r.maxX - botInset, y: r.minY + rad),
                controlPoint1: NSPoint(x: r.maxX - botInset, y: r.minY), controlPoint2: NSPoint(x: r.maxX - botInset, y: r.minY))
        p.line(to: NSPoint(x: r.maxX - topInset, y: r.maxY))
        p.close()
        return p
    }

    static func image(for displays: [GlassDisplay], dark: Bool = true) -> NSImage {
        let ink = dark ? NSColor(white: 1, alpha: 0.9) : NSColor(white: 0, alpha: 0.78)
        let shown = Array(displays.filter { $0.state != .missing }.prefix(5))
        let gw: CGFloat = 8.4, gh: CGFloat = 14.5, gap: CGFloat = 3.2
        let n = max(1, shown.count)
        let w = CGFloat(n) * gw + CGFloat(n - 1) * gap + 2
        let image = NSImage(size: NSSize(width: w, height: 18), flipped: false) { _ in
            for (i, d) in shown.enumerated() {
                let r = CGRect(x: 1 + CGFloat(i) * (gw + gap), y: 1.75, width: gw, height: gh)
                let path = tumblerPath(in: r)
                let level = CGFloat(d.level)
                if d.state != .empty && d.state != .loading && level > 0.02 {
                    NSGraphicsContext.saveGraphicsState()
                    path.addClip()
                    let fillTop = r.minY + 1.2 + (gh - 3.2) * level
                    let fill = NSRect(x: r.minX, y: r.minY, width: gw, height: fillTop - r.minY)
                    (d.state == .error ? ink.withAlphaComponent(0.4) : d.c1.nsColor).setFill()
                    fill.fill()
                    if d.state != .error, let c2 = d.c2 {
                        let upper = NSRect(x: r.minX, y: r.minY + (fillTop - r.minY) * 0.55, width: gw, height: (fillTop - r.minY) * 0.45)
                        c2.nsColor.setFill(); upper.fill()
                    }
                    NSGraphicsContext.restoreGraphicsState()
                }
                ink.setStroke()
                path.lineWidth = 1.15
                path.stroke()
                if d.state == .empty {
                    // a single drop left at the bottom
                    ink.setFill()
                    NSBezierPath(ovalIn: NSRect(x: r.midX - 1, y: r.minY + 1.6, width: 2, height: 1.5)).fill()
                }
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    /// A plain template outline for when there is nothing to show.
    static func templateGlyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 14, height: 18), flipped: false) { _ in
            let r = CGRect(x: 2, y: 2, width: 10, height: 14)
            let p = tumblerPath(in: r)
            NSColor.black.setStroke()
            p.lineWidth = 1.4
            p.stroke()
            NSColor.black.setFill()
            NSRect(x: r.minX + 1.4, y: r.minY + 1, width: r.width - 2.8, height: 5.2).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct MenuBarLabel: View {
    @ObservedObject var store: JuiceStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ds = store.displays().filter { $0.state != .missing }
        Image(nsImage: ds.isEmpty ? MenuBarGlyphs.templateGlyph() : MenuBarGlyphs.image(for: ds, dark: scheme == .dark))
    }
}

/// The popover: a compact shelf with the same physics, and a few buttons.
struct MenuBarView: View {
    @ObservedObject var store: JuiceStore
    @StateObject private var physics = ShelfPhysics()
    var externalPhysics: ShelfPhysics? = nil
    var fixedTime: Double? = nil
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private var phys: ShelfPhysics { externalPhysics ?? physics }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Juice").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(JColor.cream.color)
                Text("every limit, by the glass").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(JColor.dim.color)
                Spacer()
                Text(store.statusLine()).font(.system(size: 10, design: .monospaced)).foregroundStyle(JColor.dim.color.opacity(0.8))
            }
            .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 4)

            ShelfView(store: store, physics: phys, compact: true, fixedTime: fixedTime)
                .frame(height: 236)

            summary
                .frame(height: 34)
                .padding(.horizontal, 14)

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            HStack(spacing: 4) {
                MenuButton(title: "Open Juice", symbol: "cup.and.saucer") { openMain() }
                MenuButton(title: "Refresh", symbol: "arrow.clockwise") { store.refreshNow() }
                MenuButton(title: "Settings…", symbol: "gearshape") { NSApp.activate(ignoringOtherApps: true); openSettings() }
                Spacer()
                MenuButton(title: "Quit", symbol: "power") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .frame(width: 468)
        .background(JColor.ink.color)
        .onAppear { SettingsOpener.handler = { openSettings() } }
    }

    private func openMain() {
        NSApp.setActivationPolicy(store.config.showInDock ? .regular : .accessory)
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }

    @ViewBuilder private var summary: some View {
        let d = store.selectedID.flatMap { store.display(for: $0) } ?? store.displays().first(where: { $0.state != .missing })
        if let d {
            HStack(spacing: 8) {
                Circle().fill(d.c1.color).frame(width: 8, height: 8)
                Text(d.name).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(JColor.cream.color)
                switch d.state {
                case .empty:
                    Text(store.config.emptyText).font(.system(size: 11, design: .monospaced)).foregroundStyle(JColor.amber.color)
                case .error:
                    Text(d.errorText ?? "can't read").font(.system(size: 11, design: .monospaced)).foregroundStyle(JColor.amber.color).lineLimit(1)
                default:
                    Text("\(Int((d.percentLeft ?? 0).rounded()))% left").font(.system(size: 11, design: .monospaced)).foregroundStyle(JColor.cream.color.opacity(0.85))
                }
                if let r = d.resetsAt {
                    Text("· refills in \(Fmt.countdown(to: r))").font(.system(size: 11, design: .monospaced)).foregroundStyle(JColor.dim.color)
                }
                Spacer(minLength: 0)
            }
        } else {
            Text("No providers yet.").font(.system(size: 11, design: .monospaced)).foregroundStyle(JColor.dim.color)
        }
    }
}

struct MenuButton: View {
    var title: String
    var symbol: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 11.5, weight: .medium, design: .rounded))
            }
            .foregroundStyle(JColor.cream.color.opacity(hover ? 1 : 0.78))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(hover ? 0.10 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
