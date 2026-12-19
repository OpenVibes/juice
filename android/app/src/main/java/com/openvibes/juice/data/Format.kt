package com.openvibes.juice.data

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

/** Plain sRGB color helper mirroring the Mac app's JColor math (works in JVM unit tests too). */
data class RgbColor(val r: Double, val g: Double, val b: Double, val a: Double = 1.0) {
    fun mix(other: RgbColor, t: Double): RgbColor {
        val k = t.coerceIn(0.0, 1.0)
        return RgbColor(
            r + (other.r - r) * k,
            g + (other.g - g) * k,
            b + (other.b - b) * k,
            a + (other.a - a) * k,
        )
    }

    fun lighter(t: Double): RgbColor = mix(WHITE, t)
    fun darker(t: Double): RgbColor = mix(DARK_INK, t)
    fun withAlpha(alpha: Double): RgbColor = copy(a = alpha * a)

    fun toArgbInt(): Int {
        val ai = (a.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        val ri = (r.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        val gi = (g.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        val bi = (b.coerceIn(0.0, 1.0) * 255.0).roundToInt()
        return (ai shl 24) or (ri shl 16) or (gi shl 8) or bi
    }

    fun toHex(): String {
        fun ch(v: Double) = "%02X".format(Locale.US, (v.coerceIn(0.0, 1.0) * 255.0).roundToInt())
        return "#${ch(r)}${ch(g)}${ch(b)}"
    }

    companion object {
        val WHITE = RgbColor(1.0, 1.0, 1.0, 1.0)
        val BLACK = RgbColor(0.0, 0.0, 0.0, 1.0)
        private val DARK_INK = RgbColor(0.05, 0.02, 0.03, 1.0)

        fun fromHex(hex: String, fallback: RgbColor = RgbColor(1.0, 0.435, 0.569)): RgbColor {
            val clean = hex.trim().removePrefix("#")
            return try {
                when (clean.length) {
                    6 -> {
                        val v = clean.toLong(16)
                        RgbColor(
                            ((v shr 16) and 0xFF) / 255.0,
                            ((v shr 8) and 0xFF) / 255.0,
                            (v and 0xFF) / 255.0,
                            1.0,
                        )
                    }
                    8 -> {
                        val v = clean.toLong(16)
                        RgbColor(
                            ((v shr 24) and 0xFF) / 255.0,
                            ((v shr 16) and 0xFF) / 255.0,
                            ((v shr 8) and 0xFF) / 255.0,
                            (v and 0xFF) / 255.0,
                        )
                    }
                    else -> fallback
                }
            } catch (_: NumberFormatException) {
                fallback
            }
        }
    }
}

object JuiceFmt {
    private val clockFmt: DateTimeFormatter =
        DateTimeFormatter.ofPattern("h:mm a", Locale.US)
    private val dayClockFmt: DateTimeFormatter =
        DateTimeFormatter.ofPattern("EEE h:mm a", Locale.US)

    fun parseIso(raw: String?): Instant? {
        if (raw.isNullOrBlank()) return null
        return runCatching { Instant.parse(raw) }.getOrNull()
    }

    /** "2 h 13 m", "14 m", "<1 m", "now", "2 d 5 h" — mirrors Mac Fmt.countdown. */
    fun countdown(target: Instant, now: Instant = Instant.now()): String {
        val s = target.epochSecond - now.epochSecond
        if (s <= 0L) return "now"
        val m = (s + 59L) / 60L
        if (m < 1L) return "<1 m"
        if (m < 60L) return "$m m"
        val h = m / 60L
        if (h < 24L) return "$h h ${"%02d".format(Locale.US, m % 60L)} m"
        val d = h / 24L
        return "$d d ${h % 24L} h"
    }

    fun countdown(iso: String?, now: Instant = Instant.now()): String? =
        parseIso(iso)?.let { countdown(it, now) }

    /** "just now", "2 min ago", "3 h ago", "2 d ago". */
    fun ago(target: Instant, now: Instant = Instant.now()): String {
        val s = now.epochSecond - target.epochSecond
        if (s < 45L) return "just now"
        val m = s / 60L
        if (m < 60L) return "${maxOf(1L, m)} min ago"
        val h = m / 60L
        if (h < 24L) return "$h h ago"
        return "${h / 24L} d ago"
    }

    fun ago(iso: String?, now: Instant = Instant.now()): String? =
        parseIso(iso)?.let { ago(it, now) }

    /** "3:59 pm" today, "Wed 2:41 am" otherwise. */
    fun resetClock(
        target: Instant,
        now: Instant = Instant.now(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): String {
        val targetDate = target.atZone(zone)
        val today: LocalDate = now.atZone(zone).toLocalDate()
        val raw = if (targetDate.toLocalDate() == today) {
            clockFmt.format(targetDate)
        } else {
            dayClockFmt.format(targetDate)
        }
        return raw.lowercase(Locale.US)
    }

    fun resetClock(
        iso: String?,
        now: Instant = Instant.now(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): String? = parseIso(iso)?.let { resetClock(it, now, zone) }

    fun percentText(pct: Double?): String =
        if (pct == null) "—" else "${pct.coerceIn(0.0, 100.0).roundToInt()}"

    /** Short subtitle under each glass card on the shelf. */
    fun glassSubtitle(g: Glass, now: Instant = Instant.now()): String = when (g.state) {
        GlassState.MISSING -> "not installed"
        GlassState.ERROR -> "can't read"
        else -> {
            val cd = countdown(g.resetsAt, now)
            when {
                cd == null -> if (g.isStale) "stale" else ""
                cd == "now" -> "refills now"
                else -> "refills in $cd"
            }
        }
    }
}
