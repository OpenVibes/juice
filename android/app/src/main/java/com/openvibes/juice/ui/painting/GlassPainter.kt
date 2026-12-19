package com.openvibes.juice.ui.painting

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Paint as ComposePaint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.nativeCanvas
import com.openvibes.juice.data.GarnishKind
import com.openvibes.juice.data.GlassState
import com.openvibes.juice.data.RgbColor
import com.openvibes.juice.ui.painting.GarnishArt.drawGarnish
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

data class GlassFrame(
    val id: String,
    val state: GlassState,
    val c1: RgbColor,
    val c2: RgbColor?,
    val garnish: GarnishKind,
    val emptyText: String,
    val x: Float = 0f,
    val baseY: Float = 0f,
    val u: Float = 1f,
    val level: Float = 0f,
    val tilt: Float = 0f,
    val surf: Float = 0f,
    val slosh: Float = 0f,
    val tipped: Float = 0f,
    val dim: Float = 1f,
    val low: Boolean = false,
    val selected: Boolean = false,
    val time: Double = 3.3,
    val animated: Boolean = true,
)

enum class GlassPaintMode { FULL, REFLECTION }

/** Faithful Compose Canvas port of `GlassPainter.swift`. */
object GlassPainter {
    private val GRAPEFRUIT = RgbColor.fromHex("#FF6F91")
    private val CREAM_PAPER_TOP = RgbColor.fromHex("#FBF1E4")
    private val CREAM_PAPER_BOT = RgbColor.fromHex("#EBDAC5")
    private val CREAM_BADGE_BOT = RgbColor.fromHex("#E8D6C0")
    private val STICKER_INK = RgbColor.fromHex("#2B1B20")
    private val STRAW_CREAM = RgbColor.fromHex("#F7F0EC")
    private val FROST_GREY = RgbColor.fromHex("#9A8F92")
    private val TAPE_COLOR = RgbColor.fromHex("#FFD9A0")

    private fun RgbColor.toCompose(alphaMul: Double = 1.0): Color =
        Color(withAlpha(alphaMul).toArgbInt())

    fun DrawScope.drawGlassWithReflection(f: GlassFrame, reflectionHeight: Float = 86f * f.u) {
        // Soft inverted reflection on the bar surface
        val k = 0.48f
        val rh = reflectionHeight
        drawIntoCanvas { canvas ->
            val layerBounds = Rect(
                f.x - (GlassGeo.WT + 32f) * f.u,
                f.baseY - 2f,
                f.x + (GlassGeo.WT + 32f) * f.u,
                f.baseY + rh + 4f,
            )
            canvas.saveLayer(layerBounds, ComposePaint())
            clipRect(layerBounds.left, layerBounds.top, layerBounds.right, layerBounds.bottom) {
                withTransform({
                    translate(0f, f.baseY * (1f + k))
                    scale(1f, -k, pivot = Offset(f.x, 0f))
                }) {
                    drawGlass(f, GlassPaintMode.REFLECTION)
                }
            }
            drawRect(
                Brush.verticalGradient(
                    listOf(Color.White.copy(alpha = if (f.state == GlassState.MISSING) 0.14f else 0.28f), Color.Transparent),
                    startY = f.baseY,
                    endY = f.baseY + rh,
                ),
                topLeft = Offset(layerBounds.left, layerBounds.top),
                size = Size(layerBounds.width, layerBounds.height),
                blendMode = BlendMode.DstIn,
            )
            canvas.restore()
        }
        drawGlass(f, GlassPaintMode.FULL)
    }

