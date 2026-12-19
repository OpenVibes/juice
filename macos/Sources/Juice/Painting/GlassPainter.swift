import SwiftUI

/// A burst of bubbles (a fizz from the bottom) or splash droplets (from the surface), derived from `born` + `seed`.
struct Burst: Equatable {
    enum Kind { case fizz, splash }
    var kind: Kind
    var born: Double
    var seed: UInt64
    var x: CGFloat       // nominal-local x of the origin
    var count: Int
}

/// Everything the painter needs to draw one glass at one instant.
struct GlassFrame {
    var id: String
    var state: GlassState
    var c1: JColor
    var c2: JColor?
    var garnish: Garnish
    var emptyText: String
    var x: CGFloat = 0                // shelf x of the glass centre
    var baseY: CGFloat = 0            // shelf y of the glass bottom
    var u: CGFloat = 1                // nominal → points
    var tilt: CGFloat = 0             // radians, clockwise positive
    var lift: CGFloat = 0             // 0...1 (hover)
    var surf: CGFloat = 0             // surface angle in world frame (radians, clockwise positive)
    var slosh: CGFloat = 0            // extra wave amplitude in nominal points
    var foam: CGFloat = 0             // 0...1
    var level: CGFloat = 0            // displayed fill 0...1
    var ripple: CGFloat = 0           // hover ripple strength 0...1
    var hoverX: CGFloat?              // pointer x in nominal-local units
    var pour: CGFloat?                // 0...1 progress of the pour stream
    var pourC1: JColor?
    var pourC2: JColor?
    var rimGlow: CGFloat = 0
    var strawWiggle: CGFloat = 0
    var tipped: CGFloat = 0           // 0 upright straw ... 1 drooping over the rim
    var bursts: [Burst] = []
    var selected: Bool = false
    var targetGlow: CGFloat = 0       // 0...1: this glass is a swap target
    var dim: CGFloat = 1              // stale readings are drawn dimmer
    var low: Bool = false
    var time: Double = 0
    var animated: Bool = true
}

enum GlassPainter {
    enum Mode { case full, reflection, mini }

    // MARK: entry

