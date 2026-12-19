package com.openvibes.juice

import com.openvibes.juice.data.Api
import com.openvibes.juice.data.GarnishKind
import com.openvibes.juice.data.Glass
import com.openvibes.juice.data.GlassState
import com.openvibes.juice.data.JuiceFmt
import com.openvibes.juice.data.RgbColor
import com.openvibes.juice.ui.painting.GlassHash
import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class FormatAndColorTest {
    @Test
    fun countdownAndAgoFormatting() {
        val now = Instant.parse("2026-12-20T10:00:00Z")
        assertEquals("now", JuiceFmt.countdown(now.minusSeconds(5), now))
        assertEquals("now", JuiceFmt.countdown(now, now))
        assertEquals("1 m", JuiceFmt.countdown(now.plusSeconds(30), now))
        assertEquals("14 m", JuiceFmt.countdown(now.plusSeconds(14 * 60), now))
        assertEquals("2 h 05 m", JuiceFmt.countdown(now.plusSeconds((2 * 60 + 5) * 60), now))
        assertEquals("2 d 3 h", JuiceFmt.countdown(now.plusSeconds((51 * 60) * 60), now))

        assertEquals("just now", JuiceFmt.ago(now.minusSeconds(20), now))
        assertEquals("2 min ago", JuiceFmt.ago(now.minusSeconds(120), now))
        assertEquals("3 h ago", JuiceFmt.ago(now.minusSeconds(3 * 3600), now))
        assertEquals("2 d ago", JuiceFmt.ago(now.minusSeconds(48 * 3600), now))

        assertEquals("3:59 pm", JuiceFmt.resetClock(Instant.parse("2026-12-20T15:59:00Z"), now, ZoneOffset.UTC))
        assertEquals("mon 2:41 am", JuiceFmt.resetClock(Instant.parse("2026-12-21T02:41:00Z"), now, ZoneOffset.UTC))
    }

    @Test
    fun glassSubtitleHandlesEveryState() {
        val now = Instant.parse("2026-12-20T10:00:00Z")
        fun base(state: GlassState, resetsAt: String? = null) = Glass(
            id = "1:claude", computerId = 1, providerId = "claude", kind = "claude",
            name = "Claude", colors = listOf("#D97757"), garnish = GarnishKind.CITRUS_WHEEL,
            account = null, plan = null, windows = emptyList(),
            cup = com.openvibes.juice.data.CupMode.TIGHTEST,
            percentLeft = 50.0, cupWindow = null, resetsAt = resetsAt,
            state = state, error = null, source = "", fromLastSession = false,
            limitReached = false, installed = state != GlassState.MISSING,
            fetchedAt = null, hidden = false, order = 0, customName = null,
        )
        assertEquals("not installed", JuiceFmt.glassSubtitle(base(GlassState.MISSING), now))
        assertEquals("can't read", JuiceFmt.glassSubtitle(base(GlassState.ERROR), now))
        assertEquals("refills in 1 h 30 m", JuiceFmt.glassSubtitle(base(GlassState.OK, "2026-12-20T11:30:00Z"), now))
        assertEquals("refills now", JuiceFmt.glassSubtitle(base(GlassState.EMPTY, "2026-12-20T09:59:00Z"), now))
        assertEquals("stale", JuiceFmt.glassSubtitle(base(GlassState.STALE, null), now))
    }

    @Test
    fun normalizeUrlsAndColorMathAndHash() {
        assertEquals("http://100.64.0.1:8980", Api.normalize("100.64.0.1:8980/"))
        assertEquals("https://juice.example.com", Api.normalize("  https://juice.example.com/// "))

        val c = RgbColor.fromHex("#FF6F91")
        assertEquals("#FF6F91", c.toHex())
        assertEquals(0xFFFF6F91.toInt(), c.toArgbInt())
        val lighter = c.lighter(0.5)
        assertTrue(lighter.g > c.g)
        val darker = c.darker(0.5)
        assertTrue(darker.r < c.r)

        val s = GlassHash.seed("3:claude")
        assertEquals(s, GlassHash.seed("3:claude"))
        val v = GlassHash.h01(s, 7)
        assertTrue(v in 0.0..1.0)
        assertEquals(v, GlassHash.h01(s, 7), 0.0)
    }
}
