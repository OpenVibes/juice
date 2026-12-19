package com.openvibes.juice

import com.openvibes.juice.data.FeedCursorLogic
import com.openvibes.juice.data.FeedEvent
import com.openvibes.juice.data.FeedResponse
import com.openvibes.juice.data.JuiceChannels
import com.openvibes.juice.data.NotifyRules
import com.openvibes.juice.data.NotifySettings
import com.openvibes.juice.data.SeenFilter
import com.openvibes.juice.data.Settings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedLogicTest {
    private fun ev(id: Long, type: String) = FeedEvent(
        id = id,
        at = "2026-12-20T09:30:00Z",
        type = type,
        glassId = "3:claude",
        computerId = 3,
        title = "Event $id",
        body = "Body $id",
        percentLeft = 0.0,
        resetsAt = null,
    )

    @Test
    fun firstRunOnlySetsCursor() {
        val seen = SeenFilter()
        val settings = Settings()
        val fetched = FeedResponse(events = listOf(ev(10, "empty"), ev(11, "refilled")), cursor = 11)

        assertNull(FeedCursorLogic.sinceParam(0L))
        val step = FeedCursorLogic.process(0L, fetched, seen, settings)
        assertTrue(step.primedOnly)
        assertEquals(11L, step.newCursor)
        assertTrue(step.toNotify.isEmpty())
        assertTrue(seen.contains(10))
        assertTrue(seen.contains(11))
    }

    @Test
    fun emptyFirstRunUsesSentinelSoNextEventNotifies() {
        val seen = SeenFilter()
        val settings = Settings()
        val first = FeedCursorLogic.process(0L, FeedResponse(emptyList(), cursor = 0L), seen, settings)
        assertTrue(first.primedOnly)
        assertEquals(-1L, first.newCursor)
        assertEquals(0L, FeedCursorLogic.sinceParam(first.newCursor))

        val second = FeedCursorLogic.process(
            first.newCursor,
            FeedResponse(listOf(ev(1, "empty")), cursor = 1L),
            seen,
            settings,
        )
        assertFalse(second.primedOnly)
        assertEquals(1L, second.newCursor)
        assertEquals(listOf(1L), second.toNotify.map { it.id })
    }

    @Test
    fun seenFilterDeduplicatesAndRoundTripsAndEvicts() {
        val s = SeenFilter(max = 3)
        assertTrue(s.firstSight(1))
        assertTrue(s.firstSight(2))
        assertFalse(s.firstSight(1))
        assertTrue(s.firstSight(3))
        assertTrue(s.firstSight(4)) // evicts 1
        assertFalse(s.contains(1))
        assertTrue(s.contains(2))
        assertTrue(s.contains(4))

        val saved = s.save()
        val loaded = SeenFilter(max = 3)
        loaded.load(saved)
        assertFalse(loaded.firstSight(4))
        assertTrue(loaded.firstSight(1))
    }

    @Test
    fun subsequentPollRespectsCursorAndSeenAndSettings() {
        val seen = SeenFilter()
        val settings = Settings(notify = NotifySettings(empty = true, refilled = true, low = false, error = false, offline = false))
        val first = FeedCursorLogic.process(
            10L,
            FeedResponse(listOf(ev(11, "empty"), ev(12, "low"), ev(13, "refilled")), cursor = 13L),
            seen,
            settings,
        )
        assertEquals(13L, first.newCursor)
        assertEquals(listOf(11L, 13L), first.toNotify.map { it.id })

        // Re-delivering same batch does not notify again
        val dup = FeedCursorLogic.process(
            10L,
            FeedResponse(listOf(ev(11, "empty"), ev(13, "refilled")), cursor = 13L),
            seen,
            settings,
        )
        assertTrue(dup.toNotify.isEmpty())
    }

    @Test
    fun notifyRulesMatrixAndChannels() {
        val allOff = NotifySettings(empty = false, refilled = false, low = false, error = false, offline = false)
        val types = listOf("empty", "refilled", "low", "error", "recovered", "computer_offline", "computer_online", "unknown")
        types.forEach { t -> assertFalse("expected off for $t", NotifyRules.shouldNotify(t, allOff)) }

        assertTrue(NotifyRules.shouldNotify("empty", allOff.copy(empty = true)))
        assertTrue(NotifyRules.shouldNotify("refilled", allOff.copy(refilled = true)))
        assertTrue(NotifyRules.shouldNotify("low", allOff.copy(low = true)))
        assertTrue(NotifyRules.shouldNotify("error", allOff.copy(error = true)))
        assertTrue(NotifyRules.shouldNotify("recovered", allOff.copy(error = true)))
        assertTrue(NotifyRules.shouldNotify("computer_offline", allOff.copy(offline = true)))
        assertTrue(NotifyRules.shouldNotify("computer_online", allOff.copy(offline = true)))
        assertFalse(NotifyRules.shouldNotify("unknown", NotifySettings(true, true, true, true, true)))

        assertEquals(JuiceChannels.EMPTY, NotifyRules.channelFor("empty"))
        assertEquals(JuiceChannels.REFILLED, NotifyRules.channelFor("refilled"))
        assertEquals(JuiceChannels.OTHER, NotifyRules.channelFor("low"))
        assertEquals(JuiceChannels.OTHER, NotifyRules.channelFor("error"))
        assertEquals(JuiceChannels.OTHER, NotifyRules.channelFor("computer_offline"))
    }
}
