import SwiftUI
import AppKit

enum ShelfEvent {
    case refreshed(String)              // a quick pour for a successful manual refresh
    case swapped(String, String)        // colours were swapped: pour both ways
}

/// The little physics world behind the shelf: each glass is a body with a position, a tilt spring and a liquid
/// surface spring. It is stepped from the animation clock, so it also works in a fixed-time snapshot.
@MainActor
final class ShelfPhysics {
    struct Body {
        var id: String
        var x: CGFloat
        var vx: CGFloat = 0
        var axSmooth: CGFloat = 0
        var tilt: CGFloat = 0, tiltV: CGFloat = 0
        var lift: CGFloat = 0, liftV: CGFloat = 0
        var surf: CGFloat = 0, surfV: CGFloat = 0
        var slosh: CGFloat = 0
        var foam: CGFloat = 0
        var level: CGFloat = 0, levelV: CGFloat = 0
        var targetLevel: CGFloat?
        var ripple: CGFloat = 0
        var hoverLocalX: CGFloat?
        var pourStart: Double?
        var pourSplashed = false
        var pourC1: JColor?, pourC2: JColor?
        var rimGlow: CGFloat = 0
        var wiggleStart: Double?
        var nextWiggle: Double = 0
        var tipped: CGFloat = 0, tippedV: CGFloat = 0
        var bursts: [Burst] = []
        var c1: JColor, c2: JColor?
        var fromC1: JColor, fromC2: JColor?
        var colourT: Double = 1
        var peek: CGFloat = 0
        var lastScroll: Double = -10
        var targetGlow: CGFloat = 0
        var kickSign: CGFloat = 1
        var shakeScore: CGFloat = 0
        var lastSigVx: CGFloat = 0
        var lastState: GlassState = .loading
    }

    private(set) var bodies: [String: Body] = [:]
    private(set) var order: [String] = []
    private var missing = Set<String>()
    var layout = ShelfLayout()
    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var onCommitOrder: (([String]) -> Void)?
    var onClink: (() -> Void)?
    var onPour: (() -> Void)?

    // interaction state
    private(set) var dragID: String?
    private var flung = false
    private var pointerX: CGFloat = 0
    private var grabOffset: CGFloat = 0
    private var samples: [(t: Double, x: CGFloat)] = []
    private(set) var hoverID: String?
    private var hoverPoint: CGPoint = .zero
    private var lastTime: Double?
    private var lastDragIndex: Int = 0
    private var clock: Double = 0
    private var colorSeed: UInt64 = 1

    // straw drag
    private(set) var strawDragID: String?
    private(set) var strawTargetID: String?
    private(set) var strawPointer: CGPoint = .zero

    // MARK: sync

    func sync(displays: [GlassDisplay], now: Double) {
        let ids = displays.map(\.id)
        missing = Set(displays.filter { $0.state == .missing }.map(\.id))
        for id in bodies.keys where !ids.contains(id) { bodies[id] = nil }
        if dragID == nil && !flung { order = ids }
        else {
            order = order.filter { ids.contains($0) } + ids.filter { !order.contains($0) }
        }
        for (i, d) in displays.enumerated() {
            if bodies[d.id] == nil {
                let x = layout.slotX(i)
                bodies[d.id] = Body(id: d.id, x: x, c1: d.c1, c2: d.c2, fromC1: d.c1, fromC2: d.c2)
            }
            var b = bodies[d.id]!
            // colour change → blend over 0.8 s
            if b.c1 != d.c1 || b.c2 != d.c2 {
                b.fromC1 = currentC1(b); b.fromC2 = currentC2(b)
                b.c1 = d.c1; b.c2 = d.c2
                b.colourT = 0
            }
            let newTarget = CGFloat(d.level)
            if let old = b.targetLevel {
                if newTarget >= old + 0.04 && d.state != .loading && d.state != .missing { startPour(&b, now: now, c1: nil, c2: nil) }
            } else if newTarget > 0.05 && d.state != .loading && d.state != .missing && d.state != .error {
                startPour(&b, now: now, c1: nil, c2: nil)
            }
            if d.state != .loading { b.targetLevel = newTarget }
            b.lastState = d.state
            bodies[d.id] = b
        }
    }

