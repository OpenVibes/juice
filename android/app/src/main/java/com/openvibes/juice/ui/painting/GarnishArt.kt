package com.openvibes.juice.ui.painting

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import com.openvibes.juice.data.GarnishKind
import com.openvibes.juice.data.RgbColor
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Port of `GarnishArt.swift`: local origin touches the glass rim, grows upward (negative y). */
object GarnishArt {
    private fun hex(s: String, alpha: Double = 1.0): Color =
        Color(RgbColor.fromHex(s).withAlpha(alpha).toArgbInt())

    private fun wedge(r: Float, fromRad: Float, toRad: Float): Path {
        val p = Path()
        p.moveTo(0f, 0f)
        val steps = 12
        for (i in 0..steps) {
            val a = fromRad + (toRad - fromRad) * i / steps
            p.lineTo(cos(a) * r, sin(a) * r)
        }
        p.close()
        return p
    }

    fun DrawScope.drawGarnish(kind: GarnishKind, time: Double = 0.0) {
        when (kind) {
            GarnishKind.CITRUS_WHEEL -> drawCitrus()
            GarnishKind.MINT -> drawMint(time)
            GarnishKind.BERRIES -> drawBerries()
            GarnishKind.STAR_FRUIT -> drawStarFruit()
            GarnishKind.LEMON_WEDGE -> drawLemon()
            GarnishKind.CHERRY -> drawCherries()
            GarnishKind.NONE -> Unit
        }
    }

    private fun DrawScope.drawCitrus() {
        val r = 19f
        withTransform({
            translate(0f, -r + 5f)
            rotate(degrees = Math.toDegrees(-0.2).toFloat(), pivot = Offset.Zero)
        }) {
            drawOval(hex("#000000", 0.18), Offset(-r + 1.5f, -r + 4f), Size(2 * r, 2 * r))
            drawCircle(hex("#F08A24"), r, Offset.Zero)
            drawCircle(hex("#FFE8C0"), r - 1.6f, Offset.Zero)
            val fr = r - 4f
            drawCircle(hex("#FBB447"), fr, Offset.Zero)
            val n = 9
            val segBrush = Brush.radialGradient(
                listOf(hex("#FFD27A"), hex("#F7A233")),
                center = Offset.Zero,
                radius = fr,
            )
            for (i in 0 until n) {
                val a0 = (i.toFloat() / n) * TWO_PI.toFloat() + 0.085f
                val a1 = ((i + 1).toFloat() / n) * TWO_PI.toFloat() - 0.085f
                drawPath(wedge(fr - 0.9f, a0, a1), segBrush)
                val am = (a0 + a1) / 2f
                drawLine(
                    hex("#FFFFFF", 0.22),
                    Offset(cos(am) * 4f, sin(am) * 4f),
                    Offset(cos(am) * (fr - 4f), sin(am) * (fr - 4f)),
                    strokeWidth = 0.8f,
                )
            }
            drawCircle(hex("#FFE8C0"), 1.6f, Offset.Zero)
            drawLine(hex("#7A3A08", 0.55), Offset(0f, 1f), Offset(0f, r + 1f), strokeWidth = 1.5f)
            drawPath(
                GlassGeo.arc(0f, 0f, r - 0.8f, r - 0.8f, PI * 1.05, PI * 1.55, 14),
                hex("#FFFFFF", 0.5),
                style = Stroke(width = 1.4f, cap = StrokeCap.Round),
            )
        }
    }

