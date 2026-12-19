import SwiftUI
import AppKit

let appEpoch = Date().timeIntervalSinceReferenceDate

/// Debug counters for JUICE_TRACE=1 (prints calls per second to stderr).
enum Trace {
    static let on = ProcessInfo.processInfo.environment["JUICE_TRACE"] == "1"
    nonisolated(unsafe) static var counts: [String: Int] = [:]
    nonisolated(unsafe) static var last = Date()
    nonisolated(unsafe) static var sums: [String: Double] = [:]
    static func add(_ k: String, _ v: Double) {
        guard on else { return }
        sums[k, default: 0] += v
    }
    static func hit(_ k: String) {
        guard on else { return }
        counts[k, default: 0] += 1
        if Date().timeIntervalSince(last) >= 2 {
            FileHandle.standardError.write(Data((counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") + " " + sums.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))" }.joined(separator: " ") + "\n").utf8))
            counts = [:]; sums = [:]; last = Date()
        }
    }
}

extension ShelfPhysics: ObservableObject {}

/// The shelf: a static backdrop, one Canvas that paints every glass and its label, and the pointer handling.
/// Everything that changes every frame lives in that Canvas, so SwiftUI has almost nothing to diff.
struct ShelfView: View {
    @ObservedObject var store: JuiceStore
    @ObservedObject var physics: ShelfPhysics
    var compact = false
    /// Set by the snapshot hooks: freezes animation at this clock value.
    var fixedTime: Double? = nil
    var onlyID: String? = nil

    @State private var windowRef = WindowRef()
    @State private var frameInWindow: CGRect = .zero
    @State private var monitor: Any?
    @State private var touching = false
    @State private var fast = true
    @State private var lastBusy: Double = 0
    /// In the background a calm shelf stops drawing; any change in the store wakes it for a few seconds.
    @State private var sleeping = false
    @State private var wokeAt: Double = 0

