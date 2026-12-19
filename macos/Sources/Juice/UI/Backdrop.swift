import SwiftUI
import AppKit

enum Grain {
    /// A small tile of film grain, generated once.
    static let image: CGImage? = {
        let n = 128
        var px = [UInt8](repeating: 0, count: n * n * 4)
        var seed: UInt64 = 0xC0FFEE
        for i in 0..<(n * n) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = UInt8((seed >> 33) & 0xFF)
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = 255
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        return ctx.makeImage()
    }()
}

/// The bar at night: a warm near-black wall, a few out-of-focus lights, and the counter the glasses stand on.
struct BackdropView: View {
    var layout: ShelfLayout

    var body: some View {
        let size = layout.size
        ZStack(alignment: .topLeading) {
            JColor.ink.color
            // warm pool of light above the row of glasses
            RadialGradient(colors: [JColor(hex: "#3A1E28").opacity(0.55).color, JColor(hex: "#241519").opacity(0.25).color, .clear],
                           center: UnitPoint(x: 0.5, y: 0.34), startRadius: 0, endRadius: max(size.width, size.height) * 0.62)
            Canvas { ctx, sz in
                drawBokeh(ctx, sz)
                drawCounter(ctx, sz)
            }
            if let g = Grain.image {
                Image(decorative: g, scale: 1)
                    .resizable(resizingMode: .tile)
                    .opacity(0.045)
                    .blendMode(.overlay)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func drawBokeh(_ ctx: GraphicsContext, _ sz: CGSize) {
        if layout.compact { return }
        let cols: [JColor] = [.grapefruit, JColor(hex: "#FFB454"), JColor(hex: "#7FE0C4"), JColor(hex: "#FF8A5C"), JColor(hex: "#9F8CFF")]
        let seed = Hash.seed("bokeh")
        let top = layout.counterTop - 20
        for k in 0..<11 {
            let bx = CGFloat(Hash.h01(seed, k * 3)) * sz.width
            let by = CGFloat(0.12 + 0.62 * Hash.h01(seed, k * 3 + 1)) * top
            let r = CGFloat(16 + 46 * Hash.h01(seed, k * 3 + 2)) * max(0.7, layout.u)
            let drift: CGFloat = 0
            let c = cols[k % cols.count]
            ctx.fill(Path(ellipseIn: CGRect(x: bx - r + drift, y: by - r, width: 2 * r, height: 2 * r)),
                     with: .radialGradient(Gradient(colors: [c.opacity(0.085).color, c.opacity(0.05).color, c.opacity(0).color]),
                                           center: CGPoint(x: bx + drift, y: by), startRadius: r * 0.2, endRadius: r))
        }
    }

    private func drawCounter(_ ctx: GraphicsContext, _ sz: CGSize) {
        let top = layout.counterTop
        let rect = CGRect(x: 0, y: top, width: sz.width, height: sz.height - top)
        ctx.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [JColor(hex: "#241A1E").color, JColor(hex: "#1A1215").color, JColor(hex: "#130E10").color]),
            startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: sz.height)))
        // pool of light on the counter under the glasses
        var pool = ctx
        pool.translateBy(x: sz.width / 2, y: layout.baseY)
        pool.scaleBy(x: 1, y: 0.24)
        let pr = sz.width * 0.62
        pool.fill(Path(ellipseIn: CGRect(x: -pr, y: -pr, width: 2 * pr, height: 2 * pr)),
                  with: .radialGradient(Gradient(colors: [JColor(hex: "#5A2A3A").opacity(0.34).color, .clear]), center: .zero, startRadius: 0, endRadius: pr))
        // long grain lines
        let seed = Hash.seed("counter")
        for k in 0..<26 {
            let y = top + 3 + CGFloat(Hash.h01(seed, k)) * (sz.height - top)
            let x0 = CGFloat(Hash.h01(seed, k + 50)) * sz.width * 0.6
            let len = sz.width * CGFloat(0.25 + 0.6 * Hash.h01(seed, k + 90))
            var l = Path(); l.move(to: CGPoint(x: x0, y: y)); l.addLine(to: CGPoint(x: min(sz.width, x0 + len), y: y + CGFloat(Hash.h01(seed, k + 120)) * 1.4 - 0.7))
            ctx.stroke(l, with: .color(.white.opacity(0.012 + 0.012 * Hash.h01(seed, k + 150))), lineWidth: 1)
        }
        // front edge highlight + soft shadow on the wall
        ctx.fill(Path(CGRect(x: 0, y: top - 14, width: sz.width, height: 14)),
                 with: .linearGradient(Gradient(colors: [.clear, Color.black.opacity(0.32)]), startPoint: CGPoint(x: 0, y: top - 14), endPoint: CGPoint(x: 0, y: top)))
        ctx.fill(Path(CGRect(x: 0, y: top, width: sz.width, height: 1.2)), with: .color(JColor(hex: "#5A4048").opacity(0.7).color))
        ctx.fill(Path(CGRect(x: 0, y: top + 1.2, width: sz.width, height: 10)),
                 with: .linearGradient(Gradient(colors: [Color.white.opacity(0.06), .clear]), startPoint: CGPoint(x: 0, y: top + 1.2), endPoint: CGPoint(x: 0, y: top + 11)))
    }
}
