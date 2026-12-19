// Draws the Juice app icon with Core Graphics and turns it into AppIcon.icns.
// Run:  swift brand/make-icon.swift
import AppKit
import CoreGraphics
import Foundation

let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let outDir = here.path.isEmpty ? "brand" : here.path

func hex(_ s: String, _ a: CGFloat = 1) -> CGColor {
    var v: UInt64 = 0
    Scanner(string: String(s.dropFirst())).scanHexInt64(&v)
    return CGColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
}

func drawIcon(_ ctx: CGContext, size S: CGFloat) {
    let cs = CGColorSpaceCreateDeviceRGB()
    // macOS-style tile: 824 of 1024, centred
    let tile = CGRect(x: S * 0.0977, y: S * 0.0977, width: S * 0.8047, height: S * 0.8047)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: S * 0.18, cornerHeight: S * 0.18, transform: nil)

    ctx.saveGState()
    // soft drop shadow under the tile
    ctx.setShadow(offset: CGSize(width: 0, height: -S * 0.012), blur: S * 0.03, color: CGColor(gray: 0, alpha: 0.45))
    ctx.addPath(tilePath); ctx.setFillColor(hex("#120E10")); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [hex("#33202A"), hex("#150F12")] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: tile.midX, y: tile.maxY), end: CGPoint(x: tile.midX, y: tile.minY), options: [])

    // the glass: a tapered tumbler, centred a little left so the straw has room
    let cx = tile.midX - S * 0.01
    let topY = tile.minY + tile.height * 0.755      // CG origin is bottom-left
    let botY = tile.minY + tile.height * 0.135
    let topHW = S * 0.205, botHW = S * 0.152
    let rr = S * 0.045

    func glassPath(inset: CGFloat = 0) -> CGPath {
        let p = CGMutablePath()
        let tHW = topHW - inset, bHW = botHW - inset
        let t = topY, b = botY + inset
        p.move(to: CGPoint(x: cx - tHW, y: t))
        p.addLine(to: CGPoint(x: cx - bHW, y: b + rr))
        p.addQuadCurve(to: CGPoint(x: cx - bHW + rr, y: b), control: CGPoint(x: cx - bHW, y: b))
        p.addLine(to: CGPoint(x: cx + bHW - rr, y: b))
        p.addQuadCurve(to: CGPoint(x: cx + bHW, y: b + rr), control: CGPoint(x: cx + bHW, y: b))
        p.addLine(to: CGPoint(x: cx + tHW, y: t))
        p.closeSubpath()
        return p
    }

    // glass body, faint
    ctx.addPath(glassPath()); ctx.setFillColor(CGColor(gray: 1, alpha: 0.07)); ctx.fillPath()

    // straw behind the juice: striped, bent at the top
    func straw() {
        ctx.saveGState()
        let a = CGPoint(x: cx + S * 0.045, y: botY + S * 0.05)
        let elbow = CGPoint(x: cx + S * 0.15, y: topY + S * 0.075)
        let end = CGPoint(x: cx + S * 0.225, y: topY + S * 0.115)
        let w = S * 0.052
        // white base
        ctx.setLineCap(.round)
        ctx.setStrokeColor(hex("#FFF3EE")); ctx.setLineWidth(w)
        ctx.move(to: a); ctx.addLine(to: elbow); ctx.addLine(to: end); ctx.strokePath()
        // stripes
        ctx.setStrokeColor(hex("#FF6F91")); ctx.setLineWidth(w)
        ctx.setLineCap(.butt)
        let dx = elbow.x - a.x, dy = elbow.y - a.y
        let len = hypot(dx, dy)
        let ux = dx / len, uy = dy / len
        let step = S * 0.07
        var d: CGFloat = S * 0.012
        ctx.saveGState()
        let clip = CGMutablePath()
        clip.move(to: a); clip.addLine(to: elbow)
        ctx.addPath(clip.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 4)); ctx.clip()
        while d < len {
            ctx.move(to: CGPoint(x: a.x + ux * d, y: a.y + uy * d))
            ctx.addLine(to: CGPoint(x: a.x + ux * (d + step * 0.46), y: a.y + uy * (d + step * 0.46)))
            ctx.strokePath()
            d += step
        }
        ctx.restoreGState()
        ctx.setLineCap(.butt)
        ctx.move(to: elbow); ctx.addLine(to: CGPoint(x: elbow.x + (end.x - elbow.x) * 0.4, y: elbow.y + (end.y - elbow.y) * 0.4)); ctx.strokePath()
        ctx.setLineCap(.round)
        ctx.restoreGState()
    }
    straw()

    // juice, half full
    ctx.saveGState()
    ctx.addPath(glassPath(inset: S * 0.014)); ctx.clip()
    let level = botY + (topY - botY) * 0.56
    let juiceTop = level
    let juice = CGRect(x: cx - topHW, y: botY, width: topHW * 2, height: juiceTop - botY)
    let jg = CGGradient(colorsSpace: cs, colors: [hex("#FF86A3"), hex("#F25B80")] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(jg, start: CGPoint(x: cx, y: juice.maxY), end: CGPoint(x: cx, y: juice.minY), options: [])
    // surface ellipse
    let hw = topHW - (topHW - botHW) * ((topY - juiceTop) / (topY - botY))
    ctx.setFillColor(hex("#FFB0C4"))
    ctx.fillEllipse(in: CGRect(x: cx - hw, y: juiceTop - S * 0.026, width: hw * 2, height: S * 0.052))
    // straw continues through the juice
    ctx.setBlendMode(.normal)
    let a2 = CGPoint(x: cx + S * 0.045, y: botY + S * 0.05)
    let e2 = CGPoint(x: cx + S * 0.15, y: topY + S * 0.075)
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.30)); ctx.setLineWidth(S * 0.05); ctx.setLineCap(.round)
    ctx.move(to: a2); ctx.addLine(to: e2); ctx.strokePath()
    // highlight band on the left of the juice
    ctx.setFillColor(CGColor(gray: 1, alpha: 0.13))
    ctx.fill(CGRect(x: cx - topHW + S * 0.035, y: botY, width: S * 0.03, height: juiceTop - botY))
    ctx.restoreGState()

    // glass outline, thick so it survives small sizes
    ctx.addPath(glassPath()); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92)); ctx.setLineWidth(S * 0.024); ctx.setLineJoin(.round); ctx.strokePath()
    // rim
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92)); ctx.setLineWidth(S * 0.024); ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: cx - topHW - S * 0.006, y: topY)); ctx.addLine(to: CGPoint(x: cx + topHW + S * 0.006, y: topY)); ctx.strokePath()
    // glass shine
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.5)); ctx.setLineWidth(S * 0.016)
    ctx.move(to: CGPoint(x: cx - topHW + S * 0.045, y: topY - S * 0.035)); ctx.addLine(to: CGPoint(x: cx - topHW + S * 0.07, y: topY - S * 0.20)); ctx.strokePath()
    ctx.restoreGState()

    // thin rim light on the tile
    ctx.addPath(tilePath); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10)); ctx.setLineWidth(S * 0.004); ctx.strokePath()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = g
    g.cgContext.setAllowsAntialiasing(true); g.cgContext.interpolationQuality = .high
    drawIcon(g.cgContext, size: CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = outDir + "/AppIcon.iconset"
try? fm.removeItem(atPath: iconset)
try fm.createDirectory(atPath: iconset, withIntermediateDirectories: true)
try png(size: 1024).write(to: URL(fileURLWithPath: outDir + "/juice-icon-1024.png"))
for base in [16, 32, 128, 256, 512] {
    try png(size: base).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(base)x\(base).png"))
    try png(size: base * 2).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset, "-o", outDir + "/AppIcon.icns"]
try p.run(); p.waitUntilExit()
print("icon written to \(outDir) (iconutil exit \(p.terminationStatus))")
