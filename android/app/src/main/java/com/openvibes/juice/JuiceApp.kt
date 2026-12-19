package com.openvibes.juice

import android.app.Application
import com.openvibes.juice.data.Store
import com.openvibes.juice.service.FeedSync
import com.openvibes.juice.service.FeedWorker
import com.openvibes.juice.service.LiveService
import com.openvibes.juice.service.Notifier
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

class JuiceApp : Application() {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    lateinit var store: Store
        private set
    lateinit var notifier: Notifier
        private set
    lateinit var feedSync: FeedSync
        private set

    override fun onCreate() {
        super.onCreate()
        store = Store(this)
        notifier = Notifier(this).apply { createChannels() }
        feedSync = FeedSync(this, store, notifier)
        if (store.api() != null) {
            FeedWorker.schedule(this)
            if (store.livePolling) LiveService.sync(this, true)
        }
    }
}
