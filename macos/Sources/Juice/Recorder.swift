import SwiftUI
import AppKit

/// Film footage from the real views and physics, one frame at a time (no screen recording needed).
///
///     JUICE_DEMO=1 JUICE_RECORD=/out/dir JUICE_RECORD_SCRIPT=/path/script.txt Juice
///
/// Optional: JUICE_RECORD_SECONDS (default: last cue + 2), JUICE_RECORD_FPS (60), JUICE_RECORD_SIZE (1280x760),
/// JUICE_RECORD_SCALE (2), JUICE_RECORD_ONLY=<id> (one glass), JUICE_RECORD_WARMUP (seconds simulated first, 3).
/// Writes frame-00000.jpg … into the folder.
///
/// Script: one cue per line, `<seconds> <action> [args…]`, `#` comments. Actions:
///   slosh <id> · wobble <id> · select <id> · deselect · hover <id> · unhover
///   drag <id> <dx> <seconds> [hold]   (eased; released at the end unless `hold`)
///   fling <id> <dx> <seconds>          (fast drag, released moving)
///   shake <id> <seconds>               (back-and-forth drag)
///   set <id> <percentLeft>             (new reading: drains, or pours when it rises)
///   pour <id> · swap <a> <b> · label <text…> · accounts on|off
@MainActor
enum Recorder {
    struct Drag { var id: String; var from: CGPoint; var dx: CGFloat; var start: Double; var dur: Double
                  var hold: Bool; var shake: Bool; var fling: Bool }

    static func runIfRequested() -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["JUICE_RECORD"] else { return false }
        let store = AppModel.store
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        var cues: [(Double, [String])] = []
        if let path = env["JUICE_RECORD_SCRIPT"], let text = try? String(contentsOfFile: path, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let l = line.split(separator: "#", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
                let parts = l.split(separator: " ").map(String.init)
                if parts.count >= 2, let t = Double(parts[0]) { cues.append((t, Array(parts.dropFirst()))) }
            }
        }
        cues.sort { $0.0 < $1.0 }
        let fps = Double(env["JUICE_RECORD_FPS"] ?? "") ?? 60
        let seconds = Double(env["JUICE_RECORD_SECONDS"] ?? "") ?? ((cues.last?.0 ?? 0) + 2)
        var size = CGSize(width: 1280, height: 760)
        if let s = env["JUICE_RECORD_SIZE"]?.split(separator: "x"), s.count == 2, let w = Double(s[0]), let h = Double(s[1]) {
            size = CGSize(width: w, height: h)
        }
        let scale = CGFloat(Double(env["JUICE_RECORD_SCALE"] ?? "") ?? 2)
        let only = env["JUICE_RECORD_ONLY"]
        let warmup = Double(env["JUICE_RECORD_WARMUP"] ?? "") ?? 3

        let physics = ShelfPhysics()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        func root(_ t: Double) -> AnyView {
            if let only {
                return AnyView(ShelfView(store: store, physics: physics, compact: false, fixedTime: t, onlyID: only)
                    .frame(width: size.width, height: size.height).preferredColorScheme(.dark))
            }
            return AnyView(MainView(store: store, externalPhysics: physics, fixedTime: t)
                .frame(width: size.width, height: size.height).preferredColorScheme(.dark))
        }
        let host = NSHostingView(rootView: root(0))
        host.frame = NSRect(origin: .zero, size: size)
        let win = SnapshotWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(JColor.ink.color)
        win.contentView = host
        win.orderFrontRegardless()
        let settle = Date().addingTimeInterval(0.8)
        while Date() < settle { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }

        func draw(_ t: Double) -> NSBitmapImageRep? {
            host.rootView = root(t)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(mode: .default, before: Date())
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }

        // Warm up so bubbles and waves are already going on frame 0.
        let dt = 1.0 / fps
        var t = 0.0
        while t < warmup { _ = draw(t); t += 1.0 / 20 }
        let t0 = t

