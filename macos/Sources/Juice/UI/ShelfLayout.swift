import SwiftUI

/// Where everything sits on the shelf for a given window size.
struct ShelfLayout: Equatable {
    var size: CGSize = .zero
    var count: Int = 0
    var compact: Bool = false
    var slotW: CGFloat = 200
    var startX: CGFloat = 0
    var u: CGFloat = 1            // glass scale (nominal → points)
    var lu: CGFloat = 1           // label scale
    var baseY: CGFloat = 0        // where glasses stand
    var counterTop: CGFloat = 0
    var labelTop: CGFloat = 0

    init() {}

    init(size: CGSize, count: Int, compact: Bool) {
        self.size = size
        self.count = max(1, count)
        self.compact = compact
        let n = CGFloat(max(1, count))
        let maxSlot: CGFloat = compact ? 120 : 250
        slotW = min(size.width / n, maxSlot)
        startX = (size.width - slotW * n) / 2
        let labelNominal: CGFloat = compact ? 52 : 124
        // scale from width and height
        var scale = min(slotW / 184, size.height / (compact ? 300 : 560), compact ? 0.62 : 1.5)
        scale = max(0.28, scale)
        lu = min(1.12, max(0.62, compact ? scale * 1.5 : scale))
        let labelH = labelNominal * lu
        let topMargin: CGFloat = compact ? 8 : 30
        // glass must fit between the top margin and the labels
        let avail = size.height - labelH - 22 - topMargin
        let fit = avail / (GlassGeo.H + GlassGeo.headroom + GlassGeo.rimRy + 10)
        u = max(0.28, min(scale, fit))
        baseY = size.height - labelH - 20
        if !compact {
            // centre glasses + labels vertically, a touch low so the top bar has room
            let glassH = (GlassGeo.H + GlassGeo.headroom) * u
            let contentH = glassH + 22 * u + labelH
            let top = max(topMargin + 24, (size.height - contentH) / 2 + 10)
            baseY = min(baseY, top + glassH)
        }
        counterTop = baseY - 38 * u
        labelTop = baseY + 22 * u
    }

    func slotX(_ index: Int) -> CGFloat { startX + (CGFloat(index) + 0.5) * slotW }
}