    fun DrawScope.drawGlass(f: GlassFrame, mode: GlassPaintMode = GlassPaintMode.FULL) {
        if (f.state == GlassState.MISSING) {
            drawGhost(f, mode)
            return
        }
        if (mode != GlassPaintMode.REFLECTION) {
            drawContactShadow(f)
        }
        withTransform({
            translate(f.x, f.baseY)
            scale(f.u, f.u, pivot = Offset.Zero)
            if (f.tilt != 0f) rotate(degrees = Math.toDegrees(f.tilt.toDouble()).toFloat(), pivot = Offset.Zero)
        }) {
            val h = GlassGeo.H
            val frosted = f.state == GlassState.ERROR
            val empty = f.state == GlassState.EMPTY
            val hasLiquid = !empty && !frosted && f.level > 0.004f

            // 0. Faint body of the glass
            drawPath(
                GlassGeo.outerPath,
                Brush.horizontalGradient(
                    listOf(
                        Color.White.copy(alpha = 0.075f),
                        Color.White.copy(alpha = 0.018f),
                        Color.White.copy(alpha = 0.06f),
                    ),
                    startX = -GlassGeo.WT,
                    endX = GlassGeo.WT,
                ),
            )

            // 1. Back rim
            drawPath(
                GlassGeo.arc(0f, -h, GlassGeo.WT, GlassGeo.RIM_RY, PI, TWO_PI),
                Color.White.copy(alpha = 0.34f),
                style = Stroke(1.6f),
            )

            val surface = if (hasLiquid) Surface(f) else null

            // 2. Straw behind the juice
            drawStraw(f, surface, phase = 0)

            // 3. Liquid + refracted straw segment
            if (surface != null) {
                drawLiquid(f, surface, mode, frosted)
                drawStraw(f, surface, phase = 1)
            }

            // 4. Empty glass residue (film + drips + bottom drops)
            if (empty) drawResidue(f)

            // 5. Front glass walls, heavy base, shine streaks, rim lip
            drawGlassFront(f, frosted, hasLiquid)

            // 6. Stickers
            if (mode == GlassPaintMode.FULL) {
                if (empty) drawSticker(f)
                else if (frosted) drawQuestion()
            }

            // 7. Garnish
            if (f.garnish != GarnishKind.NONE) {
                withTransform({
                    translate(-GlassGeo.WT + 16f, -h + 2f)
                    rotate(degrees = Math.toDegrees(-0.1).toFloat(), pivot = Offset.Zero)
                }) {
                    drawGarnish(f.garnish, time = if (f.animated) f.time else 0.0)
                }
            }
        }
    }

    private fun DrawScope.drawContactShadow(f: GlassFrame) {
        withTransform({
            translate(f.x, f.baseY + 3f * f.u)
            scale(1f, 0.17f, pivot = Offset.Zero)
        }) {
            val r = (GlassGeo.WB + 20f) * f.u
            drawCircle(
                Brush.radialGradient(
                    0.0f to Color.Black.copy(alpha = 0.62f),
                    0.15f to Color.Black.copy(alpha = 0.56f),
                    0.6f to Color.Black.copy(alpha = 0.25f),
                    1.0f to Color.Transparent,
                    center = Offset.Zero,
                    radius = r,
                ),
                radius = r,
                center = Offset.Zero,
            )
        }
        if (f.selected) {
            withTransform({
                translate(f.x, f.baseY + 5f * f.u)
                scale(1f, 0.17f, pivot = Offset.Zero)
            }) {
                val rr = (GlassGeo.WB + 26f) * f.u
                drawCircle(
                    f.c1.lighter(0.25).toCompose(0.85),
                    radius = rr,
                    center = Offset.Zero,
                    style = Stroke(7f),
                )
            }
        }
    }

    private class Surface(f: GlassFrame) {
        val yL: Float
        val hw: Float
        val ry: Float
        val front: ArrayList<Offset>
        val back: ArrayList<Offset>
        val phiLocal: Float

        init {
            val floorY = -GlassGeo.BASE_T
            val lvl = f.level.coerceIn(0f, 1f)
            yL = floorY - lvl * (GlassGeo.H - GlassGeo.BASE_T - 15f)
            hw = GlassGeo.innerHW(yL)
            ry = max(1.6f, hw * 0.118f)
            phiLocal = (f.surf - f.tilt).coerceIn(-0.62f, 0.62f)
            val n = 42
            val ext = hw + 8f
            val ampScale = if (f.animated) min(1f, f.level * 7f) else 0f
            val idle = if (f.animated) 1.15f else 0f
            val t = f.time.toFloat()

            fun wave(x: Float): Float {
                var w = idle * ampScale * (sin(x * 0.085f + t * 1.9f) + 0.65f * sin(x * 0.147f - t * 2.7f + 1.3f))
                w += f.slosh * ampScale * 0.85f * sin(x * 0.062f + t * 5.4f) * (0.55f + 0.45f * cos(x * 0.03f))
                return w
            }

            front = ArrayList(n + 1)
            back = ArrayList(n + 1)
            val c = Offset(0f, yL)
            for (i in 0..n) {
                val x = -ext + 2f * ext * i / n
                val uu = min(1f, abs(x) / max(1f, hw))
                val e = sqrt(max(0f, 1f - uu * uu))
                val w = wave(x)
                front.add(rotatePoint(Offset(x, yL + ry * e + w), c, phiLocal))
                back.add(rotatePoint(Offset(x, yL - ry * e + w * 0.8f), c, phiLocal))
            }
        }

