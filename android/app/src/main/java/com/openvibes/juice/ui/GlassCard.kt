package com.openvibes.juice.ui

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.juice.data.Glass
import com.openvibes.juice.data.GlassState
import com.openvibes.juice.data.JuiceFmt
import com.openvibes.juice.data.RgbColor
import com.openvibes.juice.ui.painting.GlassFrame
import com.openvibes.juice.ui.painting.GlassGeo
import com.openvibes.juice.ui.painting.GlassPainter.drawGlassWithReflection
import java.time.Instant

/** A single glass standing on the bar counter, with reflection, dot+name, big percent, and countdown. */
@Composable
fun GlassShelfItem(
    glass: Glass,
    emptyText: String,
    showAccounts: Boolean,
    time: Double,
    now: Instant,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    canvasHeight: Dp = 196.dp,
) {
    val targetLevel = when (glass.state) {
        GlassState.MISSING, GlassState.EMPTY, GlassState.ERROR -> 0f
        else -> ((glass.percentLeft ?: 0.0) / 100.0).toFloat().coerceIn(0f, 1f)
    }
    val level by animateFloatAsState(
        targetValue = targetLevel,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessLow),
        label = "glassLevel",
    )
    val c1 = RgbColor.fromHex(glass.primaryHex)
    val c2 = glass.secondaryHex?.let { RgbColor.fromHex(it) }
    val dotColor = Color(c1.toArgbInt())
    val subtitle = JuiceFmt.glassSubtitle(glass, now)

    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
            .alpha(if (glass.hidden) 0.52f else 1f)
            .padding(bottom = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        GlassCanvas(
            glass = glass,
            level = level,
            c1 = c1,
            c2 = c2,
            emptyText = emptyText,
            time = time,
            selected = false,
            modifier = Modifier
                .fillMaxWidth()
                .height(canvasHeight),
        )
        // Label block sitting on the counter below the glass
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
            modifier = Modifier.padding(horizontal = 6.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(if (glass.isMissing) JuiceColors.TextMuted else dotColor),
            )
            Spacer(Modifier.width(6.dp))
            Text(
                text = glass.displayName,
                color = if (glass.isMissing) JuiceColors.TextSecondary else JuiceColors.Text,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (glass.isMissing) {
            Spacer(Modifier.height(4.dp))
            Text(
                text = "not installed",
                color = JuiceColors.TextMuted,
                fontSize = 12.sp,
                fontFamily = FontFamily.Monospace,
            )
        } else {
            val pctColor = when {
                glass.isEmpty -> JuiceColors.TextMuted
                glass.isStale -> JuiceColors.Amber
                glass.isLow -> JuiceColors.Amber
                else -> JuiceColors.Text
            }
            Text(
                text = buildAnnotatedString {
                    withStyle(
                        SpanStyle(
                            fontSize = 28.sp,
                            fontWeight = FontWeight.Bold,
                            color = pctColor,
                        )
                    ) {
                        append(JuiceFmt.percentText(glass.percentLeft))
                    }
                    if (glass.percentLeft != null && !glass.isError) {
                        withStyle(
                            SpanStyle(
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = if (glass.isLow) JuiceColors.Amber else JuiceColors.TextSecondary,
                            )
                        ) {
                            append("%")
                        }
                    }
                },
                textAlign = TextAlign.Center,
            )
            if (subtitle.isNotEmpty()) {
                val subColor = when {
                    glass.isError -> JuiceColors.Amber
                    glass.isStale -> JuiceColors.Amber
                    else -> JuiceColors.TextSecondary
                }
                Text(
                    text = subtitle,
                    color = subColor,
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (showAccounts && (!glass.account.isNullOrBlank() || !glass.plan.isNullOrBlank())) {
            Spacer(Modifier.height(4.dp))
            val pillText = listOfNotNull(
                glass.account?.takeIf { it.isNotBlank() },
                glass.plan?.takeIf { it.isNotBlank() },
            ).joinToString(" · ")
            Text(
                text = pillText,
                color = JuiceColors.TextSecondary,
                fontSize = 10.sp,
                fontFamily = FontFamily.Monospace,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .padding(horizontal = 6.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(JuiceColors.PillBg)
                    .padding(horizontal = 8.dp, vertical = 2.dp),
            )
        }
    }
}

/** Standalone glass drawing surface (used on Shelf rows and Glass detail hero). */
@Composable
fun GlassCanvas(
    glass: Glass,
    level: Float,
    c1: RgbColor,
    c2: RgbColor?,
    emptyText: String,
    time: Double,
    selected: Boolean,
    modifier: Modifier = Modifier,
    reflectionFraction: Float = 0.21f,
    drawBarLine: Boolean = false,
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val reflH = h * reflectionFraction
        val usableH = (h - reflH).coerceAtLeast(40f)
        val uByH = (usableH * 0.96f) / GlassGeo.PAINTED_HEIGHT
        val uByW = (w * 0.78f) / (GlassGeo.WT * 2f + 22f)
        val u = minOf(uByH, uByW).coerceAtLeast(0.18f)
        val baseY = h - reflH
        val cx = w / 2f

        if (drawBarLine) {
            val counterTop = baseY - 22f * u
            drawRect(
                Brush.verticalGradient(
                    listOf(Color(0xFF241A1E), Color(0xFF1A1215), JuiceColors.Ground),
                    startY = counterTop,
                    endY = h,
                ),
                topLeft = Offset(0f, counterTop),
                size = Size(w, h - counterTop),
            )
            drawLine(
                JuiceColors.CounterEdge.copy(alpha = 0.72f),
                Offset(0f, counterTop),
                Offset(w, counterTop),
                strokeWidth = 1.6f,
            )
        }

        val frame = GlassFrame(
            id = glass.id,
            state = glass.state,
            c1 = c1,
            c2 = c2,
            garnish = glass.garnish,
            emptyText = emptyText,
            x = cx,
            baseY = baseY,
            u = u,
            level = level,
            tipped = if (glass.isEmpty) 0.95f else 0f,
            dim = if (glass.isStale) 0.65f else 1f,
            low = glass.isLow,
            selected = selected,
            time = time,
            animated = true,
        )
        drawGlassWithReflection(frame, reflectionHeight = (reflH * 0.92f).coerceAtLeast(16f))
    }
}