        var drag: Drag?
        var next = 0
        let frames = Int(seconds * fps)
        let w = Int(size.width * scale), h = Int(size.height * scale)
        for i in 0..<frames {
            let local = Double(i) * dt
            let now = t0 + local
            while next < cues.count && cues[next].0 <= local + 1e-9 {
                apply(cues[next].1, store: store, physics: physics, now: now, drag: &drag)
                next += 1
            }
            if var d = drag {
                let p = min(1, (now - d.start) / max(d.dur, 1e-3))
                let x: CGFloat
                if d.shake {
                    x = d.from.x + CGFloat(sin(p * .pi * 6)) * 70 * (1 - CGFloat(p) * 0.3)
                } else if d.fling {
                    x = d.from.x + d.dx * CGFloat(p * p)       // accelerating: let go while still moving fast
                } else {
                    x = d.from.x + d.dx * CGFloat(smoothstep(0, 1, p))
                }
                physics.touchMoved(to: CGPoint(x: x, y: d.from.y))
                if p >= 1 {
                    if !d.hold { _ = physics.touchEnded(at: CGPoint(x: x, y: d.from.y)) }
                    d.dur = 0
                    drag = nil
                } else { drag = d }
            }
            guard let rep = draw(now) else { continue }
            let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            if let out {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
                rep.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
                NSGraphicsContext.restoreGraphicsState()
                let data = out.representation(using: .jpeg, properties: [.compressionFactor: 0.93])
                try? data?.write(to: URL(fileURLWithPath: String(format: "%@/frame-%05d.jpg", dir, i)))
            }
            if i % 60 == 0 { print("frame \(i)/\(frames)") }
        }
        win.close()
        print("recorded \(frames) frames to \(dir)")
        return true
    }

    static func apply(_ c: [String], store: JuiceStore, physics: ShelfPhysics, now: Double, drag: inout Drag?) {
        let a = c[0], args = Array(c.dropFirst())
        func point(_ id: String) -> CGPoint? {
            guard let b = physics.body(id) else { return nil }
            return CGPoint(x: b.x, y: physics.layout.baseY - 40 * physics.layout.u)
        }
        switch a {
        case "slosh": if let id = args.first { physics.slosh(id) }
        case "wobble": if let id = args.first { physics.wobble(id) }
        case "select": if let id = args.first { physics.wobble(id); physics.slosh(id); store.selectedID = id }
        case "deselect": store.selectedID = nil
        case "hover":
            if let id = args.first, let p = point(id) { physics.hover(at: CGPoint(x: p.x + 10, y: p.y - 20 * physics.layout.u)) }
        case "unhover": physics.hover(at: nil)
        case "drag", "fling", "shake":
            guard let id = args.first, let p = point(id) else { return }
            let dx = CGFloat(a == "shake" ? 0 : Double(args.count > 1 ? args[1] : "0") ?? 0)
            let dur = Double(args.count > (a == "shake" ? 1 : 2) ? args[a == "shake" ? 1 : 2] : "0.6") ?? 0.6
            physics.advance(to: now)
            physics.touchBegan(at: p)
            physics.touchMoved(to: CGPoint(x: p.x + 4, y: p.y))
            drag = Drag(id: id, from: CGPoint(x: p.x + 4, y: p.y), dx: dx, start: now, dur: dur,
                        hold: args.contains("hold"), shake: a == "shake", fling: a == "fling")
        case "set":
            if args.count >= 2, let left = Double(args[1]) { store.debugSetLevel(args[0], percentLeft: left) }
        case "pour": if let id = args.first { store.shelfEvents.append(.refreshed(id)) }
        case "swap": if args.count >= 2 { store.swapColours(args[0], args[1]) }
        case "label": store.config.emptyText = args.joined(separator: " ")
        case "accounts": store.config.showAccounts = args.first == "on"
        default: print("unknown cue: \(c.joined(separator: " "))")
        }
    }
}