        val bodyPath: Path by lazy {
            Path().apply {
                moveTo(front[0].x, front[0].y)
                for (i in 1 until front.size) lineTo(front[i].x, front[i].y)
                lineTo(front.last().x + 30f, 60f)
                lineTo(front[0].x - 30f, 60f)
                close()
            }
        }

        val facePath: Path by lazy {
            Path().apply {
                moveTo(back[0].x, back[0].y)
                for (i in 1 until back.size) lineTo(back[i].x, back[i].y)
                for (i in front.lastIndex downTo 0) lineTo(front[i].x, front[i].y)
                close()
            }
        }

        val frontCurve: Path by lazy {
            Path().apply {
                moveTo(front[0].x, front[0].y)
                for (i in 1 until front.size) lineTo(front[i].x, front[i].y)
            }
        }

        val backCurve: Path by lazy {
            Path().apply {
                moveTo(back[0].x, back[0].y)
                for (i in 1 until back.size) lineTo(back[i].x, back[i].y)
            }
        }

        val bandPath: Path by lazy {
            Path().apply {
                moveTo(front[0].x, front[0].y)
                for (i in 1 until front.size) lineTo(front[i].x, front[i].y)
                for (i in front.lastIndex downTo 0) lineTo(front[i].x, front[i].y + 7f)
                close()
            }
        }
    }

    private fun liquidColours(f: GlassFrame): Pair<RgbColor, RgbColor> {
        val dimAmount = if (f.low) 0.20 else 0.0
        val top = (f.c2 ?: f.c1.lighter(0.06)).darker(dimAmount)
        val bottom = (if (f.c2 != null) f.c1 else f.c1.darker(0.14)).darker(dimAmount)
        return top to bottom
    }

