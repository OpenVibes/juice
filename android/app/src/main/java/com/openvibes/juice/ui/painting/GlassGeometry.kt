package com.openvibes.juice.ui.painting

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Path
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * The tumbler in nominal units, ported directly from `GlassGeometry.swift`.
 * Origin = centre of the bottom; y grows downward (the glass occupies negative y).
 */
object GlassGeo {
    const val H = 232f           // outer height
    const val WT = 67f           // half width at the rim
    const val WB = 49f           // half width at the base
    const val BASE_T = 17f       // heavy glass bottom
    const val WALL = 4.4f
    const val RIM_RY = 9f        // perspective of the rim ellipse
    const val CORNER = 16f
    const val HEADROOM = 64f     // space above rim for straw & garnish
    const val PAINTED_HEIGHT = H + HEADROOM + RIM_RY

    fun outerHW(y: Float): Float = WB + (WT - WB) * ((-y / H).coerceIn(0f, 1f))
    fun innerHW(y: Float): Float = outerHW(y) - WALL

    fun trapezoid(
        topY: Float,
        topHW: Float,
        bottomY: Float,
        bottomHW: Float,
        radius: Float,
    ): Path {
        val p = Path()
        val tl = Offset(-topHW, topY)
        val tr = Offset(topHW, topY)
        val bl = Offset(-bottomHW, bottomY)
        val br = Offset(bottomHW, bottomY)
        fun norm(a: Offset, b: Offset): Offset {
            val dx = b.x - a.x
            val dy = b.y - a.y
            val l = maxOf(0.001f, sqrt(dx * dx + dy * dy))
            return Offset(dx / l, dy / l)
        }
        val dl = norm(tl, bl)
        val dr = norm(tr, br)
        p.moveTo(tl.x, tl.y)
        p.lineTo(bl.x - dl.x * radius, bl.y - dl.y * radius)
        p.quadraticTo(bl.x, bl.y, bl.x + radius, bl.y)
        p.lineTo(br.x - radius, br.y)
        p.quadraticTo(br.x, br.y, br.x - dr.x * radius, br.y - dr.y * radius)
        p.lineTo(tr.x, tr.y)
        p.close()
        return p
    }

    val outerPath: Path by lazy { trapezoid(-H, WT, 0f, WB, CORNER) }
    val innerPath: Path by lazy { trapezoid(-H, innerHW(-H), -BASE_T, innerHW(-BASE_T), 11f) }
    val basePath: Path by lazy { trapezoid(-BASE_T, innerHW(-BASE_T), 0f, WB - 1f, CORNER - 2f) }

    fun arc(
        cx: Float,
        cy: Float,
        rx: Float,
        ry: Float,
        from: Double,
        to: Double,
        steps: Int = 36,
    ): Path {
        val p = Path()
        for (i in 0..steps) {
            val t = from + (to - from) * i.toDouble() / steps.toDouble()
            val x = cx + rx * cos(t).toFloat()
            val y = cy + ry * sin(t).toFloat()
            if (i == 0) p.moveTo(x, y) else p.lineTo(x, y)
        }
        return p
    }

    fun ellipse(cx: Float, cy: Float, rx: Float, ry: Float): Path =
        Path().apply { addOval(Rect(cx - rx, cy - ry, cx + rx, cy + ry)) }
}

/** Deterministic PRNG matching `Hash` in `GlassGeometry.swift` so bubbles stay stable. */
object GlassHash {
    fun h01(seed: ULong, k: Int): Double {
        var z = seed + k.toLong().toULong() * 0x9E37_79B9_7F4A_7C15uL
        z = (z xor (z shr 30)) * 0xBF58_476D_1CE4_E5B9uL
        z = (z xor (z shr 27)) * 0x94D0_49BB_1331_11EBuL
        z = z xor (z shr 31)
        return (z shr 11).toDouble() / (1L shl 53).toDouble()
    }

    fun seed(s: String): ULong {
        var h = 1469598103934665603uL
        for (b in s.toByteArray(Charsets.UTF_8)) {
            h = (h xor (b.toInt() and 0xFF).toULong()) * 1099511628211uL
        }
        return h
    }
}

fun smoothstep(a: Double, b: Double, x: Double): Double {
    val t = ((x - a) / (b - a)).coerceIn(0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)
}

fun rotatePoint(p: Offset, about: Offset, byRad: Float): Offset {
    val dx = p.x - about.x
    val dy = p.y - about.y
    val c = cos(byRad)
    val s = sin(byRad)
    return Offset(about.x + dx * c - dy * s, about.y + dx * s + dy * c)
}

const val TWO_PI = 2.0 * PI
