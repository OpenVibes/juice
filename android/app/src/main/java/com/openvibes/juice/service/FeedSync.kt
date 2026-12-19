package com.openvibes.juice.service

import android.content.Context
import com.openvibes.juice.data.FeedCursorLogic
import com.openvibes.juice.data.SeenFilter
import com.openvibes.juice.data.Store
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Reads `/api/v1/feed?since=<cursor>`, keeps a seen-filter so periodic and Live checks never
 * duplicate a notification, and posts matching events to [Notifier].
 */
class FeedSync(ctx: Context, private val store: Store, private val notifier: Notifier) {
    private val prefs = ctx.getSharedPreferences("juice_feed", Context.MODE_PRIVATE)
    private val seen = SeenFilter(500).apply { load(prefs.getString(KEY_SEEN, null)) }
    private val lock = Mutex()

    /** Returns how many notifications were posted. Throws ApiError/IOException on failure. */
    suspend fun run(): Int = lock.withLock {
        val api = store.api() ?: return 0
        val currentCursor = prefs.getLong(KEY_CURSOR, 0L)
        val settings = runCatching { api.settings() }
            .onSuccess { store.cachedSettings = it }
            .getOrDefault(store.cachedSettings)
        val since = FeedCursorLogic.sinceParam(currentCursor)
        val fetched = api.feed(since = since, limit = 50)
        val step = FeedCursorLogic.process(currentCursor, fetched, seen, settings)
        prefs.edit()
            .putLong(KEY_CURSOR, step.newCursor)
            .putString(KEY_SEEN, seen.save())
            .apply()
        step.toNotify.forEach { notifier.post(it) }
        step.toNotify.size
    }

    /** Records an event already received over SSE so the next feed poll skips it. */
    suspend fun markSeen(eventId: Long) = lock.withLock {
        seen.firstSight(eventId)
        val cur = prefs.getLong(KEY_CURSOR, 0L)
        val next = if (eventId > cur) eventId else cur
        prefs.edit()
            .putLong(KEY_CURSOR, next)
            .putString(KEY_SEEN, seen.save())
            .apply()
    }

    /** Sets the initial cursor right after sign-in so old events aren't replayed. */
    suspend fun prime() {
        lock.withLock {
            val api = store.api() ?: return@withLock
            if (prefs.getLong(KEY_CURSOR, 0L) != 0L) return@withLock
            runCatching {
                val fetched = api.feed(since = null, limit = 50)
                val step = FeedCursorLogic.process(0L, fetched, seen, store.cachedSettings)
                prefs.edit()
                    .putLong(KEY_CURSOR, step.newCursor)
                    .putString(KEY_SEEN, seen.save())
                    .apply()
            }
        }
    }

    fun reset() {
        seen.clear()
        prefs.edit().clear().apply()
    }

    private companion object {
        const val KEY_CURSOR = "cursor"
        const val KEY_SEEN = "seen"
    }
}