    private fun DrawScope.drawLiquid(
        f: GlassFrame,
        s: Surface,
        mode: GlassPaintMode,
        frosted: Boolean,
    ) {
        clipPath(GlassGeo.innerPath) {
            val (top, bottom) = liquidColours(f)
            val body = s.bodyPath
            val alpha = f.dim.toDouble() * (if (frosted) 0.55 else 1.0)

            val bodyBrush = if (f.c2 != null) {
                Brush.verticalGradient(
                    0.0f to top.toCompose(alpha),
                    0.30f to top.toCompose(alpha),
                    0.50f to top.mix(bottom, 0.5).toCompose(alpha),
                    0.72f to bottom.toCompose(alpha),
                    1.0f to bottom.darker(0.12).toCompose(alpha),
                    startY = s.yL - 6f,
                    endY = -GlassGeo.BASE_T,
                )
            } else {
                Brush.verticalGradient(
                    0.0f to top.toCompose(alpha),
                    0.35f to f.c1.darker(if (f.low) 0.2 else 0.02).toCompose(alpha),
                    1.0f to bottom.toCompose(alpha),
                    startY = s.yL - 6f,
                    endY = -GlassGeo.BASE_T,
                )
            }
            drawPath(body, bodyBrush)

            // Cylindrical shading
            drawPath(
                body,
                Brush.horizontalGradient(
                    0.0f to Color.Black.copy(alpha = 0.34f * alpha.toFloat()),
                    0.28f to Color.Transparent,
                    0.42f to Color.White.copy(alpha = 0.06f * alpha.toFloat()),
                    0.62f to Color.Transparent,
                    1.0f to Color.Black.copy(alpha = 0.30f * alpha.toFloat()),
                    startX = -GlassGeo.WT,
                    endX = GlassGeo.WT,
                ),
            )

            // Soft light from surface
            drawPath(
                s.bandPath,
                Brush.verticalGradient(
                    listOf(Color.White.copy(alpha = 0.17f * alpha.toFloat()), Color.Transparent),
                    startY = s.yL,
                    endY = s.yL + s.ry + 8f,
                ),
            )

            // Top meniscus face
            val faceColor = (f.c2 ?: f.c1).lighter(if (f.low) 0.14 else 0.2).darker(if (f.low) 0.12 else 0.0)
            drawPath(
                s.facePath,
                Brush.verticalGradient(
                    listOf(faceColor.lighter(0.08).toCompose(alpha), faceColor.darker(0.10).toCompose(alpha)),
                    startY = s.yL - s.ry,
                    endY = s.yL + s.ry,
                ),
            )

            // Specular glint on the top face
            withTransform({
                translate(-s.hw * 0.28f, s.yL - s.ry * 0.25f)
                rotate(degrees = Math.toDegrees(s.phiLocal.toDouble()).toFloat(), pivot = Offset.Zero)
            }) {
                drawOval(
                    Color.White.copy(alpha = 0.17f * alpha.toFloat()),
                    topLeft = Offset(-s.hw * 0.34f, -s.ry * 0.28f),
                    size = Size(s.hw * 0.68f, s.ry * 0.5f),
                )
            }

            drawPath(s.backCurve, Color.White.copy(alpha = 0.14f * alpha.toFloat()), style = Stroke(1f))
            drawPath(s.frontCurve, Color.White.copy(alpha = 0.55f * alpha.toFloat()), style = Stroke(1.3f))

            if (mode == GlassPaintMode.FULL && !frosted) {
                clipPath(body) {
                    val floorY = -GlassGeo.BASE_T
                    val seed = GlassHash.seed(f.id)
                    val t = if (f.animated) f.time else 3.3
                    val travel = max(8f, floorY - s.yL - 2f)
                    val nb = (4 + f.level * 15).toInt()
                    for (k in 0 until nb) {
                        val sp = 15.0 + 22.0 * GlassHash.h01(seed, k * 4 + 1)
                        val ph = GlassHash.h01(seed, k * 4 + 2)
                        val r = (1.1 + 2.3 * GlassHash.h01(seed, k * 4 + 3)).toFloat()
                        val xf = (GlassHash.h01(seed, k * 4 + 4) * 2.0 - 1.0).toFloat()
                        val d = (t * sp + ph * travel) % travel
                        val y = floorY - 3f - d.toFloat()
                        val wob = (sin(t * 1.7 + k) * 1.6).toFloat()
                        val hwAt = GlassGeo.innerHW(y) - r - 3f
                        val x = xf * hwAt * 0.92f + wob
                        val fade = min(1f, (y - s.yL) / 7f) * min(1f, (floorY - y) / 5f + 0.2f)
                        if (fade <= 0.02f) continue
                        drawCircle(Color.White.copy(alpha = 0.10f * fade), r, Offset(x, y))
                        drawCircle(Color.White.copy(alpha = 0.55f * fade), r, Offset(x, y), style = Stroke(0.7f))
                        drawCircle(
                            Color.White.copy(alpha = 0.70f * fade),
                            r * 0.25f,
                            Offset(x - r * 0.3f, y - r * 0.35f),
                        )
                    }
                    // Pulp flecks
                    val lightC = f.c1.lighter(0.4)
                    for (k in 0 until 7) {
                        val sp = 0.012 + 0.02 * GlassHash.h01(seed, 900 + k)
                        val ph = GlassHash.h01(seed, 910 + k)
                        val fr = (t * sp + ph) % 1.0
                        val y = floorY - 6f - fr.toFloat() * max(2f, travel - 8f)
                        val xx = sin(t * 0.21 * (0.6 + GlassHash.h01(seed, 920 + k)) + k * 1.7).toFloat() *
                            max(2f, GlassGeo.innerHW(y) - 12f)
                        val a = sin(fr * PI) * 0.32
                        drawOval(lightC.toCompose(a), Offset(xx - 2.4f, y - 1.1f), Size(4.8f, 2.2f))
                    }
                }
            }
        }
    }

    private fun DrawScope.drawStripedSegment(
        a: Offset,
        b: Offset,
        w: Float,
        c: RgbColor,
        alpha: Float = 1f,
    ) {
        val dx = b.x - a.x
        val dy = b.y - a.y
        val len = sqrt(dx * dx + dy * dy)
        val angleDeg = Math.toDegrees(atan2(dy.toDouble(), dx.toDouble())).toFloat()
        withTransform({
            translate(a.x, a.y)
            rotate(degrees = angleDeg, pivot = Offset.Zero)
        }) {
            val capsule = Path().apply {
                addRoundRect(
                    RoundRect(-w / 2f, -w / 2f, len + w / 2f, w / 2f, CornerRadius(w / 2f, w / 2f))
                )
            }
            val shadow = Path().apply {
                addRoundRect(
                    RoundRect(-w / 2f, -w / 2f + 1.2f, len + w / 2f, w / 2f + 1.2f, CornerRadius(w / 2f, w / 2f))
                )
            }
            drawPath(shadow, Color.Black.copy(alpha = 0.18f * alpha))
            clipPath(capsule) {
                drawRect(
                    STRAW_CREAM.toCompose(alpha.toDouble()),
                    topLeft = Offset(-w, -w),
                    size = Size(len + w * 2f, w * 2f),
                )
                val stripeColor = c.toCompose(alpha.toDouble())
                val period = 13f
                var x = -w - period
                while (x < len + w) {
                    val s = Path().apply {
                        moveTo(x, -w / 2f)
                        lineTo(x + period / 2f, -w / 2f)
                        lineTo(x + period / 2f + w * 0.7f, w / 2f)
                        lineTo(x + w * 0.7f, w / 2f)
                        close()
                    }
                    drawPath(s, stripeColor)
                    x += period
                }
                drawRect(
                    Brush.verticalGradient(
                        listOf(
                            Color.White.copy(alpha = 0.38f * alpha),
                            Color.Transparent,
                            Color.Black.copy(alpha = 0.22f * alpha),
                        ),
                        startY = -w / 2f,
                        endY = w / 2f,
                    ),
                    topLeft = Offset(-w, -w / 2f),
                    size = Size(len + w * 2f, w),
                )
            }
        }
    }