    /// Calm shelves idle at 15 fps, and stop drawing while Juice is in the background.
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        GeometryReader { geo in
            let _ = Trace.hit("shelfBody")
            let layout = ShelfLayout(size: geo.size, count: visibleCount, compact: compact)
            ZStack(alignment: .topLeading) {
                BackdropView(layout: layout)
                if let t = fixedTime {
                    shelf(size: geo.size, time: t)
                } else {
                    TimelineView(.animation(minimumInterval: fast ? 1.0 / 60 : 1.0 / 15, paused: sleeping && !fast)) { ctx in
                        shelf(size: geo.size, time: ctx.date.timeIntervalSinceReferenceDate - appEpoch)
                    }
                }
                RightClickLayer { p in menu(at: p) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onReceive(store.objectWillChange) { _ in wake() }
            .onChange(of: activeState) { _, _ in wake() }
            .onHover { _ in wake() }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { v in
                        if !touching { touching = true; physics.touchBegan(at: v.startLocation) }
                        physics.touchMoved(to: v.location)
                    }
                    .onEnded { v in
                        touching = false
                        handle(physics.touchEnded(at: v.location))
                    }
            )
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): physics.hover(at: p)
                case .ended: physics.hover(at: nil)
                }
            }
            .background(WindowAccessor { windowRef.window = $0 })
            .onAppear { frameInWindow = geo.frame(in: .global); installMonitor() }
            .onChange(of: geo.size) { _, _ in frameInWindow = geo.frame(in: .global) }
            .onDisappear { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
        }
    }

    private var visibleCount: Int {
        if let id = onlyID { return store.displays().filter { $0.id == id }.count }
        return store.displays().count
    }

    // MARK: one frame

    @ViewBuilder
    private func shelf(size: CGSize, time: Double) -> some View {
        let all = store.displays()
        let displays = onlyID.map { id in all.filter { $0.id == id } } ?? all
        let layout = ShelfLayout(size: size, count: displays.count, compact: compact)
        let _ = Trace.hit("shelf")
        let _ = tick(displays: displays, layout: layout, time: time)
        let _ = pace(time: time)
        let frames = physics.frames(displays: displays, time: time, emptyText: store.config.emptyText,
                                    selected: store.selectedID, animated: true)
        let showAccounts = store.config.showAccounts
        let refreshing = store.refreshing
        Canvas(rendersAsynchronously: false) { ctx, sz in
            let t0 = CFAbsoluteTimeGetCurrent()
            defer { Trace.add("canvasMs", (CFAbsoluteTimeGetCurrent() - t0) * 1000) }
            // reflections first (one clipped layer for all of them), then the glasses on top
            var rc = ctx
            let rh = 100 * layout.u + 12
            rc.clip(to: Path(CGRect(x: 0, y: layout.baseY - 2, width: sz.width, height: rh)))
            rc.drawLayer { l in
                for f in frames {
                    var m = l
                    m.opacity = f.state == .missing ? 0.4 : 1
                    let k: CGFloat = 0.5
                    m.translateBy(x: 0, y: layout.baseY * (1 + k))
                    m.scaleBy(x: 1, y: -k)
                    GlassPainter.draw(f, in: m, mode: .reflection)
                }
                l.blendMode = .destinationIn
                l.fill(Path(CGRect(x: -8, y: layout.baseY - 10, width: sz.width + 16, height: rh + 24)),
                       with: .linearGradient(Gradient(stops: [
                        .init(color: .white.opacity(0.30), location: 0),
                        .init(color: .white.opacity(0.0), location: 1),
                       ]), startPoint: CGPoint(x: 0, y: layout.baseY), endPoint: CGPoint(x: 0, y: layout.baseY + 96 * layout.u)))
            }
            Trace.hit("canvas")
            for f in frames { GlassPainter.draw(f, in: ctx, mode: .full) }
            for d in displays {
                if let b = physics.body(d.id) {
                    LabelPainter.draw(ctx, d, x: b.x, layout: layout, showAccounts: showAccounts,
                                      refreshing: refreshing.contains(d.id), time: time)
                }
            }
            drawStrawDrag(ctx, layout: layout)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private func tick(displays: [GlassDisplay], layout: ShelfLayout, time: Double) {
        physics.layout = layout
        physics.onCommitOrder = { [weak store] ids in store?.commitShelfOrder(ids) }
        physics.onClink = { Sounds.clink() }
        physics.onPour = { Sounds.pour() }
        physics.sync(displays: displays, now: time)
        if !store.shelfEvents.isEmpty {
            let ev = store.shelfEvents
            store.shelfEvents.removeAll()
            physics.handle(ev, now: time)
        }
        physics.advance(to: time)
    }

    /// 60 fps while something moves, 15 fps (8 in the background) when the shelf is calm (waves and bubbles only).
    private func pace(time: Double) {
        if physics.isBusy { lastBusy = time }
        let wantFast = time - lastBusy < 0.7
        if wantFast != fast { DispatchQueue.main.async { fast = wantFast } }
        if !sleeping && activeState == .inactive && !physics.isBusy
            && time - lastBusy > 2 && time - wokeAt > 3 {
            DispatchQueue.main.async { sleeping = true }
        }
    }

    private func wake() {
        wokeAt = Date().timeIntervalSinceReferenceDate - appEpoch
        if sleeping { sleeping = false }
    }

    private func handle(_ outcome: ShelfPhysics.Outcome) {
        switch outcome {
        case .none: break
        case .click(let id):
            store.select(store.selectedID == id && !compact ? store.selectedID : id)
        case .doubleClick(let id):
            Task { await store.refresh(id, manual: true) }
        case .swap(let a, let b):
            store.swapColours(a, b)
        }
    }

    private func drawStrawDrag(_ ctx: GraphicsContext, layout: ShelfLayout) {
        guard let id = physics.strawDragID, let b = physics.body(id) else { return }
        let from = CGPoint(x: b.x + 40 * layout.u, y: layout.baseY - (GlassGeo.H + 12) * layout.u)
        let to = physics.strawPointer
        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - 50))
        ctx.stroke(path, with: .color(b.c1.lighter(0.3).opacity(0.9).color), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 7]))
        let r: CGFloat = 11
        ctx.fill(Path(ellipseIn: CGRect(x: to.x - r, y: to.y - r, width: 2 * r, height: 2 * r)), with: .color(b.c1.color))
        ctx.stroke(Path(ellipseIn: CGRect(x: to.x - r, y: to.y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.85)), lineWidth: 2)
        if physics.strawTargetID != nil {
            ctx.draw(ctx.resolve(Text("swap colours").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(JColor.mint.color)),
                     at: CGPoint(x: to.x, y: to.y - 22), anchor: .center)
        }
    }

    // MARK: scroll wheel (peek)

    private func installMonitor() {
        guard monitor == nil, fixedTime == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak physics] event in
            guard let physics, let win = windowRef.window, event.window === win, let content = win.contentView else { return event }
            let loc = event.locationInWindow
            let p = CGPoint(x: loc.x - frameInWindow.minX, y: (content.bounds.height - loc.y) - frameInWindow.minY)
            if p.x >= 0, p.y >= 0, p.x <= frameInWindow.width, p.y <= frameInWindow.height {
                physics.scroll(at: p, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
            }
            return event
        }
    }

    // MARK: right-click menu

    private func menu(at p: CGPoint) -> NSMenu? {
        guard let id = physics.hit(p), let d = store.display(for: id), d.state != .missing else { return nil }
        let cfg = store.provider(id)
        let m = NSMenu(title: d.name)
        m.autoenablesItems = false
        m.addItem(ClosureItem("Refresh") { Task { await self.store.refresh(id, manual: true) } })
        m.addItem(ClosureItem("Colour…") { self.store.openProviderSettings(id) })

        let swap = NSMenuItem(title: "Swap colour with", action: nil, keyEquivalent: "")
        let swapMenu = NSMenu()
        for o in store.config.providers where o.id != id && o.enabled {
            swapMenu.addItem(ClosureItem(o.name) { self.store.swapColours(id, o.id) })
        }
        swap.submenu = swapMenu
        m.addItem(swap)

        let gar = NSMenuItem(title: "Garnish", action: nil, keyEquivalent: "")
        let garMenu = NSMenu()
        for g in Garnish.allCases {
            garMenu.addItem(ClosureItem(g.title, checked: cfg?.garnish == g) { self.store.update(id) { $0.garnish = g } })
        }
        gar.submenu = garMenu
        m.addItem(gar)

        let cup = NSMenuItem(title: "Cup shows", action: nil, keyEquivalent: "")
        let cupMenu = NSMenu()
        for c in CupShows.allCases {
            cupMenu.addItem(ClosureItem(c.title, checked: cfg?.cupShows == c) { self.store.update(id) { $0.cupShows = c } })
        }
        cup.submenu = cupMenu
        m.addItem(cup)

        m.addItem(.separator())
        m.addItem(ClosureItem("Hide this glass") { self.store.update(id) { $0.enabled = false } })
        let needsCommand = store.readings[id]?.needsCommand ?? false
        m.addItem(ClosureItem("Provider settings…") { self.store.openProviderSettings(id, focusCommand: needsCommand) })
        return m
    }
}