    private func currentC1(_ b: Body) -> JColor { b.fromC1.mix(b.c1, smoothstep(0, 1, b.colourT)) }
    private func currentC2(_ b: Body) -> JColor? {
        switch (b.fromC2, b.c2) {
        case (nil, nil): return nil
        default:
            let a = b.fromC2 ?? b.fromC1, c = b.c2 ?? b.c1
            return a.mix(c, smoothstep(0, 1, b.colourT))
        }
    }

    private func startPour(_ b: inout Body, now: Double, c1: JColor?, c2: JColor?) {
        b.pourStart = now
        b.pourSplashed = false
        b.pourC1 = c1; b.pourC2 = c2
        b.rimGlow = 1
        if !reduceMotion { onPour?() }
    }

    func handle(_ events: [ShelfEvent], now: Double) {
        for e in events {
            switch e {
            case .refreshed(let id):
                guard var b = bodies[id], b.lastState != .missing else { continue }
                startPour(&b, now: now, c1: nil, c2: nil)
                bodies[id] = b
            case .swapped(let a, let c):
                // each glass receives the other's colour
                guard var ba = bodies[a], var bc = bodies[c] else { continue }
                let aTo = (ba.c1, ba.c2), cTo = (bc.c1, bc.c2)
                startPour(&ba, now: now, c1: cTo.0, c2: cTo.1)
                startPour(&bc, now: now, c1: aTo.0, c2: aTo.1)
                bodies[a] = ba; bodies[c] = bc
            }
        }
    }

    // MARK: stepping

    func advance(to time: Double) {
        guard let last = lastTime else { lastTime = time; clock = time; return }
        var remaining = (time - last).clamped(0, 0.25)
        lastTime = time
        while remaining > 0.0001 {
            let dt = min(remaining, 1.0 / 120)
            clock += dt
            step(dt)
            remaining -= dt
        }
    }

    private func slotTargets() -> [String: CGFloat] {
        let present = order.filter { !missing.contains($0) }
        let miss = order.filter { missing.contains($0) }
        var v = present
        if let d = dragID, present.contains(d), !present.isEmpty {
            let others = present.filter { $0 != d }
            let x = bodies[d]?.x ?? 0
            var idx = Int(((x - layout.startX) / layout.slotW - 0.5).rounded())
            idx = max(0, min(present.count - 1, idx))
            var arr = others
            arr.insert(d, at: min(idx, arr.count))
            v = arr
        }
        let full = v + miss
        var out: [String: CGFloat] = [:]
        for (i, id) in full.enumerated() { out[id] = layout.slotX(i) }
        virtualOrder = v
        return out
    }
    private var virtualOrder: [String] = []

