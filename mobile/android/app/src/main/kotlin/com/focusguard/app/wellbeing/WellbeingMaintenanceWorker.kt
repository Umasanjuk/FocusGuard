package com.focusguard.app.wellbeing

import android.content.Context
import androidx.work.*
import com.focusguard.app.FocusApplication
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** A recovery opportunity when accessibility is disconnected. Never starts enforcement. */
class WellbeingMaintenanceWorker(ctx:Context,params:WorkerParameters):Worker(ctx,params) {
    override fun doWork():Result {
        val app = applicationContext as FocusApplication
        if (!app.getDatabasePath(FocusApplication.FILE).exists()) return Result.success()
        val completed=CountDownLatch(1)
        app.worker.post { app.wellbeing.request { completed.countDown() } }
        return if(completed.await(90,TimeUnit.SECONDS)) Result.success() else Result.retry()
    }

    companion object {
        const val NAME="focusguard-wellbeing"
        fun schedule(ctx:Context) {
            WorkManager.getInstance(ctx).enqueueUniquePeriodicWork(NAME,ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<WellbeingMaintenanceWorker>(15,TimeUnit.MINUTES).build())
        }
    }
}
