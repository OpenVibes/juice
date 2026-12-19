import SwiftUI

/// Garnishes drawn in code. Local origin is the point where the garnish touches the rim; it grows upward (negative y).
enum GarnishArt {
    static func draw(_ kind: Garnish, in g: GraphicsContext, time: Double = 0) {
        switch kind {
        case .citrusWheel: citrus(g)
        case .mint: mint(g, time: time)
        case .berries: berries(g)
        case .starFruit: starFruit(g)
        case .lemonWedge: lemon(g)
        case .cherry: cherries(g)
        case .none: break
        }
    }

    // MARK: helpers

    private static func col(_ hex: String, _ a: Double = 1) -> GraphicsContext.Shading { .color(JColor(hex: hex).opacity(a).color) }

    private static func wedge(center: CGPoint, r: CGFloat, from a0: CGFloat, to a1: CGFloat) -> Path {
        var p = Path()
        p.move(to: center)
        p.addArc(center: center, radius: r, startAngle: .radians(Double(a0)), endAngle: .radians(Double(a1)), clockwise: false)
        p.closeSubpath()
        return p
    }

    // MARK: citrus wheel

    private static func citrus(_ g0: GraphicsContext) {
        var g = g0
        let R: CGFloat = 19
        g.translateBy(x: 0, y: -R + 5)
        g.rotate(by: .radians(-0.2))
        let c = CGPoint.zero
        g.fill(Path(ellipseIn: CGRect(x: -R + 1.5, y: -R + 4, width: 2 * R, height: 2 * R)), with: col("#000000", 0.18)) // shadow
        g.fill(Path(ellipseIn: CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R)), with: col("#F08A24"))
        g.fill(Path(ellipseIn: CGRect(x: -R + 1.6, y: -R + 1.6, width: 2 * R - 3.2, height: 2 * R - 3.2)), with: col("#FFE8C0"))
        let fr = R - 4
        g.fill(Path(ellipseIn: CGRect(x: -fr, y: -fr, width: 2 * fr, height: 2 * fr)), with: col("#FBB447"))
        let n = 9
        for i in 0..<n {
            let a0 = CGFloat(i) / CGFloat(n) * 2 * .pi + 0.085
            let a1 = CGFloat(i + 1) / CGFloat(n) * 2 * .pi - 0.085
            let seg = wedge(center: CGPoint(x: 0, y: 0), r: fr - 0.9, from: a0, to: a1)
            g.fill(seg, with: .radialGradient(Gradient(colors: [JColor(hex: "#FFD27A").color, JColor(hex: "#F7A233").color]),
                                              center: c, startRadius: 0, endRadius: fr))
            // juicy streaks
            var s = Path()
            let am = (a0 + a1) / 2
            s.move(to: CGPoint(x: cos(am) * 4, y: sin(am) * 4)); s.addLine(to: CGPoint(x: cos(am) * (fr - 4), y: sin(am) * (fr - 4)))
            g.stroke(s, with: col("#FFFFFF", 0.22), lineWidth: 0.8)
        }
        g.fill(Path(ellipseIn: CGRect(x: -1.6, y: -1.6, width: 3.2, height: 3.2)), with: col("#FFE8C0"))
        // the slit that sits on the rim
        var slit = Path(); slit.move(to: CGPoint(x: 0, y: 1)); slit.addLine(to: CGPoint(x: 0, y: R + 1))
        g.stroke(slit, with: col("#7A3A08", 0.55), lineWidth: 1.5)
        // rind highlight
        g.stroke(GlassGeo.arc(cx: 0, cy: 0, rx: R - 0.8, ry: R - 0.8, from: .pi * 1.05, to: .pi * 1.55, steps: 14),
                 with: col("#FFFFFF", 0.5), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }

    // MARK: mint