    private func step(_ dtd: Double) {
        let dt = CGFloat(dtd)
        let targets = slotTargets()
        let left = layout.startX, right = layout.startX + layout.slotW * CGFloat(layout.count)

        // fling bookkeeping
        if let d = dragID, flung, var b = bodies[d] {
            b.x += b.vx * dt
            b.vx *= exp(-2.1 * dt)
            let hw = (GlassGeo.wt + 6) * layout.u
            if b.x < left + hw { b.x = left + hw; b.vx = abs(b.vx) * 0.45; b.tiltV += 1.4; b.surfV += 1.2; clink() }
            if b.x > right - hw { b.x = right - hw; b.vx = -abs(b.vx) * 0.45; b.tiltV -= 1.4; b.surfV -= 1.2; clink() }
            bodies[d] = b
            let idx = virtualOrder.firstIndex(of: d) ?? 0
            if idx != lastDragIndex {
                // bumped a neighbour: both wobble
                let dir: CGFloat = idx > lastDragIndex ? 1 : -1
                if let nid = virtualOrder.indices.contains(lastDragIndex) ? virtualOrder[lastDragIndex] : nil, var nb = bodies[nid], nid != d {
                    nb.tiltV += -dir * min(3.2, abs(b.vx) / 380)
                    nb.surfV += -dir * min(3, abs(b.vx) / 420)
                    nb.slosh = max(nb.slosh, min(8, abs(b.vx) / 160))
                    nb.vx += -dir * min(160, abs(b.vx) * 0.12)
                    bodies[nid] = nb
                }
                if var me = bodies[d] {
                    me.vx *= 0.72
                    me.tiltV += dir * 0.8
                    me.slosh = max(me.slosh, 5)
                    bodies[d] = me
                }
                if abs(b.vx) > 260 { clink() }
                lastDragIndex = idx
            }
            if abs(bodies[d]!.vx) < 140 { endFling() }
        }

        for id in order {
            guard var b = bodies[id] else { continue }
            let target = targets[id] ?? b.x
            let dragging = id == dragID && !flung
            let freeFling = id == dragID && flung
            let prevVx = b.vx

            if dragging {
                let want = pointerX - grabOffset
                let nx = b.x + (want - b.x) * min(1, dt * 26)
                let raw = (nx - b.x) / max(dt, 0.0001)
                b.vx = b.vx * 0.7 + raw * 0.3
                b.x = nx
            } else if !freeFling {
                let k: CGFloat = 175, c: CGFloat = 16
                let a = k * (target - b.x) - c * b.vx
                b.vx += a * dt
                b.x += b.vx * dt
            }

            // acceleration (smoothed) for the surface
            let axRaw = (b.vx - prevVx) / max(dt, 0.0001)
            b.axSmooth += (axRaw - b.axSmooth) * min(1, dt * 22)

            if reduceMotion {
                b.tilt = 0; b.tiltV = 0; b.surf = 0; b.surfV = 0; b.slosh = 0; b.foam = 0; b.peek = 0
            } else {
                // tilt: lean into the motion
                let tiltTarget = (b.vx / 1450).clamped(-0.30, 0.30) * (dragging ? 1 : 0.7) + b.peek
                b.tiltV += (170 * (tiltTarget - b.tilt) - 11.5 * b.tiltV) * dt
                b.tilt += b.tiltV * dt
                b.tilt = b.tilt.clamped(-0.55, 0.55)
                // surface: lags behind acceleration, then sloshes
                let surfTarget = atan(b.axSmooth / 2700).clamped(-0.5, 0.5)
                let w: CGFloat = 8.6, z: CGFloat = 0.17
                b.surfV += (w * w * (surfTarget - b.surf) - 2 * z * w * b.surfV) * dt
                b.surf += b.surfV * dt
                b.slosh *= exp(-dt / 0.55)
                b.foam = max(0, b.foam - dt * 0.45)
                // peek decays when not scrolling
                if clock - b.lastScroll > 0.16 { b.peek *= exp(-dt * 9) }
            }

            // shake detection while dragging
            if dragging && !reduceMotion {
                if abs(b.vx) > 520 {
                    let s: CGFloat = b.vx > 0 ? 1 : -1
                    if b.lastSigVx != 0 && s != b.lastSigVx { b.shakeScore += 1 }
                    b.lastSigVx = s
                }
                b.shakeScore = max(0, b.shakeScore - dt * 1.6)
                if b.shakeScore >= 3 {
                    b.foam = min(1, b.foam + dt * 2.5)
                    b.slosh = max(b.slosh, 7)
                    if Int(clock * 20) % 6 == 0 { addBurst(&b, kind: .fizz, count: 6) }
                }
            } else { b.shakeScore = max(0, b.shakeScore - dt * 3) }

            // hover lift & ripple
            let hovered = id == hoverID && dragID == nil
            let liftT: CGFloat = (hovered || id == dragID) ? 1 : 0
            b.liftV += (260 * (liftT - b.lift) - 24 * b.liftV) * dt
            b.lift += b.liftV * dt
            let rT: CGFloat = hovered ? 1 : 0
            b.ripple += (rT - b.ripple) * min(1, dt * 7)
            if hovered { b.hoverLocalX = (hoverPoint.x - b.x) / layout.u } else if b.ripple < 0.02 { b.hoverLocalX = nil }

            // level spring
            if let tl = b.targetLevel {
                let goingDown = tl < b.level
                let k: CGFloat = reduceMotion ? 120 : (goingDown ? 42 : 125)
                let c: CGFloat = reduceMotion ? 22 : (goingDown ? 13 : 9.5)
                b.levelV += (k * (tl - b.level) - c * b.levelV) * dt
                b.level += b.levelV * dt
                b.level = b.level.clamped(0, 1.04)
                if abs(tl - b.level) < 0.0006 && abs(b.levelV) < 0.004 { b.level = tl; b.levelV = 0 }
            }

            // straw tips over when empty
            let tipT: CGFloat = b.lastState == .empty ? 1 : 0
            b.tippedV += (110 * (tipT - b.tipped) - 11 * b.tippedV) * dt
            b.tipped += b.tippedV * dt

            // low glass: straw slurps every few seconds
            if b.lastState == .low && !reduceMotion {
                if clock >= b.nextWiggle { b.wiggleStart = clock; b.nextWiggle = clock + 4.2 + Double(Hash.h01(Hash.seed(id), Int(clock))) * 2 }
            }

            // colour blend
            if b.colourT < 1 { b.colourT = min(1, b.colourT + dtd / 0.85) }
            b.rimGlow = max(0, b.rimGlow - dt * 1.1)
            b.targetGlow += ((id == strawTargetID ? 1 : 0) - b.targetGlow) * min(1, dt * 14)

            // pour bookkeeping
            if let ps = b.pourStart {
                let p = (clock - ps) / 0.9
                if p > 0.2 && !b.pourSplashed {
                    b.pourSplashed = true
                    if !reduceMotion {
                        addBurst(&b, kind: .splash, count: 14, x: 4)
                        addBurst(&b, kind: .fizz, count: 12)
                    }
                }
                if p > 1 { b.pourStart = nil }
            }
            b.bursts.removeAll { clock - $0.born > 1.6 }
            bodies[id] = b
        }
    }