    private fun DrawScope.drawStraw(f: GlassFrame, surface: Surface?, phase: Int) {
        val a = 0.34f
        val p0 = Offset(-29f, -GlassGeo.BASE_T - 3f)
        val len1 = (GlassGeo.H + 16f - GlassGeo.BASE_T - 3f) / cos(a)
        val p1 = Offset(p0.x + len1 * sin(a), p0.y - len1 * cos(a))
        val bend = 0.56f + (1.78f - 0.56f) * f.tipped
        val b = a + bend
        val p2 = Offset(p1.x + 31f * sin(b), p1.y - 31f * cos(b))
        val baseColor = f.c1.lighter(0.08)
        val strawColor = if (f.state == GlassState.ERROR) baseColor.mix(FROST_GREY, 0.5) else baseColor

        if (phase == 0) {
            drawStripedSegment(p0, p1, 7.6f, strawColor, f.dim)
            drawStripedSegment(p1, p2, 7.6f, strawColor, f.dim)
            drawCircle(strawColor.darker(0.08).toCompose(f.dim.toDouble()), 4.2f, p1)
        } else if (surface != null) {
            clipPath(GlassGeo.innerPath) {
                clipPath(surface.bodyPath) {
                    withTransform({ translate(-2.2f, 0f) }) {
                        drawStripedSegment(p0, p1, 7.6f, strawColor, 0.34f * f.dim)
                    }
                }
            }
        }
    }