// MARK: - menu plumbing

final class ClosureItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

/// Catches only right-clicks (and ctrl-clicks) so everything else falls through to the shelf's own gestures.
struct RightClickLayer: NSViewRepresentable {
    var menuFor: (CGPoint) -> NSMenu?
    func makeNSView(context: Context) -> RightClickView {
        let v = RightClickView(); v.menuFor = menuFor; return v
    }
    func updateNSView(_ nsView: RightClickView, context: Context) { nsView.menuFor = menuFor }
}

final class RightClickView: NSView {
    var menuFor: ((CGPoint) -> NSMenu?)?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let e = NSApp.currentEvent else { return nil }
        switch e.type {
        case .rightMouseDown, .rightMouseUp: return self
        case .leftMouseDown where e.modifierFlags.contains(.control): return self
        default: return nil
        }
    }
    override func rightMouseDown(with event: NSEvent) { show(event) }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { show(event) } else { super.mouseDown(with: event) }
    }
    private func show(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let m = menuFor?(p) { NSMenu.popUpContextMenu(m, with: event, for: self) }
    }
}

// MARK: - window access

final class WindowRef { weak var window: NSWindow? }

struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { onWindow(v.window) }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(nsView.window) }
    }
}

// MARK: - the label under each glass, painted into the same Canvas