    private func addBurst(_ b: inout Body, kind: Burst.Kind, count: Int, x: CGFloat = 0) {
        colorSeed = colorSeed &* 6364136223846793005 &+ 1442695040888963407
        b.bursts.append(Burst(kind: kind, born: clock, seed: colorSeed, x: x, count: count))
        if b.bursts.count > 6 { b.bursts.removeFirst() }
    }

    private func clink() { onClink?() }

    // MARK: pointer interaction

    struct Touch {
        var id: String
        var start: CGPoint
        var moved = false
        var straw = false
        var t0: Double
    }
    private var touch: Touch?
    private var lastClick: (id: String, t: Double)?

    /// Which glass is under a point (shelf coordinates)?
    func hit(_ p: CGPoint) -> String? {
        let u = layout.u
        for id in order.reversed() {
            guard let b = bodies[id] else { continue }
            let hw = (GlassGeo.wt + 10) * u
            let top = layout.baseY - (GlassGeo.H + 38) * u
            let bottom = layout.baseY + (layout.compact ? 34 : 118) * layout.lu
            if abs(p.x - b.x) <= hw && p.y >= top && p.y <= bottom { return id }
        }
        return nil
    }

    func strawHit(_ p: CGPoint, id: String) -> Bool {
        guard let b = bodies[id] else { return false }
        var f = GlassFrame(id: id, state: .ok, c1: b.c1, c2: b.c2, garnish: .none, emptyText: "")
        f.strawWiggle = 0; f.tipped = b.tipped
        let sg = GlassPainter.StrawGeo(f)
        func toShelf(_ q: CGPoint) -> CGPoint {
            let r = rotate(q, about: .zero, by: b.tilt)
            return CGPoint(x: b.x + r.x * layout.u, y: layout.baseY - b.lift * 4.5 * layout.u + r.y * layout.u)
        }
        let a = toShelf(sg.p1), c = toShelf(sg.p2)
        let d = distance(p, a, c)
        // the part of the lower segment above the rim counts too
        let rimY = -GlassGeo.H + 6
        let t = (rimY - sg.p0.y) / (sg.p1.y - sg.p0.y)
        let mid = CGPoint(x: sg.p0.x + (sg.p1.x - sg.p0.x) * t, y: sg.p0.y + (sg.p1.y - sg.p0.y) * t)
        let d2 = distance(p, toShelf(mid), a)
        return min(d, d2) < 12 * max(0.8, layout.u)
    }

