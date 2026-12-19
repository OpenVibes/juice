package com.openvibes.juice.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/** Palette from PRODUCT.md — dark only. */
object JuiceColors {
    val Ground = Color(0xFF120E10)      // warm near-black
    val Surface = Color(0xFF1B1417)     // card / panel
    val SurfaceHigh = Color(0xFF241B1F) // elevated control / counter top
    val Hairline = Color(0xFF33272C)    // subtle border
    val CounterEdge = Color(0xFF5A4048) // bar lip highlight

    val Grapefruit = Color(0xFFFF6F91)  // brand primary
    val Mint = Color(0xFF7FE0C4)        // full / refilled / online
    val Amber = Color(0xFFFFC24B)       // low / stale
    val Red = Color(0xFFFF6B6B)         // error

    val Text = Color(0xFFF4EDEF)
    val TextSecondary = Color(0xFFB9AAB0)
    val TextMuted = Color(0xFF6E6266)
    val PillBg = Color(0xFF2A2024)
}

private val JuiceDarkScheme = darkColorScheme(
    primary = JuiceColors.Grapefruit,
    onPrimary = Color(0xFF1A080D),
    secondary = JuiceColors.Mint,
    onSecondary = Color(0xFF0A1F19),
    tertiary = JuiceColors.Amber,
    background = JuiceColors.Ground,
    onBackground = JuiceColors.Text,
    surface = JuiceColors.Surface,
    onSurface = JuiceColors.Text,
    surfaceVariant = JuiceColors.SurfaceHigh,
    onSurfaceVariant = JuiceColors.TextSecondary,
    outline = JuiceColors.Hairline,
    error = JuiceColors.Red,
    onError = Color(0xFF200707),
)

private val JuiceTypography = Typography(
    headlineLarge = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.Bold,
        fontSize = 30.sp,
        lineHeight = 36.sp,
        color = JuiceColors.Text,
    ),
    headlineSmall = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.SemiBold,
        fontSize = 20.sp,
        lineHeight = 26.sp,
        color = JuiceColors.Text,
    ),
    titleMedium = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.SemiBold,
        fontSize = 15.sp,
        lineHeight = 20.sp,
        color = JuiceColors.Text,
    ),
    bodyMedium = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.Normal,
        fontSize = 14.sp,
        lineHeight = 20.sp,
        color = JuiceColors.Text,
    ),
    bodySmall = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.Normal,
        fontSize = 12.sp,
        lineHeight = 16.sp,
        color = JuiceColors.TextSecondary,
    ),
    labelMedium = TextStyle(
        fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.Medium,
        fontSize = 11.sp,
        lineHeight = 14.sp,
        color = JuiceColors.TextSecondary,
    ),
)

@Composable
fun JuiceTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = JuiceDarkScheme,
        typography = JuiceTypography,
        content = content,
    )
}