enum LabelPainter {
    static func draw(_ ctx: GraphicsContext, _ d: GlassDisplay, x: CGFloat, layout: ShelfLayout, showAccounts: Bool,
                     refreshing: Bool, time: Double) {
        let lu = layout.lu
        let compact = layout.compact
        let cream = JColor.cream.color, dim = JColor.dim.color, amber = JColor.amber.color
        var y = layout.labelTop

        // name row: dot + name (+ a tiny spinner while it's being read)
        let nameSize = (compact ? 12.5 : 15.5) * lu
        let nameH = (compact ? 15 : 19) * lu
        let name = ctx.resolve(Text(d.name).font(.system(size: nameSize, weight: .semibold, design: .rounded))
            .foregroundColor(d.state == .missing ? dim : cream))
        let nw = name.measure(in: CGSize(width: 400, height: 60)).width
        let dot = 7 * lu, gap = 5 * lu
        let spin: CGFloat = refreshing ? 12 * lu : 0
        let total = dot + gap + nw + (refreshing ? gap + spin : 0)
        var cx = x - total / 2
        let cy = y + nameH / 2
        ctx.fill(Path(ellipseIn: CGRect(x: cx, y: cy - dot / 2, width: dot, height: dot)), with: .color(d.c1.opacity(d.state == .missing ? 0.35 : 1).color))
        cx += dot + gap
        ctx.draw(name, at: CGPoint(x: cx, y: cy), anchor: .leading)
        if refreshing {
            let sx = cx + nw + gap + spin / 2
            var arc = Path()
            let a0 = Angle.radians(time * 6.0)
            arc.addArc(center: CGPoint(x: sx, y: cy), radius: spin / 2 - 1, startAngle: a0, endAngle: a0 + .radians(4.2), clockwise: false)
            ctx.stroke(arc, with: .color(cream.opacity(0.75)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        y += nameH + (compact ? 0 : 1.5 * lu)

        if d.state == .missing {
            let t = ctx.resolve(Text("not installed").font(.system(size: 11 * lu, design: .monospaced)).foregroundColor(dim.opacity(0.8)))
            ctx.draw(t, at: CGPoint(x: x, y: y + 8 * lu), anchor: .center)
            return
        }

        // big percent
        let pctSize = (compact ? 22 : 37) * lu
        let pctH = (compact ? 26 : 44) * lu
        let pct: Text
        switch d.state {
        case .loading:
            pct = Text("…").font(.system(size: pctSize, weight: .bold, design: .rounded)).foregroundColor(dim)
        case .error:
            pct = Text("—").font(.system(size: pctSize, weight: .bold, design: .rounded)).foregroundColor(dim)
        default:
            let p = Int((d.percentLeft ?? 0).rounded())
            let col: Color = d.state == .low ? amber : (d.state == .empty ? dim : cream)
            let a: Double = d.stale ? 0.65 : 1
            pct = Text("\(p)").font(.system(size: pctSize, weight: .bold, design: .rounded).monospacedDigit()).foregroundColor(col.opacity(a))
                + Text("%").font(.system(size: pctSize * 0.5, weight: .semibold, design: .rounded)).foregroundColor(col.opacity(0.7 * a))
        }
        ctx.draw(ctx.resolve(pct), at: CGPoint(x: x, y: y + pctH / 2), anchor: .center)
        y += pctH + (compact ? 0 : 1.5 * lu)
        if compact { return }

        // captions
        let mono = Font.system(size: 10.5 * lu, design: .monospaced)
        let lineH = 14 * lu
        func line(_ s: String, _ c: Color) {
            ctx.draw(ctx.resolve(Text(s).font(mono).foregroundColor(c)), at: CGPoint(x: x, y: y + lineH / 2), anchor: .center)
            y += lineH
        }
        switch d.state {
        case .loading: line("reading…", dim)
        case .error: line("can't read", amber.opacity(0.9))
        case .empty:
            if let r = d.resetsAt { line("refills in \(Fmt.countdown(to: r))", cream.opacity(0.78)) }
        default:
            if let r = d.resetsAt { line("refills in \(Fmt.countdown(to: r))", dim) } else { line("left", dim) }
        }
        if d.stale, let ago = d.lastReadAgo { line("last read \(ago)", amber.opacity(0.85)) }
        if showAccounts, d.account != nil || d.plan != nil {
            let text = [d.account, d.plan].compactMap { $0 }.joined(separator: " · ")
            let t = ctx.resolve(Text(text).font(.system(size: 9.5 * lu, design: .monospaced)).foregroundColor(cream.opacity(0.8)))
            let sz = t.measure(in: CGSize(width: layout.slotW - 12, height: 40))
            let w = min(sz.width, layout.slotW - 22 * lu) + 16 * lu, h = sz.height + 5 * lu
            let r = CGRect(x: x - w / 2, y: y + 3 * lu, width: w, height: h)
            ctx.fill(Path(roundedRect: r, cornerRadius: h / 2), with: .color(.white.opacity(0.08)))
            ctx.stroke(Path(roundedRect: r, cornerRadius: h / 2), with: .color(.white.opacity(0.10)), lineWidth: 0.7)
            ctx.draw(t, at: CGPoint(x: x, y: r.midY), anchor: .center)
        }
    }
}