    private static func leaf(_ g0: GraphicsContext, len: CGFloat, wid: CGFloat, angle: CGFloat, tint: Double) {
        var g = g0
        g.rotate(by: .radians(Double(angle)))
        var p = Path()
        p.move(to: .zero)
        p.addCurve(to: CGPoint(x: 0, y: -len), control1: CGPoint(x: wid * 1.5, y: -len * 0.25), control2: CGPoint(x: wid * 0.9, y: -len * 0.85))
        p.addCurve(to: .zero, control1: CGPoint(x: -wid * 0.9, y: -len * 0.85), control2: CGPoint(x: -wid * 1.5, y: -len * 0.25))
        p.closeSubpath()
        let dark = JColor(hex: "#1F8A5E").lighter(tint * 0.2), light = JColor(hex: "#62DDA6").lighter(tint * 0.1)
        g.fill(p, with: .linearGradient(Gradient(colors: [light.color, dark.color]), startPoint: CGPoint(x: -wid, y: -len), endPoint: CGPoint(x: wid, y: 0)))
        g.stroke(p, with: col("#14583D", 0.45), lineWidth: 0.8)
        var vein = Path(); vein.move(to: CGPoint(x: 0, y: -2)); vein.addLine(to: CGPoint(x: 0, y: -len + 4))
        g.stroke(vein, with: col("#14583D", 0.55), lineWidth: 1)
        for i in 1...3 {
            let y = -len * CGFloat(i) / 4.4
            var v = Path()
            v.move(to: CGPoint(x: 0, y: y)); v.addLine(to: CGPoint(x: wid * 0.62, y: y - len * 0.13))
            v.move(to: CGPoint(x: 0, y: y)); v.addLine(to: CGPoint(x: -wid * 0.62, y: y - len * 0.13))
            g.stroke(v, with: col("#14583D", 0.30), lineWidth: 0.7)
        }
    }

    private static func mint(_ g: GraphicsContext, time: Double) {
        let sway = CGFloat(sin(time * 1.1)) * 0.03
        leaf(g, len: 29, wid: 10, angle: -0.78 + sway, tint: 0.2)
        leaf(g, len: 27, wid: 9.5, angle: 0.74 - sway, tint: 0.0)
        leaf(g, len: 37, wid: 13, angle: -0.08 + sway * 0.5, tint: 0.1)
        leaf(g, len: 17, wid: 6.5, angle: 0.34, tint: 0.35)
    }

    // MARK: berries on a pick

