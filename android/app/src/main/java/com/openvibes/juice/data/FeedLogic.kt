package com.openvibes.juice.data

/** Notification channel ids matching PRODUCT.md: "Out of juice", "Refilled", "Other". */
object JuiceChannels {
    const val EMPTY = "out_of_juice"
    const val REFILLED = "refilled"
    const val OTHER = "other"
    const val LIVE = "live_watch"
    const val LIVE_NOTIFICATION_ID = 1001
}

/** Pure notification routing rules so JVM tests can verify every event type x setting. */
object NotifyRules {
    fun shouldNotify(eventType: String, notify: NotifySettings): Boolean = when (eventType) {
        "empty" -> notify.empty
        "refilled" -> notify.refilled
        "low" -> notify.low
        "error", "recovered" -> notify.error
        "computer_offline", "computer_online" -> notify.offline
        else -> false
    }

    fun shouldNotify(event: FeedEvent, settings: Settings): Boolean =
        shouldNotify(event.type, settings.notify)

    fun channelFor(eventType: String): String = when (eventType) {
        "empty" -> JuiceChannels.EMPTY
        "refilled" -> JuiceChannels.REFILLED
        else -> JuiceChannels.OTHER
    }
}

/**
 * Remembers event IDs already delivered so periodic polling and Live polling never show the
 * same event twice. Bounded LRU-order set persisted as newline-separated IDs.
 */
class SeenFilter(private val max: Int = 500) {
    private val ids = LinkedHashSet<Long>()

    /** Returns true if [eventId] is new and records it; false if already seen. */
    fun firstSight(eventId: Long): Boolean {
        if (!ids.add(eventId)) return false
        while (ids.size > max) {
            ids.remove(ids.first())
        }
        return true
    }

    fun contains(eventId: Long): Boolean = eventId in ids

    fun clear() = ids.clear()

    fun save(): String = ids.joinToString(",")

    fun load(raw: String?) {
        ids.clear()
        if (raw.isNullOrBlank()) return
        raw.split(',').mapNotNull { it.trim().toLongOrNull() }.forEach { firstSight(it) }
    }
}

/**
 * Pure cursor state machine for `/api/v1/feed?since=<cursor>`.
 * - First run (`cursor == 0L`): only stores the server cursor, returns zero events to notify.
 * - Subsequent runs: delivers unseen events matching [settings.notify], advances cursor to max id.
 */
object FeedCursorLogic {
    data class StepResult(
        val newCursor: Long,
        val toNotify: List<FeedEvent>,
        val primedOnly: Boolean,
    )

    fun process(
        currentCursor: Long,
        fetched: FeedResponse,
        seen: SeenFilter,
        settings: Settings,
    ): StepResult {
        if (currentCursor == 0L) {
            val primed = maxOf(fetched.cursor, fetched.events.maxOfOrNull { it.id } ?: 0L)
            fetched.events.forEach { seen.firstSight(it.id) }
            // Keep cursor non-zero when server returned empty feed on first run using -1 sentinel.
            val stored = if (primed > 0L) primed else -1L
            return StepResult(newCursor = stored, toNotify = emptyList(), primedOnly = true)
        }
        val effectiveCursor = if (currentCursor < 0L) 0L else currentCursor
        var nextCursor = effectiveCursor
        val out = ArrayList<FeedEvent>()
        for (ev in fetched.events) {
            if (ev.id > nextCursor) nextCursor = ev.id
            if (seen.firstSight(ev.id) && NotifyRules.shouldNotify(ev, settings)) {
                out.add(ev)
            }
        }
        if (fetched.cursor > nextCursor) nextCursor = fetched.cursor
        val stored = if (nextCursor > 0L) nextCursor else -1L
        return StepResult(newCursor = stored, toNotify = out, primedOnly = false)
    }

    /** Parameter to pass as `since` on `/api/v1/feed`, or null for initial priming. */
    fun sinceParam(currentCursor: Long): Long? = when {
        currentCursor == 0L -> null
        currentCursor < 0L -> 0L
        else -> currentCursor
    }
}
