package com.openvibes.juice.service

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.openvibes.juice.JuiceApp
import com.openvibes.juice.data.ApiError
import java.io.IOException
import java.util.concurrent.TimeUnit

/** Background check: reads `/api/v1/feed?since=<cursor>` every 15 minutes when online. */
class FeedWorker(ctx: Context, params: WorkerParameters) : CoroutineWorker(ctx, params) {
    override suspend fun doWork(): Result {
        val app = applicationContext as JuiceApp
        if (app.store.api() == null) return Result.success()
        return try {
            app.feedSync.run()
            Result.success()
        } catch (e: ApiError) {
            // 401 or server errors wait for the next interval.
            Result.success()
        } catch (_: IOException) {
            if (inputData.getBoolean(KEY_MANUAL, false)) Result.success() else Result.retry()
        }
    }

    companion object {
        private const val PERIODIC_NAME = "juice-feed-check"
        private const val KEY_MANUAL = "manual"
        private val network = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

        fun schedule(ctx: Context) {
            val req = PeriodicWorkRequestBuilder<FeedWorker>(15, TimeUnit.MINUTES)
                .setConstraints(network)
                .build()
            WorkManager.getInstance(ctx).enqueueUniquePeriodicWork(
                PERIODIC_NAME,
                ExistingPeriodicWorkPolicy.KEEP,
                req,
            )
        }

        fun cancel(ctx: Context) {
            WorkManager.getInstance(ctx).cancelUniqueWork(PERIODIC_NAME)
        }

        /** Debug hook `--es test_feed 1`: runs one feed check immediately through the same worker. */
        fun runOnce(ctx: Context) {
            val req = OneTimeWorkRequestBuilder<FeedWorker>()
                .setConstraints(network)
                .setInputData(workDataOf(KEY_MANUAL to true))
                .build()
            WorkManager.getInstance(ctx).enqueue(req)
        }
    }
}