    private fun DrawScope.drawLeaf(len: Float, wid: Float, angleRad: Float, tint: Double) {
        withTransform({
            rotate(degrees = Math.toDegrees(angleRad.toDouble()).toFloat(), pivot = Offset.Zero)
        }) {
            val p = Path().apply {
                moveTo(0f, 0f)
                cubicTo(wid * 1.5f, -len * 0.25f, wid * 0.9f, -len * 0.85f, 0f, -len)
                cubicTo(-wid * 0.9f, -len * 0.85f, -wid * 1.5f, -len * 0.25f, 0f, 0f)
                close()
            }
            val dark = Color(RgbColor.fromHex("#1F8A5E").lighter(tint * 0.2).toArgbInt())
            val light = Color(RgbColor.fromHex("#62DDA6").lighter(tint * 0.1).toArgbInt())
            drawPath(
                p,
                Brush.linearGradient(
                    listOf(light, dark),
                    start = Offset(-wid, -len),
                    end = Offset(wid, 0f),
                ),
            )
            drawPath(p, hex("#14583D", 0.45), style = Stroke(0.8f))
            drawLine(hex("#14583D", 0.55), Offset(0f, -2f), Offset(0f, -len + 4f), strokeWidth = 1f)
            for (i in 1..3) {
                val y = -len * i / 4.4f
                drawLine(hex("#14583D", 0.30), Offset(0f, y), Offset(wid * 0.62f, y - len * 0.13f), strokeWidth = 0.7f)
                drawLine(hex("#14583D", 0.30), Offset(0f, y), Offset(-wid * 0.62f, y - len * 0.13f), strokeWidth = 0.7f)
            }
        }
    }

    private fun DrawScope.drawMint(time: Double) {
        val sway = (sin(time * 1.1) * 0.03).toFloat()
        drawLeaf(29f, 10f, -0.78f + sway, 0.2)
        drawLeaf(27f, 9.5f, 0.74f - sway, 0.0)
        drawLeaf(37f, 13f, -0.08f + sway * 0.5f, 0.1)
        drawLeaf(17f, 6.5f, 0.34f, 0.35)
    }

    private fun DrawScope.drawBerry(c: Offset, r: Float) {
        drawCircle(hex("#000000", 0.2), r, Offset(c.x + 1f, c.y + 2.5f))
        drawCircle(
            Brush.radialGradient(
                listOf(hex("#7C86F7"), hex("#4254D6"), hex("#2A2F94")),
                center = Offset(c.x - r * 0.35f, c.y - r * 0.4f),
                radius = r * 1.5f,
            ),
            r,
            c,
        )
        drawCircle(hex("#C9CCFF", 0.10), r * 0.9f, c)
        val crown = Path().apply {
            for (i in 0 until 5) {
                val a = (i.toDouble() / 5.0) * TWO_PI - PI / 2.0
                val x = c.x + (cos(a) * r * 0.36f).toFloat()
                val y = c.y - r * 0.12f + (sin(a) * r * 0.36f).toFloat()
                if (i == 0) moveTo(x, y) else lineTo(x, y)
            }
            close()
        }
        drawPath(crown, hex("#1D2068", 0.9))
        drawOval(
            hex("#FFFFFF", 0.5),
            Offset(c.x - r * 0.62f, c.y - r * 0.7f),
            Size(r * 0.42f, r * 0.3f),
        )
    }

    private fun DrawScope.drawBerries() {
        drawLine(hex("#000000", 0.25), Offset(-22f, -40f), Offset(30f, 14f), strokeWidth = 3f, cap = StrokeCap.Round)
        drawLine(hex("#EBD8AE"), Offset(-22f, -40f), Offset(30f, 14f), strokeWidth = 2.2f, cap = StrokeCap.Round)
        drawCircle(hex("#FF6F91"), 4f, Offset(-22f, -41f))
        drawBerry(Offset(-13f, -27f), 11f)
        drawBerry(Offset(1.5f, -12f), 10f)
    }

    private fun starPath(ro: Float, ri: Float): Path = Path().apply {
        for (i in 0 until 10) {
            val a = (i.toDouble() / 10.0) * TWO_PI - PI / 2.0
            val r = if (i % 2 == 0) ro else ri
            val x = (cos(a) * r).toFloat()
            val y = (sin(a) * r).toFloat()
            if (i == 0) moveTo(x, y) else lineTo(x, y)
        }
        close()
    }