    static func draw(_ f: GlassFrame, in ctx: GraphicsContext, mode: Mode = .full) {
        if f.state == .missing { drawGhost(f, in: ctx, mode: mode); return }

        var g = ctx
        if mode != .reflection { drawContactShadow(f, in: &g) }
        g.translateBy(x: f.x, y: f.baseY - f.lift * 4.5 * f.u)
        g.scaleBy(x: f.u, y: f.u)
        g.rotate(by: .radians(Double(f.tilt)))

        let H = GlassGeo.H, baseT = GlassGeo.baseT
        let frosted = f.state == .error
        let empty = f.state == .empty
        // a glass that was never read shows no juice: a made-up level would look like a real one
        let hasLiquid = !empty && !frosted && f.level > 0.004 && f.state != .loading

        // 0. faint body of the glass
        g.fill(GlassGeo.outerPath, with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.018), Color.white.opacity(0.06)]),
            startPoint: CGPoint(x: -GlassGeo.wt, y: 0), endPoint: CGPoint(x: GlassGeo.wt, y: 0)))

        // 1. back rim
        g.stroke(GlassGeo.arc(cx: 0, cy: -H, rx: GlassGeo.wt, ry: GlassGeo.rimRy, from: .pi, to: 2 * .pi),
                 with: .color(.white.opacity(0.34)), lineWidth: 1.6)

        // geometry of the surface, shared by the straw and the liquid
        let surface = hasLiquid ? Surface(f) : nil

        // 2. straw (behind the juice)
        drawStraw(f, in: g, surface: surface, phase: 0)

        // 3. liquid
        if let s = surface {
            drawLiquid(f, s, in: g, mode: mode, frosted: frosted)
            drawStraw(f, in: g, surface: s, phase: 1)
        }

        // 4. empty-glass details (film, drops)
        if empty { drawResidue(f, in: g) }

        // 5. pour stream
        if let p = f.pour, mode != .reflection { drawPour(f, progress: p, surface: surface, in: g) }

        // 6. front of the glass
        drawGlassFront(f, in: g, frosted: frosted, liquid: hasLiquid)

        // 7. stickers
        if mode == .full {
            if empty { drawSticker(f, in: g) }
            else if frosted { drawQuestion(f, in: g) }
        }

        // 8. garnish
        if f.garnish != .none {
            var gg = g
            gg.translateBy(x: -GlassGeo.wt + 16, y: -H + 2)
            gg.rotate(by: .radians(-0.1))
            GarnishArt.draw(f.garnish, in: gg, time: f.animated ? f.time : 0)
        }
    }

    // MARK: ground

    static func drawContactShadow(_ f: GlassFrame, in g: inout GraphicsContext) {
        var s = g
        s.translateBy(x: f.x, y: f.baseY + 3 * f.u)
        let spread = 1 + f.lift * 0.16
        s.scaleBy(x: spread, y: 0.17 * spread)
        let r = (GlassGeo.wb + 20) * f.u
        let a = 0.62 - f.lift * 0.16
        s.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
               with: .radialGradient(Gradient(colors: [Color.black.opacity(a), Color.black.opacity(a * 0.5), Color.black.opacity(0)]),
                                     center: .zero, startRadius: r * 0.15, endRadius: r))
        if f.selected {
            var ring = g
            ring.translateBy(x: f.x, y: f.baseY + 5 * f.u)
            ring.scaleBy(x: 1, y: 0.17)
            let rr = (GlassGeo.wb + 26) * f.u
            ring.stroke(Path(ellipseIn: CGRect(x: -rr, y: -rr, width: 2 * rr, height: 2 * rr)),
                        with: .color(f.c1.lighter(0.25).opacity(0.85).color), lineWidth: 7)
        }
        if f.targetGlow > 0.01 {
            var ring = g
            ring.translateBy(x: f.x, y: f.baseY + 5 * f.u)
            ring.scaleBy(x: 1, y: 0.17)
            let rr = (GlassGeo.wb + 30) * f.u
            ring.stroke(Path(ellipseIn: CGRect(x: -rr, y: -rr, width: 2 * rr, height: 2 * rr)),
                        with: .color(JColor.mint.opacity(Double(f.targetGlow)).color), lineWidth: 12)
        }
    }

    // MARK: surface geometry

    struct Surface {
        var yL: CGFloat
        var hw: CGFloat
        var ry: CGFloat
        var front: [CGPoint]
        var back: [CGPoint]
        var phiLocal: CGFloat

        init(_ f: GlassFrame) {
            let floorY = -GlassGeo.baseT
            let lvl = f.level.clamped(0, 1)
            yL = floorY - lvl * (GlassGeo.H - GlassGeo.baseT - 15)
            hw = GlassGeo.innerHW(yL)
            ry = max(1.6, hw * 0.118)
            phiLocal = (f.surf - f.tilt).clamped(-0.62, 0.62)
            let n = 46
            let ext = hw + 8
            let ampScale = f.animated ? min(1, f.level * 7) : 0
            let idle: CGFloat = f.animated ? 1.15 : 0
            func wave(_ x: CGFloat) -> CGFloat {
                let t = CGFloat(f.time)
                var w = idle * ampScale * (sin(x * 0.085 + t * 1.9) + 0.65 * sin(x * 0.147 - t * 2.7 + 1.3))
                w += f.slosh * ampScale * 0.85 * sin(x * 0.062 + t * 5.4) * (0.55 + 0.45 * cos(x * 0.03))
                if let hx = f.hoverX, f.ripple > 0.01 {
                    let d = x - hx
                    w += f.ripple * 2.1 * exp(-d * d / (2 * 24 * 24)) * sin(abs(d) * 0.33 - t * 9.5)
                }
                return w
            }
            var fr: [CGPoint] = [], bk: [CGPoint] = []
            let c = CGPoint(x: 0, y: yL)
            for i in 0...n {
                let x = -ext + 2 * ext * CGFloat(i) / CGFloat(n)
                let uu = min(1, abs(x) / hw)
                let e = sqrt(max(0, 1 - uu * uu))
                let w = wave(x)
                fr.append(rotate(CGPoint(x: x, y: yL + ry * e + w), about: c, by: phiLocal))
                bk.append(rotate(CGPoint(x: x, y: yL - ry * e + w * 0.8), about: c, by: phiLocal))
            }
            front = fr; back = bk
        }

        var bodyPath: Path {
            var p = Path()
            p.move(to: front[0])
            for pt in front.dropFirst() { p.addLine(to: pt) }
            p.addLine(to: CGPoint(x: front.last!.x + 30, y: 60))
            p.addLine(to: CGPoint(x: front[0].x - 30, y: 60))
            p.closeSubpath()
            return p
        }
        var facePath: Path {
            var p = Path()
            p.move(to: back[0])
            for pt in back.dropFirst() { p.addLine(to: pt) }
            for pt in front.reversed() { p.addLine(to: pt) }
            p.closeSubpath()
            return p
        }
        var frontCurve: Path {
            var p = Path(); p.move(to: front[0]); for pt in front.dropFirst() { p.addLine(to: pt) }; return p
        }
        var backCurve: Path {
            var p = Path(); p.move(to: back[0]); for pt in back.dropFirst() { p.addLine(to: pt) }; return p
        }
        var bandPath: Path {
            var p = Path()
            p.move(to: front[0])
            for pt in front.dropFirst() { p.addLine(to: pt) }
            for pt in front.reversed() { p.addLine(to: CGPoint(x: pt.x, y: pt.y + 7)) }
            p.closeSubpath()
            return p
        }
        /// y of the surface (front edge) at x, for placing things on it.
        func frontY(at x: CGFloat) -> CGFloat {
            guard let i = front.firstIndex(where: { $0.x >= x }) else { return front.last!.y }
            return front[i].y
        }
    }

    // MARK: liquid

    static func liquidColours(_ f: GlassFrame) -> (top: JColor, bottom: JColor) {
        let dimAmount = f.low ? 0.20 : 0
        let top = (f.c2 ?? f.c1.lighter(0.06)).darker(dimAmount)
        let bottom = (f.c2 != nil ? f.c1 : f.c1.darker(0.14)).darker(dimAmount)
        return (top, bottom)
    }

    static func drawLiquid(_ f: GlassFrame, _ s: Surface, in g0: GraphicsContext, mode: Mode, frosted: Bool) {
        var g = g0
        g.clip(to: GlassGeo.innerPath)
        let (top, bottom) = liquidColours(f)
        let body = s.bodyPath
        let alpha = Double(f.dim) * (frosted ? 0.55 : 1)

        func paint(_ g: GraphicsContext) {
            var l = g
            l.opacity = alpha
            if f.c2 != nil {
                l.fill(body, with: .linearGradient(Gradient(stops: [
                    .init(color: top.color, location: 0),
                    .init(color: top.color, location: 0.30),
                    .init(color: top.mix(bottom, 0.5).color, location: 0.50),
                    .init(color: bottom.color, location: 0.72),
                    .init(color: bottom.darker(0.12).color, location: 1),
                ]), startPoint: CGPoint(x: 0, y: s.yL - 6), endPoint: CGPoint(x: 0, y: -GlassGeo.baseT)))
            } else {
                l.fill(body, with: .linearGradient(Gradient(stops: [
                    .init(color: top.color, location: 0),
                    .init(color: f.c1.darker(f.low ? 0.2 : 0.02).color, location: 0.35),
                    .init(color: bottom.color, location: 1),
                ]), startPoint: CGPoint(x: 0, y: s.yL - 6), endPoint: CGPoint(x: 0, y: -GlassGeo.baseT)))
            }
            // cylindrical shading
            l.fill(body, with: .linearGradient(Gradient(stops: [
                .init(color: Color.black.opacity(0.34), location: 0),
                .init(color: Color.black.opacity(0.0), location: 0.28),
                .init(color: Color.white.opacity(0.06), location: 0.42),
                .init(color: Color.black.opacity(0.0), location: 0.62),
                .init(color: Color.black.opacity(0.30), location: 1),
            ]), startPoint: CGPoint(x: -GlassGeo.wt, y: 0), endPoint: CGPoint(x: GlassGeo.wt, y: 0)))
            // soft light from the surface
            l.fill(s.bandPath, with: .linearGradient(Gradient(colors: [Color.white.opacity(0.17), Color.white.opacity(0)]),
                                                     startPoint: CGPoint(x: 0, y: s.yL), endPoint: CGPoint(x: 0, y: s.yL + s.ry + 8)))
            // top face
            let faceColor = (f.c2 ?? f.c1).lighter(f.low ? 0.14 : 0.2).darker(f.low ? 0.12 : 0)
            l.fill(s.facePath, with: .linearGradient(Gradient(colors: [faceColor.lighter(0.08).color, faceColor.darker(0.10).color]),
                                                     startPoint: CGPoint(x: 0, y: s.yL - s.ry), endPoint: CGPoint(x: 0, y: s.yL + s.ry)))
            // glint on the face
            var glint = l
            glint.translateBy(x: -s.hw * 0.28, y: s.yL - s.ry * 0.25)
            glint.rotate(by: .radians(Double(s.phiLocal)))
            glint.fill(Path(ellipseIn: CGRect(x: -s.hw * 0.34, y: -s.ry * 0.28, width: s.hw * 0.68, height: s.ry * 0.5)),
                       with: .color(.white.opacity(0.17)))
            l.stroke(s.backCurve, with: .color(.white.opacity(0.14)), lineWidth: 1)
            l.stroke(s.frontCurve, with: .color(.white.opacity(0.55)), lineWidth: 1.3)
        }

        if frosted {
            g.drawLayer { layer in
                layer.addFilter(.blur(radius: 4.5))
                paint(layer)
            }
        } else {
            paint(g)
        }
        guard mode == .full, !frosted else { return }

        // inside the liquid
        var inside = g
        inside.clip(to: body)
        let floorY = -GlassGeo.baseT
        let seed = Hash.seed(f.id)
        let t = f.animated ? f.time : 3.3
        let travel = max(8, floorY - s.yL - 2)
        let lvl = Double(f.level)

        // bubbles
        let nb = Int(4 + lvl * 15)
        for k in 0..<nb {
            let sp = 15 + 22 * Hash.h01(seed, k * 4 + 1)
            let ph = Hash.h01(seed, k * 4 + 2)
            let r = 1.1 + 2.3 * Hash.h01(seed, k * 4 + 3)
            let xf = Hash.h01(seed, k * 4 + 4) * 2 - 1
            let d = (t * sp + ph * Double(travel)).truncatingRemainder(dividingBy: Double(travel))
            let y = floorY - 3 - CGFloat(d)
            let wob = CGFloat(sin(t * 1.7 + Double(k))) * 1.6
            let hwAt = GlassGeo.innerHW(y) - r - 3
            let x = CGFloat(xf) * hwAt * 0.92 + wob
            let fade = min(1, (y - s.yL) / 7) * min(1, Double(floorY - y) / 5 + 0.2)
            if fade <= 0.02 { continue }
            let rect = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
            inside.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.10 * fade)))
            inside.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.55 * fade)), lineWidth: 0.7)
            inside.fill(Path(ellipseIn: CGRect(x: x - r * 0.55, y: y - r * 0.6, width: r * 0.5, height: r * 0.5)), with: .color(.white.opacity(0.7 * fade)))
        }
        // pulp flecks
        let lightC = f.c1.lighter(0.4)
        for k in 0..<7 {
            let sp = 0.012 + 0.02 * Hash.h01(seed, 900 + k)
            let ph = Hash.h01(seed, 910 + k)
            let fr = (t * sp + ph).truncatingRemainder(dividingBy: 1)
            let y = floorY - 6 - CGFloat(fr) * (travel - 8)
            let xx = CGFloat(sin(t * 0.21 * (0.6 + Hash.h01(seed, 920 + k)) + Double(k) * 1.7)) * (GlassGeo.innerHW(y) - 12)
            let a = sin(fr * .pi) * 0.32
            inside.fill(Path(ellipseIn: CGRect(x: xx - 2.4, y: y - 1.1, width: 4.8, height: 2.2)), with: .color(lightC.opacity(a).color))
        }
        // foam from shaking
        if f.foam > 0.02 {
            for k in 0..<Int(10 + 26 * f.foam) {
                let u0 = Hash.h01(seed, 500 + k) * 2 - 1
                let x = CGFloat(u0) * (s.hw - 4)
                let y = s.frontY(at: x) + CGFloat(Hash.h01(seed, 600 + k)) * 6 * f.foam - 1
                let r = CGFloat(1 + 2.8 * Hash.h01(seed, 700 + k)) * (0.5 + 0.5 * f.foam)
                inside.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.55 * Double(f.foam))))
            }
        }
        // click fizz
        for b in f.bursts where b.kind == .fizz {
            let tau = t - b.born
            if tau < 0 || tau > 1.5 { continue }
            for k in 0..<b.count {
                let vy = 70 + 110 * Hash.h01(b.seed, k * 3 + 1)
                let xx = b.x + CGFloat(Hash.h01(b.seed, k * 3 + 2) * 2 - 1) * (s.hw * 0.7)
                let delay = Hash.h01(b.seed, k * 3 + 3) * 0.25
                let ta = tau - delay
                if ta < 0 { continue }
                let y = floorY - 6 - CGFloat(vy * ta)
                if y < s.yL - 1 { continue }
                let r = CGFloat(1.2 + 2.0 * Hash.h01(b.seed, k * 3 + 4))
                inside.stroke(Path(ellipseIn: CGRect(x: xx - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.7)), lineWidth: 0.8)
                inside.fill(Path(ellipseIn: CGRect(x: xx - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.12)))
            }
        }
        // splash droplets (above the surface, so use the unclipped-by-body context)
        for b in f.bursts where b.kind == .splash {
            let tau = t - b.born
            if tau < 0 || tau > 0.9 { continue }
            for k in 0..<b.count {
                let vx = (Hash.h01(b.seed, k * 3 + 1) * 2 - 1) * 55
                let vy = 95 + 120 * Hash.h01(b.seed, k * 3 + 2)
                let x = b.x + CGFloat(vx * tau)
                let y = s.yL - CGFloat(vy * tau - 0.5 * 560 * tau * tau)
                if y > s.yL + 1 { continue }
                let r = CGFloat(1.2 + 1.8 * Hash.h01(b.seed, k * 3 + 3)) * CGFloat(1 - tau / 1.2)
                g.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(f.c1.lighter(0.3).color))
            }
        }
    }

    // MARK: straw

    struct StrawGeo {
        var p0: CGPoint, p1: CGPoint, p2: CGPoint
        init(_ f: GlassFrame) {
            let a = CGFloat(0.34) + f.strawWiggle
            p0 = CGPoint(x: -29, y: -GlassGeo.baseT - 3)
            let len1 = (GlassGeo.H + 16 - GlassGeo.baseT - 3) / cos(a)
            p1 = CGPoint(x: p0.x + len1 * sin(a), y: p0.y - len1 * cos(a))
            let bend = 0.56 + (1.78 - 0.56) * f.tipped
            let b = a + bend
            let len2: CGFloat = 31
            p2 = CGPoint(x: p1.x + len2 * sin(b), y: p1.y - len2 * cos(b))
        }
    }

    static func drawStripedSegment(_ g0: GraphicsContext, from a: CGPoint, to b: CGPoint, width w: CGFloat, c: JColor, alpha: Double = 1) {
        var g = g0
        g.opacity = alpha
        let dx = b.x - a.x, dy = b.y - a.y
        let len = sqrt(dx * dx + dy * dy)
        g.translateBy(x: a.x, y: a.y)
        g.rotate(by: .radians(Double(atan2(dy, dx))))
        let capsule = Path(roundedRect: CGRect(x: -w / 2, y: -w / 2, width: len + w, height: w), cornerRadius: w / 2)
        g.fill(capsule.offsetBy(dx: 0, dy: 1.2), with: .color(.black.opacity(0.18)))
        g.clip(to: capsule)
        g.fill(capsule, with: .color(JColor(hex: "#F7F0EC").color))
        let period: CGFloat = 13
        var x: CGFloat = -w - period
        while x < len + w {
            var s = Path()
            s.move(to: CGPoint(x: x, y: -w / 2)); s.addLine(to: CGPoint(x: x + period / 2, y: -w / 2))
            s.addLine(to: CGPoint(x: x + period / 2 + w * 0.7, y: w / 2)); s.addLine(to: CGPoint(x: x + w * 0.7, y: w / 2))
            s.closeSubpath()
            g.fill(s, with: .color(c.color))
            x += period
        }
        // cylinder shading
        g.fill(capsule, with: .linearGradient(Gradient(colors: [Color.white.opacity(0.38), Color.white.opacity(0.0), Color.black.opacity(0.22)]),
                                              startPoint: CGPoint(x: 0, y: -w / 2), endPoint: CGPoint(x: 0, y: w / 2)))
    }

    /// phase 0: the whole straw behind the juice; phase 1: the submerged part again, seen through the juice.
    static func drawStraw(_ f: GlassFrame, in g0: GraphicsContext, surface: Surface?, phase: Int) {
        let sg = StrawGeo(f)
        let c = f.c1.lighter(0.08).opacity(1)
        let strawColor = f.state == .error ? c.mix(JColor(hex: "#9A8F92"), 0.5) : c
        if phase == 0 {
            drawStripedSegment(g0, from: sg.p0, to: sg.p1, width: 7.6, c: strawColor, alpha: Double(f.dim))
            drawStripedSegment(g0, from: sg.p1, to: sg.p2, width: 7.6, c: strawColor, alpha: Double(f.dim))
            // elbow
            var g = g0
            g.opacity = Double(f.dim)
            g.fill(Path(ellipseIn: CGRect(x: sg.p1.x - 4.2, y: sg.p1.y - 4.2, width: 8.4, height: 8.4)), with: .color(strawColor.darker(0.08).color))
        } else if let s = surface {
            var g = g0
            g.clip(to: GlassGeo.innerPath)
            g.clip(to: s.bodyPath)
            g.translateBy(x: -2.2, y: 0)
            drawStripedSegment(g, from: sg.p0, to: sg.p1, width: 7.6, c: strawColor, alpha: 0.34 * Double(f.dim))
        }
    }

    // MARK: pour

    static func drawPour(_ f: GlassFrame, progress p: CGFloat, surface: Surface?, in g: GraphicsContext) {
        let env = CGFloat(smoothstep(0, 0.16, Double(p)) * (1 - smoothstep(0.70, 1, Double(p))))
        if env < 0.01 { return }
        let t = CGFloat(f.time)
        let c = (f.pourC2 ?? f.pourC1 ?? f.c2 ?? f.c1)
        let cLow = f.pourC1 ?? f.c1
        let xs: CGFloat = 4
        let yTop: CGFloat = -GlassGeo.H - 260
        let yEnd = (surface?.yL ?? -GlassGeo.baseT) + 1
        // the stream arrives from the top: its front edge falls in the first 0.16
        let fall = CGFloat(smoothstep(0, 0.16, Double(p)))
        let yFront = yTop + (yEnd - yTop) * fall
        var left: [CGPoint] = [], right: [CGPoint] = []
        let steps = 40
        for i in 0...steps {
            let y = yTop + (yFront - yTop) * CGFloat(i) / CGFloat(steps)
            let wob = sin(y * 0.07 - t * 13) * 2.0 * env
            let w = (4.2 + 2.6 * sin(y * 0.17 + t * 17) * 0.35) * env + 1.2 * env
            left.append(CGPoint(x: xs + wob - w, y: y)); right.append(CGPoint(x: xs + wob + w, y: y))
        }
        var path = Path()
        path.move(to: left[0])
        for q in left.dropFirst() { path.addLine(to: q) }
        for q in right.reversed() { path.addLine(to: q) }
        path.closeSubpath()
        g.fill(path, with: .linearGradient(Gradient(colors: [cLow.lighter(0.18).color, c.lighter(0.18).color]),
                                           startPoint: CGPoint(x: 0, y: yTop), endPoint: CGPoint(x: 0, y: yEnd)))
        var hl = Path()
        hl.move(to: CGPoint(x: left[0].x + 2, y: left[0].y))
        for q in left.dropFirst() { hl.addLine(to: CGPoint(x: q.x + 1.8, y: q.y)) }
        g.stroke(hl, with: .color(.white.opacity(0.38)), lineWidth: 1.4)
        // impact ring
        if fall > 0.95 {
            let rr = 5 + 22 * CGFloat(smoothstep(0.1, 0.9, Double(p)))
            let ring = Path(ellipseIn: CGRect(x: xs - rr, y: yEnd - rr * 0.22, width: rr * 2, height: rr * 0.44))
            g.stroke(ring, with: .color(.white.opacity(0.45 * Double(env))), lineWidth: 1.2)
        }
    }

    // MARK: glass front

    static func drawGlassFront(_ f: GlassFrame, in g: GraphicsContext, frosted: Bool, liquid: Bool) {
        let H = GlassGeo.H, baseT = GlassGeo.baseT, wall = GlassGeo.wall

        // walls + heavy base: the ring between outer and inner outlines
        var ring = GlassGeo.outerPath
        ring.addPath(GlassGeo.innerPath)
        g.fill(ring, with: .linearGradient(
            Gradient(stops: [
                .init(color: .white.opacity(0.30), location: 0),
                .init(color: .white.opacity(0.14), location: 0.5),
                .init(color: .white.opacity(0.20), location: 1),
            ]), startPoint: CGPoint(x: 0, y: -H), endPoint: CGPoint(x: 0, y: 0)), style: FillStyle(eoFill: true))

        // the heavy base catches the juice colour
        var baseRect = Path()
        baseRect.addPath(GlassGeo.trapezoid(topY: -baseT, topHW: GlassGeo.innerHW(-baseT), bottomY: 0, bottomHW: GlassGeo.wb - 1, radius: GlassGeo.corner - 2))
        if liquid {
            var b = g
            b.clip(to: baseRect)
            let (top, bottom) = liquidColours(f)
            b.fill(baseRect, with: .linearGradient(Gradient(colors: [top.opacity(0.46).color, bottom.opacity(0.16).color]),
                                                   startPoint: CGPoint(x: 0, y: -baseT), endPoint: CGPoint(x: 0, y: 0)))
            b.fill(Path(ellipseIn: CGRect(x: -GlassGeo.wb * 0.55, y: -baseT * 0.78, width: GlassGeo.wb * 1.1, height: baseT * 0.5)),
                   with: .color(top.lighter(0.3).opacity(0.38).color))
        }
        // inner floor line + bottom edge
        var floorLine = Path()
        floorLine.move(to: CGPoint(x: -GlassGeo.innerHW(-baseT) + 8, y: -baseT))
        floorLine.addLine(to: CGPoint(x: GlassGeo.innerHW(-baseT) - 8, y: -baseT))
        g.stroke(floorLine, with: .color(.white.opacity(0.42)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        var bottomLine = Path()
        bottomLine.move(to: CGPoint(x: -GlassGeo.wb + 14, y: -2.2)); bottomLine.addLine(to: CGPoint(x: GlassGeo.wb - 14, y: -2.2))
        g.stroke(bottomLine, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))

        // outlines
        g.stroke(GlassGeo.outerPath, with: .linearGradient(
            Gradient(colors: [.white.opacity(0.62), .white.opacity(0.30), .white.opacity(0.50)]),
            startPoint: CGPoint(x: -GlassGeo.wt, y: 0), endPoint: CGPoint(x: GlassGeo.wt, y: 0)), lineWidth: 1.5)
        g.stroke(GlassGeo.innerPath, with: .color(.white.opacity(0.13)), lineWidth: 1)

        // shine streaks
        func streak(offset: CGFloat, width: CGFloat, y0: CGFloat, y1: CGFloat, alpha: Double, side: CGFloat) {
            var p = Path()
            let xa0 = side * (GlassGeo.outerHW(y0) - wall - offset), xa1 = side * (GlassGeo.outerHW(y1) - wall - offset)
            p.move(to: CGPoint(x: xa0, y: y0))
            p.addLine(to: CGPoint(x: xa0 - side * width * 0.7, y: y0))
            p.addLine(to: CGPoint(x: xa1 - side * width, y: y1))
            p.addLine(to: CGPoint(x: xa1, y: y1))
            p.closeSubpath()
            g.fill(p, with: .linearGradient(Gradient(colors: [.white.opacity(alpha), .white.opacity(alpha * 0.25), .white.opacity(0)]),
                                            startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y1)))
        }
        streak(offset: 5, width: 9, y0: -H + 26, y1: -baseT - 16, alpha: 0.34, side: -1)
        streak(offset: 17, width: 3.4, y0: -H + 34, y1: -baseT - 60, alpha: 0.20, side: -1)
        streak(offset: 6, width: 4.2, y0: -H + 40, y1: -baseT - 26, alpha: 0.15, side: 1)

        // rim lip + front rim
        let rx = GlassGeo.wt, ry = GlassGeo.rimRy
        var lip = GlassGeo.ellipse(cx: 0, cy: -H, rx: rx, ry: ry)
        lip.addPath(GlassGeo.ellipse(cx: 0, cy: -H, rx: rx - wall, ry: ry - 2.0))
        g.fill(lip, with: .color(.white.opacity(0.20)), style: FillStyle(eoFill: true))
        g.stroke(GlassGeo.arc(cx: 0, cy: -H, rx: rx - wall, ry: ry - 2.0, from: 0, to: .pi), with: .color(.white.opacity(0.28)), lineWidth: 1)
        g.stroke(GlassGeo.arc(cx: 0, cy: -H, rx: rx, ry: ry, from: 0, to: .pi), with: .color(.white.opacity(0.86)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        // rim sparkle
        g.fill(Path(ellipseIn: CGRect(x: -rx * 0.62 - 3, y: -H + ry * 0.74 - 1, width: 9, height: 2.4)), with: .color(.white.opacity(0.55)))

        // refill highlight on the rim
        if f.rimGlow > 0.01 {
            let a = Double(f.rimGlow)
            g.stroke(GlassGeo.ellipse(cx: 0, cy: -H, rx: rx, ry: ry), with: .color(JColor.mint.opacity(0.28 * a).color), lineWidth: 8)
            g.stroke(GlassGeo.ellipse(cx: 0, cy: -H, rx: rx, ry: ry), with: .color(JColor.mint.opacity(0.95 * a).color), lineWidth: 3)
        }

        // frost over the glass
        if frosted {
            var fr = g
            fr.clip(to: GlassGeo.innerPath)
            fr.fill(GlassGeo.innerPath, with: .linearGradient(
                Gradient(colors: [.white.opacity(0.22), .white.opacity(0.12), .white.opacity(0.20)]),
                startPoint: CGPoint(x: -GlassGeo.wt, y: -H), endPoint: CGPoint(x: GlassGeo.wt, y: 0)))
            let seed = Hash.seed(f.id + "frost")
            for k in 0..<46 {
                let x = CGFloat(Hash.h01(seed, k * 2) * 2 - 1) * 60
                let y = -baseT - CGFloat(Hash.h01(seed, k * 2 + 1)) * (H - baseT - 6)
                let r = CGFloat(0.6 + 1.3 * Hash.h01(seed, 99 + k))
                fr.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.16)))
            }
        }
    }

    // MARK: empty glass

    static func drawResidue(_ f: GlassFrame, in g0: GraphicsContext) {
        var g = g0
        g.clip(to: GlassGeo.innerPath)
        let c = f.c1.opacity(0.55)
        let seed = Hash.seed(f.id)
        let filmY = -GlassGeo.baseT - 58
        // thin coat of juice on the walls below the film line
        g.fill(Path(CGRect(x: -80, y: filmY, width: 160, height: 80)), with: .linearGradient(
            Gradient(colors: [c.opacity(0.13).color, c.opacity(0.03).color]), startPoint: CGPoint(x: 0, y: filmY), endPoint: CGPoint(x: 0, y: -GlassGeo.baseT)))
        var film = Path()
        let hw = GlassGeo.innerHW(filmY)
        film.move(to: CGPoint(x: -hw, y: filmY + 2))
        for i in 0...24 {
            let x = -hw + 2 * hw * CGFloat(i) / 24
            film.addLine(to: CGPoint(x: x, y: filmY + 1.6 * sin(x * 0.075 + 0.6) + 0.7 * sin(x * 0.17 + 2)))
        }
        g.stroke(film, with: .color(f.c1.lighter(0.2).opacity(0.5).color), lineWidth: 1.8)
        // drips
        for k in 0..<4 {
            let x = CGFloat(Hash.h01(seed, 300 + k) * 2 - 1) * (hw - 14)
            let len = CGFloat(10 + 24 * Hash.h01(seed, 310 + k))
            var d = Path()
            d.move(to: CGPoint(x: x, y: filmY + 2)); d.addLine(to: CGPoint(x: x, y: filmY + 2 + len))
            g.stroke(d, with: .color(f.c1.lighter(0.12).opacity(0.55).color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            g.fill(Path(ellipseIn: CGRect(x: x - 2.2, y: filmY + len - 1, width: 4.4, height: 5.4)), with: .color(f.c1.lighter(0.15).opacity(0.7).color))
        }
        // drops at the bottom
        for k in 0..<6 {
            let x = CGFloat(Hash.h01(seed, 400 + k) * 2 - 1) * 34
            let w = CGFloat(5 + 10 * Hash.h01(seed, 410 + k))
            let h = w * 0.42
            let y = -GlassGeo.baseT - h
            let r = CGRect(x: x - w / 2, y: y, width: w, height: h)
            g.fill(Path(ellipseIn: r), with: .linearGradient(Gradient(colors: [f.c1.lighter(0.18).color, f.c1.darker(0.1).color]),
                                                             startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: y + h)))
            g.fill(Path(ellipseIn: CGRect(x: x - w * 0.25, y: y + h * 0.15, width: w * 0.3, height: h * 0.25)), with: .color(.white.opacity(0.65)))
        }
    }

    static func drawSticker(_ f: GlassFrame, in g0: GraphicsContext) {
        var g = g0
        g.translateBy(x: 0, y: -GlassGeo.H * 0.43)
        g.rotate(by: .radians(-0.115))
        let text = f.emptyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = text.split(separator: " ").map(String.init)
        // two short lines read better on a small sticker
        var lines = [text]
        if text.count > 9, words.count > 1 {
            var best = 1, bestDiff = Int.max
            for i in 1..<words.count {
                let a = words[..<i].joined(separator: " ").count, b = words[i...].joined(separator: " ").count
                if abs(a - b) < bestDiff { bestDiff = abs(a - b); best = i }
            }
            lines = [words[..<best].joined(separator: " "), words[best...].joined(separator: " ")]
        }
        let fontSize: CGFloat = lines.count == 1 ? 21 : 20
        let resolved = lines.map { l in g.resolve(Text(l).font(.system(size: fontSize, weight: .heavy, design: .rounded)).foregroundColor(JColor(hex: "#2B1B20").color)) }
        let sizes = resolved.map { $0.measure(in: CGSize(width: 600, height: 80)) }
        let tw = sizes.map { $0.width }.max() ?? 60
        let lh = fontSize * 1.08
        let th = lh * CGFloat(lines.count)
        let maxW: CGFloat = 80
        let sc = min(1, maxW / max(1, tw))
        let w = tw * sc + 22, h = th * sc + 17
        let card = Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: 7)
        g.fill(card.offsetBy(dx: 0.5, dy: 2.4), with: .color(.black.opacity(0.28)))
        g.fill(card, with: .linearGradient(Gradient(colors: [JColor(hex: "#FBF1E4").color, JColor(hex: "#EBDAC5").color]),
                                          startPoint: CGPoint(x: 0, y: -h / 2), endPoint: CGPoint(x: 0, y: h / 2)))
        g.stroke(Path(roundedRect: CGRect(x: -w / 2 + 3, y: -h / 2 + 3, width: w - 6, height: h - 6), cornerRadius: 5),
                 with: .color(JColor.grapefruit.opacity(0.75).color), style: StrokeStyle(lineWidth: 1.1, dash: [3.2, 2.2]))
        // tape
        for sx in [-1.0, 1.0] {
            var tape = g
            tape.translateBy(x: CGFloat(sx) * (w / 2 - 10), y: -h / 2 + 1)
            tape.rotate(by: .radians(sx * 0.5))
            tape.fill(Path(CGRect(x: -9, y: -3.5, width: 18, height: 7)), with: .color(JColor(hex: "#FFD9A0").opacity(0.55).color))
        }
        var tg = g
        tg.scaleBy(x: sc, y: sc)
        for (i, r) in resolved.enumerated() {
            let y = (CGFloat(i) - CGFloat(lines.count - 1) / 2) * lh
            tg.draw(r, at: CGPoint(x: 0, y: y), anchor: .center)
        }
    }

    static func drawQuestion(_ f: GlassFrame, in g0: GraphicsContext) {
        var g = g0
        g.translateBy(x: 4, y: -GlassGeo.H * 0.47)
        g.rotate(by: .radians(0.13))
        let r: CGFloat = 21
        g.fill(Path(ellipseIn: CGRect(x: -r, y: -r + 2.4, width: 2 * r, height: 2 * r)), with: .color(.black.opacity(0.26)))
        g.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)), with: .linearGradient(
            Gradient(colors: [JColor(hex: "#FBF1E4").color, JColor(hex: "#E8D6C0").color]), startPoint: CGPoint(x: 0, y: -r), endPoint: CGPoint(x: 0, y: r)))
        g.stroke(Path(ellipseIn: CGRect(x: -r + 3, y: -r + 3, width: 2 * r - 6, height: 2 * r - 6)), with: .color(JColor.grapefruit.opacity(0.7).color),
                 style: StrokeStyle(lineWidth: 1.1, dash: [3, 2.4]))
        g.draw(g.resolve(Text("?").font(.system(size: 25, weight: .heavy, design: .rounded)).foregroundColor(JColor(hex: "#2B1B20").color)),
               at: CGPoint(x: 0, y: 0.5), anchor: .center)
    }

    // MARK: ghost (CLI not installed)

    static func drawGhost(_ f: GlassFrame, in ctx: GraphicsContext, mode: Mode) {
        var g = ctx
        if mode != .reflection {
            var sh = g
            sh.translateBy(x: f.x, y: f.baseY + 3 * f.u)
            sh.scaleBy(x: 1, y: 0.17)
            let r = (GlassGeo.wb + 18) * f.u
            sh.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                    with: .radialGradient(Gradient(colors: [Color.black.opacity(0.28), Color.black.opacity(0)]), center: .zero, startRadius: 0, endRadius: r))
        }
        g.translateBy(x: f.x, y: f.baseY - f.lift * 3 * f.u)
        g.scaleBy(x: f.u, y: f.u)
        g.rotate(by: .radians(Double(f.tilt)))
        let dash = StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [5, 5])
        let a = 0.30 + 0.20 * Double(f.lift)
        g.stroke(GlassGeo.outerPath, with: .color(.white.opacity(a)), style: dash)
        g.stroke(GlassGeo.arc(cx: 0, cy: -GlassGeo.H, rx: GlassGeo.wt, ry: GlassGeo.rimRy, from: 0, to: 2 * .pi, steps: 48),
                 with: .color(.white.opacity(a)), style: dash)
        var floor = Path()
        floor.move(to: CGPoint(x: -GlassGeo.innerHW(-GlassGeo.baseT) + 6, y: -GlassGeo.baseT))
        floor.addLine(to: CGPoint(x: GlassGeo.innerHW(-GlassGeo.baseT) - 6, y: -GlassGeo.baseT))
        g.stroke(floor, with: .color(.white.opacity(a * 0.7)), style: dash)
        if mode == .full {
            g.draw(g.resolve(Text("+").font(.system(size: 54, weight: .ultraLight, design: .rounded)).foregroundColor(.white.opacity(a))),
                   at: CGPoint(x: 0, y: -GlassGeo.H * 0.45), anchor: .center)
        }
    }
}