    private static func berry(_ g: GraphicsContext, at c: CGPoint, r: CGFloat) {
        let body = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        g.fill(Path(ellipseIn: CGRect(x: c.x - r + 1, y: c.y - r + 2.5, width: 2 * r, height: 2 * r)), with: col("#000000", 0.2))
        g.fill(body, with: .radialGradient(Gradient(colors: [JColor(hex: "#7C86F7").color, JColor(hex: "#4254D6").color, JColor(hex: "#2A2F94").color]),
                                           center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.4), startRadius: 0, endRadius: r * 1.5))
        // bloom
        g.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.9, y: c.y - r * 0.9, width: r * 1.8, height: r * 1.8)), with: col("#C9CCFF", 0.10))
        // crown
        var crown = Path()
        for i in 0..<5 {
            let a = CGFloat(i) / 5 * 2 * .pi - .pi / 2
            let p = CGPoint(x: c.x + cos(a) * r * 0.36, y: c.y - r * 0.12 + sin(a) * r * 0.36)
            if i == 0 { crown.move(to: p) } else { crown.addLine(to: p) }
        }
        crown.closeSubpath()
        g.fill(crown, with: col("#1D2068", 0.9))
        g.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.62, y: c.y - r * 0.7, width: r * 0.42, height: r * 0.3)), with: col("#FFFFFF", 0.5))
    }

    private static func berries(_ g: GraphicsContext) {
        // a pick leaning on the rim, two berries on its upper end
        var stick = Path()
        stick.move(to: CGPoint(x: -22, y: -40)); stick.addLine(to: CGPoint(x: 30, y: 14))
        g.stroke(stick, with: col("#000000", 0.25), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        g.stroke(stick, with: col("#EBD8AE"), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        // bead on the top
        g.fill(Path(ellipseIn: CGRect(x: -26, y: -45, width: 8, height: 8)), with: col("#FF6F91"))
        berry(g, at: CGPoint(x: -13, y: -27), r: 11)
        berry(g, at: CGPoint(x: 1.5, y: -12), r: 10)
    }

    // MARK: star fruit

    private static func starFruit(_ g0: GraphicsContext) {
        var g = g0
        g.translateBy(x: 0, y: -15)
        g.rotate(by: .radians(-0.22))
        func star(_ ro: CGFloat, _ ri: CGFloat) -> Path {
            var p = Path()
            for i in 0..<10 {
                let a = CGFloat(i) / 10 * 2 * .pi - .pi / 2
                let r = i % 2 == 0 ? ro : ri
                let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return p
        }
        let rim = star(19, 11)
        g.fill(rim.offsetBy(dx: 1.2, dy: 3), with: col("#000000", 0.2))
        g.fill(rim, with: col("#D9C23A"))
        g.stroke(rim, with: col("#D9C23A"), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
        let inner = star(15.5, 8.5)
        g.fill(inner, with: .radialGradient(Gradient(colors: [JColor(hex: "#FFF3A0").color, JColor(hex: "#F4DE55").color]),
                                            center: .zero, startRadius: 0, endRadius: 16))
        g.stroke(inner, with: col("#F4DE55"), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        for i in 0..<5 {
            let a = CGFloat(i) / 5 * 2 * .pi - .pi / 2
            var r = Path(); r.move(to: .zero); r.addLine(to: CGPoint(x: cos(a) * 13, y: sin(a) * 13))
            g.stroke(r, with: col("#B79E1F", 0.3), lineWidth: 0.8)
        }
        g.fill(Path(ellipseIn: CGRect(x: -2, y: -2, width: 4, height: 4)), with: col("#FFF8C8", 0.9))
        var slit = Path(); slit.move(to: CGPoint(x: 0, y: 0)); slit.addLine(to: CGPoint(x: 0, y: 20))
        g.stroke(slit, with: col("#6B5A10", 0.5), lineWidth: 1.4)
    }

    // MARK: lemon wedge

    private static func lemon(_ g0: GraphicsContext) {
        var g = g0
        let R: CGFloat = 22
        g.translateBy(x: 0, y: -2)
        g.rotate(by: .radians(-0.14))
        // half-moon: dome up, flat edge at the rim
        var dome = Path()
        dome.move(to: CGPoint(x: -R, y: 0))
        dome.addArc(center: .zero, radius: R, startAngle: .radians(.pi), endAngle: .radians(2 * .pi), clockwise: false)
        dome.closeSubpath()
        g.fill(dome.offsetBy(dx: 1, dy: 2.5), with: col("#000000", 0.2))
        g.fill(dome, with: col("#EDCB2B"))
        var pith = Path()
        pith.move(to: CGPoint(x: -R + 2, y: 0))
        pith.addArc(center: .zero, radius: R - 2, startAngle: .radians(.pi), endAngle: .radians(2 * .pi), clockwise: false)
        pith.closeSubpath()
        g.fill(pith, with: col("#FFF3B8"))
        let fr = R - 4
        let n = 6
        for i in 0..<n {
            let a0 = .pi + CGFloat(i) / CGFloat(n) * .pi + 0.07
            let a1 = .pi + CGFloat(i + 1) / CGFloat(n) * .pi - 0.07
            g.fill(wedge(center: CGPoint(x: 0, y: 0), r: fr, from: a0, to: a1),
                   with: .radialGradient(Gradient(colors: [JColor(hex: "#FFF08A").color, JColor(hex: "#F7DA3C").color]),
                                         center: .zero, startRadius: 0, endRadius: fr))
        }
        g.stroke(GlassGeo.arc(cx: 0, cy: 0, rx: R - 1, ry: R - 1, from: .pi * 1.1, to: .pi * 1.5, steps: 12),
                 with: col("#FFFFFF", 0.55), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        var slit = Path(); slit.move(to: CGPoint(x: 0, y: 0)); slit.addLine(to: CGPoint(x: 0, y: -R * 0.72))
        g.stroke(slit, with: col("#8A7410", 0.5), lineWidth: 1.4)
    }

    // MARK: cherries

    private static func cherries(_ g: GraphicsContext) {
        func cherry(_ c: CGPoint, _ r: CGFloat, stemTo: CGPoint) {
            var stem = Path()
            stem.move(to: CGPoint(x: c.x, y: c.y - r + 1))
            stem.addQuadCurve(to: stemTo, control: CGPoint(x: (c.x + stemTo.x) / 2 + 4, y: c.y - r - 12))
            g.stroke(stem, with: col("#4E7A2E"), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            g.fill(Path(ellipseIn: CGRect(x: c.x - r + 1, y: c.y - r + 2.5, width: 2 * r, height: 2 * r)), with: col("#000000", 0.2))
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                   with: .radialGradient(Gradient(colors: [JColor(hex: "#FF5A6B").color, JColor(hex: "#C21E3A").color, JColor(hex: "#7E0F26").color]),
                                         center: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.4), startRadius: 0, endRadius: r * 1.5))
            g.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.6, y: c.y - r * 0.7, width: r * 0.45, height: r * 0.3)), with: col("#FFFFFF", 0.6))
        }
        let top = CGPoint(x: 2, y: -44)
        cherry(CGPoint(x: -11, y: -13), 11, stemTo: top)
        cherry(CGPoint(x: 11, y: -10), 10.5, stemTo: top)
        g.fill(Path(ellipseIn: CGRect(x: top.x - 5, y: top.y - 1.5, width: 10, height: 6)), with: col("#5F9238"))
    }
}