    private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        var t = l2 == 0 ? 0 : ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2
        t = t.clamped(0, 1)
        let cx = a.x + t * dx, cy = a.y + t * dy
        return hypot(p.x - cx, p.y - cy)
    }

    func touchBegan(at p: CGPoint) {
        guard let id = hit(p), bodies[id]?.lastState != nil else { touch = nil; return }
        var t = Touch(id: id, start: p, t0: clock)
        if bodies[id]?.lastState != .missing, strawHit(p, id: id) { t.straw = true }
        touch = t
        pointerX = p.x
        samples = [(clock, p.x)]
        endFling(commit: true)
    }

    func touchMoved(to p: CGPoint) {
        guard var t = touch else { return }
        if !t.moved && hypot(p.x - t.start.x, p.y - t.start.y) > 4 {
            t.moved = true
            if t.straw {
                strawDragID = t.id
            } else if bodies[t.id]?.lastState != .missing {
                beginDrag(t.id, at: t.start)
            }
        }
        touch = t
        if t.moved {
            if t.straw {
                strawPointer = p
                var target: String?
                if let h = hit(p), h != t.id, bodies[h]?.lastState != .missing { target = h }
                strawTargetID = target
            } else if dragID == t.id {
                pointerX = p.x
                samples.append((clock, p.x))
                if samples.count > 14 { samples.removeFirst() }
            }
        }
    }

    /// Returns what happened so the caller can react (select / refresh / swap colours).
    enum Outcome { case none, click(String), doubleClick(String), swap(String, String) }

    func touchEnded(at p: CGPoint) -> Outcome {
        guard let t = touch else { return .none }
        touch = nil
        if t.moved {
            if t.straw {
                let target = strawTargetID
                strawDragID = nil; strawTargetID = nil
                if let target { return .swap(t.id, target) }
                return .none
            }
            guard dragID == t.id else { return .none }
            // velocity from the last ~90 ms of samples
            let recent = samples.filter { clock - $0.t < 0.09 }
            var v: CGFloat = 0
            if let first = recent.first, let last = recent.last, last.t - first.t > 0.012 {
                v = (last.x - first.x) / CGFloat(last.t - first.t)
            }
            if abs(v) > 750 && !reduceMotion {
                flung = true
                var b = bodies[t.id]!
                b.vx = v.clamped(-2600, 2600)
                bodies[t.id] = b
                lastDragIndex = virtualOrder.firstIndex(of: t.id) ?? 0
            } else {
                endDrag()
            }
            return .none
        }
        // a click
        if let lc = lastClick, lc.id == t.id, clock - lc.t < 0.38 {
            lastClick = nil
            return .doubleClick(t.id)
        }
        lastClick = (t.id, clock)
        wobble(t.id)
        return .click(t.id)
    }

    private func beginDrag(_ id: String, at p: CGPoint) {
        dragID = id
        flung = false
        grabOffset = p.x - (bodies[id]?.x ?? p.x)
        pointerX = p.x
        lastDragIndex = order.filter { !missing.contains($0) }.firstIndex(of: id) ?? 0
        if var b = bodies[id] { b.slosh = max(b.slosh, 2); bodies[id] = b }
    }

    private func endDrag() {
        guard dragID != nil else { return }
        commitOrder()
        dragID = nil
        flung = false
    }

    private func endFling(commit: Bool = true) {
        guard flung else { if dragID != nil && touch == nil { endDrag() }; return }
        flung = false
        if commit { commitOrder() }
        dragID = nil
    }

    private func commitOrder() {
        let present = virtualOrder.filter { !missing.contains($0) }
        let newOrder = present + order.filter { missing.contains($0) }
        if newOrder != order {
            order = newOrder
            onCommitOrder?(present)
        }
    }

    // MARK: hover, click, scroll, keys

    func hover(at p: CGPoint?) {
        if let p {
            hoverPoint = p
            hoverID = dragID == nil ? hit(p) : nil
        } else {
            hoverID = nil
        }
    }

    func wobble(_ id: String) {
        guard var b = bodies[id] else { return }
        if !reduceMotion {
            b.kickSign = -b.kickSign
            b.tiltV += b.kickSign * 1.45
            b.surfV += -b.kickSign * 2.1
            b.slosh = max(b.slosh, 6.5)
            addBurst(&b, kind: .fizz, count: 14)
        } else {
            addBurst(&b, kind: .fizz, count: 0)
        }
        bodies[id] = b
    }

    func slosh(_ id: String) {
        guard var b = bodies[id] else { return }
        if !reduceMotion {
            b.kickSign = -b.kickSign
            b.tiltV += b.kickSign * 0.9
            b.surfV += b.kickSign * 2.6
            b.slosh = max(b.slosh, 8.5)
            addBurst(&b, kind: .fizz, count: 10)
        }
        bodies[id] = b
    }

    func scroll(at p: CGPoint, dx: CGFloat, dy: CGFloat) {
        guard !reduceMotion, let id = hit(p), var b = bodies[id], b.lastState != .missing else { return }
        let d = abs(dx) > abs(dy) ? dx : -dy
        b.peek = (b.peek + d * 0.0035).clamped(-0.26, 0.26)
        b.lastScroll = clock
        bodies[id] = b
    }

    // MARK: test hooks

    func simulateDrag(id: String, dx: CGFloat, duration: Double, release: Bool, startTime: Double) -> Double {
        guard let b = bodies[id] else { return startTime }
        let start = CGPoint(x: b.x, y: layout.baseY - 40 * layout.u)
        var t = startTime
        advance(to: t)
        touchBegan(at: start)
        touchMoved(to: CGPoint(x: start.x + 6, y: start.y))
        let steps = Int(duration * 60)
        for i in 1...max(1, steps) {
            t += duration / Double(max(1, steps))
            let ease = CGFloat(smoothstep(0, 1, Double(i) / Double(max(1, steps))))
            touchMoved(to: CGPoint(x: start.x + 6 + (dx - 6) * ease, y: start.y))
            advance(to: t)
        }
        if release { _ = touchEnded(at: CGPoint(x: start.x + dx, y: start.y)) }
        return t
    }

    // MARK: frames

    func frames(displays: [GlassDisplay], time: Double, emptyText: String, selected: String?, animated: Bool) -> [GlassFrame] {
        var out: [GlassFrame] = []
        for d in displays {
            guard let b = bodies[d.id] else { continue }
            var f = GlassFrame(id: d.id, state: d.state, c1: currentC1(b), c2: currentC2(b), garnish: d.garnish, emptyText: emptyText)
            f.x = b.x; f.baseY = layout.baseY; f.u = layout.u
            f.tilt = b.tilt; f.lift = b.lift.clamped(0, 1.1)
            f.surf = b.surf; f.slosh = b.slosh; f.foam = b.foam
            f.level = b.level
            f.ripple = b.ripple; f.hoverX = b.hoverLocalX
            if let ps = b.pourStart { f.pour = CGFloat((time - ps) / 0.9); if f.pour! > 1 || f.pour! < 0 { f.pour = nil } }
            f.pourC1 = b.pourC1; f.pourC2 = b.pourC2
            f.rimGlow = b.rimGlow
            f.tipped = b.tipped.clamped(0, 1.06)
            if let ws = b.wiggleStart {
                let tau = time - ws
                if tau >= 0 && tau < 1.0 { f.strawWiggle = CGFloat(sin(tau * 22) * exp(-tau * 4.2) * 0.075) }
            }
            f.bursts = b.bursts
            f.selected = d.id == selected
            f.targetGlow = b.targetGlow
            f.dim = d.stale ? 0.62 : 1
            f.low = d.state == .low
            f.time = time
            f.animated = animated && !reduceMotion
            out.append(f)
        }
        // the glass being dragged (or hovered) is drawn last
        let top = dragID ?? strawDragID ?? hoverID
        out.sort { a, b in
            if a.id == top { return false }
            if b.id == top { return true }
            return a.x < b.x
        }
        return out
    }

    func body(_ id: String) -> Body? { bodies[id] }
    /// True while anything on the shelf is moving, so the view can drop to a lower frame rate when it's calm.
    var isBusy: Bool {
        if dragID != nil || strawDragID != nil { Trace.hit("busy:drag"); return true }
        for b in bodies.values {
            if abs(b.vx) > 2 { Trace.hit("busy:vx"); return true }
            if abs(b.tiltV) > 0.02 || abs(b.tilt) > 0.004 { Trace.hit("busy:tilt"); return true }
            if abs(b.surfV) > 0.03 || abs(b.surf) > 0.004 { Trace.hit("busy:surf"); return true }
            if abs(b.liftV) > 0.02 { Trace.hit("busy:lift"); return true }
            if abs(b.levelV) > 0.02 { Trace.hit("busy:levelV"); return true }
            if b.slosh > 0.03 { Trace.hit("busy:slosh"); return true }
            if b.foam > 0.03 { Trace.hit("busy:foam"); return true }
            if !b.bursts.isEmpty { Trace.hit("busy:bursts"); return true }
            if b.pourStart != nil { Trace.hit("busy:pour"); return true }
            if b.colourT < 1 { Trace.hit("busy:colour"); return true }
            if b.rimGlow > 0.03 { Trace.hit("busy:rim"); return true }
            if abs(b.tippedV) > 0.02 { Trace.hit("busy:tipped"); return true }
            if b.wiggleStart != nil { Trace.hit("busy:wiggle"); return true }
            if abs(b.peek) > 0.004 { Trace.hit("busy:peek"); return true }
        }
        return false
    }
}