    private fun DrawScope.drawStarFruit() {
        withTransform({
            translate(0f, -15f)
            rotate(degrees = Math.toDegrees(-0.22).toFloat(), pivot = Offset.Zero)
        }) {
            val rim = starPath(19f, 11f)
            withTransform({ translate(1.2f, 3f) }) {
                drawPath(rim, hex("#000000", 0.2))
            }
            drawPath(rim, hex("#D9C23A"))
            drawPath(rim, hex("#D9C23A"), style = Stroke(width = 4f, join = StrokeJoin.Round))
            val inner = starPath(15.5f, 8.5f)
            drawPath(
                inner,
                Brush.radialGradient(
                    listOf(hex("#FFF3A0"), hex("#F4DE55")),
                    center = Offset.Zero,
                    radius = 16f,
                ),
            )
            drawPath(inner, hex("#F4DE55"), style = Stroke(width = 3f, join = StrokeJoin.Round))
            for (i in 0 until 5) {
                val a = (i.toDouble() / 5.0) * TWO_PI - PI / 2.0
                drawLine(
                    hex("#B79E1F", 0.3),
                    Offset.Zero,
                    Offset((cos(a) * 13f).toFloat(), (sin(a) * 13f).toFloat()),
                    strokeWidth = 0.8f,
                )
            }
            drawCircle(hex("#FFF8C8", 0.9), 2f, Offset.Zero)
            drawLine(hex("#6B5A10", 0.5), Offset(0f, 0f), Offset(0f, 20f), strokeWidth = 1.4f)
        }
    }

    private fun DrawScope.drawLemon() {
        val r = 22f
        withTransform({
            translate(0f, -2f)
            rotate(degrees = Math.toDegrees(-0.14).toFloat(), pivot = Offset.Zero)
        }) {
            val dome = Path().apply {
                moveTo(-r, 0f)
                arcTo(Rect(-r, -r, r, r), 180f, 180f, false)
                close()
            }
            withTransform({ translate(1f, 2.5f) }) {
                drawPath(dome, hex("#000000", 0.2))
            }
            drawPath(dome, hex("#EDCB2B"))
            val pith = Path().apply {
                moveTo(-r + 2f, 0f)
                arcTo(Rect(-r + 2f, -r + 2f, r - 2f, r - 2f), 180f, 180f, false)
                close()
            }
            drawPath(pith, hex("#FFF3B8"))
            val fr = r - 4f
            val n = 6
            val brush = Brush.radialGradient(
                listOf(hex("#FFF08A"), hex("#F7DA3C")),
                center = Offset.Zero,
                radius = fr,
            )
            for (i in 0 until n) {
                val a0 = PI.toFloat() + (i.toFloat() / n) * PI.toFloat() + 0.07f
                val a1 = PI.toFloat() + ((i + 1).toFloat() / n) * PI.toFloat() - 0.07f
                drawPath(wedge(fr, a0, a1), brush)
            }
            drawPath(
                GlassGeo.arc(0f, 0f, r - 1f, r - 1f, PI * 1.1, PI * 1.5, 12),
                hex("#FFFFFF", 0.55),
                style = Stroke(width = 1.4f, cap = StrokeCap.Round),
            )
            drawLine(hex("#8A7410", 0.5), Offset(0f, 0f), Offset(0f, -r * 0.72f), strokeWidth = 1.4f)
        }
    }

    private fun DrawScope.drawCherries() {
        val top = Offset(2f, -44f)
        fun cherry(c: Offset, r: Float) {
            val stem = Path().apply {
                moveTo(c.x, c.y - r + 1f)
                quadraticTo((c.x + top.x) / 2f + 4f, c.y - r - 12f, top.x, top.y)
            }
            drawPath(stem, hex("#4E7A2E"), style = Stroke(width = 1.8f, cap = StrokeCap.Round))
            drawCircle(hex("#000000", 0.2), r, Offset(c.x + 1f, c.y + 2.5f))
            drawCircle(
                Brush.radialGradient(
                    listOf(hex("#FF5A6B"), hex("#C21E3A"), hex("#7E0F26")),
                    center = Offset(c.x - r * 0.3f, c.y - r * 0.4f),
                    radius = r * 1.5f,
                ),
                r,
                c,
            )
            drawOval(
                hex("#FFFFFF", 0.6),
                Offset(c.x - r * 0.6f, c.y - r * 0.7f),
                Size(r * 0.45f, r * 0.3f),
            )
        }
        cherry(Offset(-11f, -13f), 11f)
        cherry(Offset(11f, -10f), 10.5f)
        drawOval(hex("#5F9238"), Offset(top.x - 5f, top.y - 1.5f), Size(10f, 6f))
    }
}
