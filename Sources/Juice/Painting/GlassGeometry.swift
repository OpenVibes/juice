import SwiftUI

/// The tumbler, in "nominal" units. Origin = centre of the bottom, y grows downward (so the glass is at negative y).
enum GlassGeo {
    static let H: CGFloat = 232          // outer height
    static let wt: CGFloat = 67          // half width at the rim
    static let wb: CGFloat = 49          // half width at the base
    static let baseT: CGFloat = 17       // the heavy glass bottom
    static let wall: CGFloat = 4.4
    static let rimRy: CGFloat = 9        // perspective of the rim ellipse
    static let corner: CGFloat = 16
    /// How far above the rim the straw / garnish reach.
    static let headroom: CGFloat = 64

    static func outerHW(_ y: CGFloat) -> CGFloat { wb + (wt - wb) * min(1, max(0, -y / H)) }
    static func innerHW(_ y: CGFloat) -> CGFloat { outerHW(y) - wall }

    /// Rounded-bottom trapezoid between two heights.
    static func trapezoid(topY: CGFloat, topHW: CGFloat, bottomY: CGFloat, bottomHW: CGFloat, radius r: CGFloat) -> Path {
        var p = Path()
        let tl = CGPoint(x: -topHW, y: topY), tr = CGPoint(x: topHW, y: topY)
        let bl = CGPoint(x: -bottomHW, y: bottomY), br = CGPoint(x: bottomHW, y: bottomY)
        func norm(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            let dx = b.x - a.x, dy = b.y - a.y, l = max(0.001, sqrt(dx * dx + dy * dy))
            return CGPoint(x: dx / l, y: dy / l)
        }
        let dl = norm(tl, bl), dr = norm(tr, br)
        p.move(to: tl)
        p.addLine(to: CGPoint(x: bl.x - dl.x * r, y: bl.y - dl.y * r))
        p.addQuadCurve(to: CGPoint(x: bl.x + r, y: bl.y), control: bl)
        p.addLine(to: CGPoint(x: br.x - r, y: br.y))
        p.addQuadCurve(to: CGPoint(x: br.x - dr.x * r, y: br.y - dr.y * r), control: br)
        p.addLine(to: tr)
        p.closeSubpath()
        return p
    }

    static let outerPath: Path = trapezoid(topY: -H, topHW: wt, bottomY: 0, bottomHW: wb, radius: corner)
    static let innerPath: Path = trapezoid(topY: -H, topHW: innerHW(-H), bottomY: -baseT, bottomHW: innerHW(-baseT), radius: 11)

    /// Elliptical arc as a polyline. Angles in radians, y down (0..π = lower/front half, π..2π = upper/back half).
    static func arc(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, from a0: CGFloat, to a1: CGFloat, steps: Int = 36) -> Path {
        var p = Path()
        for i in 0...steps {
            let t = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
            let pt = CGPoint(x: cx + rx * cos(t), y: cy + ry * sin(t))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }

    static func ellipse(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
    }

    /// Nominal size of everything the glass paints (glass + straw + garnish).
    static var paintedHeight: CGFloat { H + headroom + rimRy }
}

// MARK: - Deterministic randomness (so snapshots are stable and nothing needs per-bubble state)

enum Hash {
    static func h01(_ seed: UInt64, _ k: Int) -> Double {
        var z = seed &+ UInt64(truncatingIfNeeded: k) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }
    static func seed(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }
}

extension CGFloat {
    func clamped(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { Swift.min(hi, Swift.max(lo, self)) }
}
extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(hi, Swift.max(lo, self)) }
}

func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = ((x - a) / (b - a)).clamped(0, 1)
    return t * t * (3 - 2 * t)
}

func rotate(_ p: CGPoint, about c: CGPoint, by a: CGFloat) -> CGPoint {
    let dx = p.x - c.x, dy = p.y - c.y
    return CGPoint(x: c.x + dx * cos(a) - dy * sin(a), y: c.y + dx * sin(a) + dy * cos(a))
}