    private fun DrawScope.drawGlassFront(f: GlassFrame, frosted: Boolean, liquid: Boolean) {
        val h = GlassGeo.H
        val baseT = GlassGeo.BASE_T
        val wall = GlassGeo.WALL

        // Glass walls + heavy base (even-odd ring)
        val ring = Path().apply {
            fillType = androidx.compose.ui.graphics.PathFillType.EvenOdd
            addPath(GlassGeo.outerPath)
            addPath(GlassGeo.innerPath)
        }
        drawPath(
            ring,
            Brush.verticalGradient(
                0.0f to Color.White.copy(alpha = 0.30f),
                0.5f to Color.White.copy(alpha = 0.14f),
                1.0f to Color.White.copy(alpha = 0.20f),
                startY = -h,
                endY = 0f,
            ),
        )

        // Heavy glass bottom catches the juice colour
        if (liquid) {
            clipPath(GlassGeo.basePath) {
                val (top, bottom) = liquidColours(f)
                drawPath(
                    GlassGeo.basePath,
                    Brush.verticalGradient(
                        listOf(top.toCompose(0.46), bottom.toCompose(0.16)),
                        startY = -baseT,
                        endY = 0f,
                    ),
                )
                drawOval(
                    top.lighter(0.3).toCompose(0.38),
                    topLeft = Offset(-GlassGeo.WB * 0.55f, -baseT * 0.78f),
                    size = Size(GlassGeo.WB * 1.1f, baseT * 0.5f),
                )
            }
        }

        // Inner floor line & bottom edge
        drawLine(
            Color.White.copy(alpha = 0.42f),
            Offset(-GlassGeo.innerHW(-baseT) + 8f, -baseT),
            Offset(GlassGeo.innerHW(-baseT) - 8f, -baseT),
            strokeWidth = 1.3f,
            cap = StrokeCap.Round,
        )
        drawLine(
            Color.White.copy(alpha = 0.22f),
            Offset(-GlassGeo.WB + 14f, -2.2f),
            Offset(GlassGeo.WB - 14f, -2.2f),
            strokeWidth = 1.2f,
            cap = StrokeCap.Round,
        )

        // Outlines
        drawPath(
            GlassGeo.outerPath,
            Brush.horizontalGradient(
                listOf(
                    Color.White.copy(alpha = 0.62f),
                    Color.White.copy(alpha = 0.30f),
                    Color.White.copy(alpha = 0.50f),
                ),
                startX = -GlassGeo.WT,
                endX = GlassGeo.WT,
            ),
            style = Stroke(1.5f),
        )
        drawPath(GlassGeo.innerPath, Color.White.copy(alpha = 0.13f), style = Stroke(1f))

        // Vertical glass shine streaks
        fun streak(offset: Float, width: Float, y0: Float, y1: Float, alpha: Float, side: Float) {
            val xa0 = side * (GlassGeo.outerHW(y0) - wall - offset)
            val xa1 = side * (GlassGeo.outerHW(y1) - wall - offset)
            val p = Path().apply {
                moveTo(xa0, y0)
                lineTo(xa0 - side * width * 0.7f, y0)
                lineTo(xa1 - side * width, y1)
                lineTo(xa1, y1)
                close()
            }
            drawPath(
                p,
                Brush.verticalGradient(
                    0.0f to Color.White.copy(alpha = alpha),
                    0.5f to Color.White.copy(alpha = alpha * 0.25f),
                    1.0f to Color.Transparent,
                    startY = y0,
                    endY = y1,
                ),
            )
        }
        streak(5f, 9f, -h + 26f, -baseT - 16f, 0.34f, -1f)
        streak(17f, 3.4f, -h + 34f, -baseT - 60f, 0.20f, -1f)
        streak(6f, 4.2f, -h + 40f, -baseT - 26f, 0.15f, 1f)

        // Rim lip + front rim arc + sparkle
        val rx = GlassGeo.WT
        val ry = GlassGeo.RIM_RY
        val lip = Path().apply {
            fillType = androidx.compose.ui.graphics.PathFillType.EvenOdd
            addPath(GlassGeo.ellipse(0f, -h, rx, ry))
            addPath(GlassGeo.ellipse(0f, -h, rx - wall, ry - 2f))
        }
        drawPath(lip, Color.White.copy(alpha = 0.20f))
        drawPath(
            GlassGeo.arc(0f, -h, rx - wall, ry - 2f, 0.0, PI),
            Color.White.copy(alpha = 0.28f),
            style = Stroke(1f),
        )
        drawPath(
            GlassGeo.arc(0f, -h, rx, ry, 0.0, PI),
            Color.White.copy(alpha = 0.86f),
            style = Stroke(2.2f, cap = StrokeCap.Round),
        )
        drawOval(
            Color.White.copy(alpha = 0.55f),
            topLeft = Offset(-rx * 0.62f - 3f, -h + ry * 0.74f - 1f),
            size = Size(9f, 2.4f),
        )

        // Frost overlay for error state
        if (frosted) {
            clipPath(GlassGeo.innerPath) {
                drawPath(
                    GlassGeo.innerPath,
                    Brush.linearGradient(
                        listOf(
                            Color.White.copy(alpha = 0.22f),
                            Color.White.copy(alpha = 0.12f),
                            Color.White.copy(alpha = 0.20f),
                        ),
                        start = Offset(-GlassGeo.WT, -h),
                        end = Offset(GlassGeo.WT, 0f),
                    ),
                )
                val seed = GlassHash.seed(f.id + "frost")
                for (k in 0 until 46) {
                    val x = (GlassHash.h01(seed, k * 2) * 2.0 - 1.0).toFloat() * 60f
                    val y = -baseT - GlassHash.h01(seed, k * 2 + 1).toFloat() * (h - baseT - 6f)
                    val r = (0.6 + 1.3 * GlassHash.h01(seed, 99 + k)).toFloat()
                    drawCircle(Color.White.copy(alpha = 0.16f), r, Offset(x, y))
                }
            }
        }
    }

