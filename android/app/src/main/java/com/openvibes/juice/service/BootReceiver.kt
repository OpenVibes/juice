package com.openvibes.juice.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.openvibes.juice.JuiceApp

/** Restarts Live watching after device reboot or app update when enabled. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext as JuiceApp
        if (app.store.api() != null) {
            FeedWorker.schedule(context)
            if (app.store.livePolling) {
                LiveService.sync(context, true)
            }
        }
    }
}