    private fun DrawScope.drawResidue(f: GlassFrame) {
        clipPath(GlassGeo.innerPath) {
            val c = f.c1.withAlpha(0.55)
            val seed = GlassHash.seed(f.id)
            val filmY = -GlassGeo.BASE_T - 58f
            drawRect(
                Brush.verticalGradient(
                    listOf(c.toCompose(0.13), c.toCompose(0.03)),
                    startY = filmY,
                    endY = -GlassGeo.BASE_T,
                ),
                topLeft = Offset(-80f, filmY),
                size = Size(160f, 80f),
            )
            val hw = GlassGeo.innerHW(filmY)
            val film = Path().apply {
                moveTo(-hw, filmY + 2f)
                for (i in 0..24) {
                    val x = -hw + 2f * hw * i / 24f
                    val y = filmY + 1.6f * sin(x * 0.075f + 0.6f) + 0.7f * sin(x * 0.17f + 2f)
                    lineTo(x, y)
                }
            }
            drawPath(film, f.c1.lighter(0.2).toCompose(0.5), style = Stroke(1.8f))
            // Drips
            for (k in 0 until 4) {
                val x = (GlassHash.h01(seed, 300 + k) * 2.0 - 1.0).toFloat() * (hw - 14f)
                val len = (10 + 24 * GlassHash.h01(seed, 310 + k)).toFloat()
                drawLine(
                    f.c1.lighter(0.12).toCompose(0.55),
                    Offset(x, filmY + 2f),
                    Offset(x, filmY + 2f + len),
                    strokeWidth = 2.2f,
                    cap = StrokeCap.Round,
                )
                drawOval(
                    f.c1.lighter(0.15).toCompose(0.7),
                    Offset(x - 2.2f, filmY + len - 1f),
                    Size(4.4f, 5.4f),
                )
            }
            // Drops at bottom
            for (k in 0 until 6) {
                val x = (GlassHash.h01(seed, 400 + k) * 2.0 - 1.0).toFloat() * 34f
                val w = (5 + 10 * GlassHash.h01(seed, 410 + k)).toFloat()
                val hh = w * 0.42f
                val y = -GlassGeo.BASE_T - hh
                drawOval(
                    Brush.verticalGradient(
                        listOf(f.c1.lighter(0.18).toCompose(), f.c1.darker(0.1).toCompose()),
                        startY = y,
                        endY = y + hh,
                    ),
                    Offset(x - w / 2f, y),
                    Size(w, hh),
                )
                drawOval(
                    Color.White.copy(alpha = 0.65f),
                    Offset(x - w * 0.25f, y + hh * 0.15f),
                    Size(w * 0.3f, hh * 0.25f),
                )
            }
        }
    }

    private fun DrawScope.drawSticker(f: GlassFrame) {
        withTransform({
            translate(0f, -GlassGeo.H * 0.43f)
            rotate(degrees = Math.toDegrees(-0.115).toFloat(), pivot = Offset.Zero)
        }) {
            val raw = f.emptyText.trim().ifEmpty { "Juice is over" }
            val words = raw.split(Regex("\\s+")).filter { it.isNotEmpty() }
            val lines = if (raw.length > 9 && words.size > 1) {
                var best = 1
                var bestDiff = Int.MAX_VALUE
                for (i in 1 until words.size) {
                    val a = words.subList(0, i).joinToString(" ").length
                    val b = words.subList(i, words.size).joinToString(" ").length
                    val d = abs(a - b)
                    if (d < bestDiff) {
                        bestDiff = d
                        best = i
                    }
                }
                listOf(
                    words.subList(0, best).joinToString(" "),
                    words.subList(best, words.size).joinToString(" "),
                )
            } else listOf(raw)

            val fontSize = if (lines.size == 1) 21f else 20f
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = STICKER_INK.toArgbInt()
                textSize = fontSize
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                textAlign = Paint.Align.CENTER
            }
            val tw = lines.maxOfOrNull { paint.measureText(it) } ?: 60f
            val lh = fontSize * 1.12f
            val th = lh * lines.size
            val sc = min(1f, 80f / max(1f, tw))
            val w = tw * sc + 22f
            val h = th * sc + 17f

            // Drop shadow
            drawRoundRect(
                Color.Black.copy(alpha = 0.28f),
                Offset(-w / 2f + 0.5f, -h / 2f + 2.4f),
                Size(w, h),
                CornerRadius(7f, 7f),
            )
            // Paper card
            drawRoundRect(
                Brush.verticalGradient(
                    listOf(CREAM_PAPER_TOP.toCompose(), CREAM_PAPER_BOT.toCompose()),
                    startY = -h / 2f,
                    endY = h / 2f,
                ),
                Offset(-w / 2f, -h / 2f),
                Size(w, h),
                CornerRadius(7f, 7f),
            )
            // Dashed grapefruit border
            drawRoundRect(
                GRAPEFRUIT.toCompose(0.75),
                Offset(-w / 2f + 3f, -h / 2f + 3f),
                Size(w - 6f, h - 6f),
                CornerRadius(5f, 5f),
                style = Stroke(
                    width = 1.1f,
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.2f, 2.2f)),
                ),
            )
            // Masking tape strips
            for (sx in listOf(-1f, 1f)) {
                withTransform({
                    translate(sx * (w / 2f - 10f), -h / 2f + 1f)
                    rotate(degrees = Math.toDegrees(sx * 0.5).toFloat(), pivot = Offset.Zero)
                }) {
                    drawRect(TAPE_COLOR.toCompose(0.55), Offset(-9f, -3.5f), Size(18f, 7f))
                }
            }
            // Text
            withTransform({ scale(sc, sc, pivot = Offset.Zero) }) {
                drawIntoCanvas { canvas ->
                    val fm = paint.fontMetrics
                    val baselineOffset = -(fm.ascent + fm.descent) / 2f
                    lines.forEachIndexed { idx, line ->
                        val y = (idx - (lines.size - 1) / 2f) * lh + baselineOffset
                        canvas.nativeCanvas.drawText(line, 0f, y, paint)
                    }
                }
            }
        }
    }

    private fun DrawScope.drawQuestion() {
        withTransform({
            translate(4f, -GlassGeo.H * 0.47f)
            rotate(degrees = Math.toDegrees(0.13).toFloat(), pivot = Offset.Zero)
        }) {
            val r = 21f
            drawCircle(Color.Black.copy(alpha = 0.26f), r, Offset(0f, 2.4f))
            drawCircle(
                Brush.verticalGradient(
                    listOf(CREAM_PAPER_TOP.toCompose(), CREAM_BADGE_BOT.toCompose()),
                    startY = -r,
                    endY = r,
                ),
                r,
                Offset.Zero,
            )
            drawCircle(
                GRAPEFRUIT.toCompose(0.7),
                r - 3f,
                Offset.Zero,
                style = Stroke(
                    width = 1.1f,
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(3f, 2.4f)),
                ),
            )
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = STICKER_INK.toArgbInt()
                textSize = 25f
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                textAlign = Paint.Align.CENTER
            }
            drawIntoCanvas { canvas ->
                val fm = paint.fontMetrics
                canvas.nativeCanvas.drawText("?", 0f, 0.5f - (fm.ascent + fm.descent) / 2f, paint)
            }
        }
    }

    private fun DrawScope.drawGhost(f: GlassFrame, mode: GlassPaintMode) {
        if (mode != GlassPaintMode.REFLECTION) {
            withTransform({
                translate(f.x, f.baseY + 3f * f.u)
                scale(1f, 0.17f, pivot = Offset.Zero)
            }) {
                val r = (GlassGeo.WB + 18f) * f.u
                drawCircle(
                    Brush.radialGradient(
                        listOf(Color.Black.copy(alpha = 0.28f), Color.Transparent),
                        center = Offset.Zero,
                        radius = r,
                    ),
                    radius = r,
                    center = Offset.Zero,
                )
            }
        }
        withTransform({
            translate(f.x, f.baseY)
            scale(f.u, f.u, pivot = Offset.Zero)
        }) {
            val dash = Stroke(
                width = 1.6f,
                cap = StrokeCap.Round,
                pathEffect = PathEffect.dashPathEffect(floatArrayOf(5f, 5f)),
            )
            val color = Color.White.copy(alpha = 0.30f)
            drawPath(GlassGeo.outerPath, color, style = dash)
            drawPath(GlassGeo.arc(0f, -GlassGeo.H, GlassGeo.WT, GlassGeo.RIM_RY, 0.0, TWO_PI, 44), color, style = dash)
            val floor = Path().apply {
                moveTo(-GlassGeo.innerHW(-GlassGeo.BASE_T) + 6f, -GlassGeo.BASE_T)
                lineTo(GlassGeo.innerHW(-GlassGeo.BASE_T) - 6f, -GlassGeo.BASE_T)
            }
            drawPath(floor, Color.White.copy(alpha = 0.21f), style = dash)
            if (mode == GlassPaintMode.FULL) {
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.color = android.graphics.Color.argb(78, 255, 255, 255)
                    textSize = 54f
                    typeface = Typeface.create(Typeface.DEFAULT, Typeface.NORMAL)
                    textAlign = Paint.Align.CENTER
                }
                drawIntoCanvas { canvas ->
                    val fm = paint.fontMetrics
                    canvas.nativeCanvas.drawText("+", 0f, -GlassGeo.H * 0.45f - (fm.ascent + fm.descent) / 2f, paint)
                }
            }
        }
    }
}
