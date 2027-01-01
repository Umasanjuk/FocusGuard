package com.focusguard.app.wellbeing

import android.content.Context
import androidx.work.*
import com.focusguard.app.FocusApplication
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

internal fun maintenanceSucceeded(completed:Boolean, committed:Boolean)=completed && committed

/** A recovery opportunity when accessibility is disconnected. Never starts enforcement. */
class WellbeingMaintenanceWorker(ctx:Context,params:WorkerParameters):Worker(ctx,params) {
    override fun doWork():Result {
        val app = applicationContext as FocusApplication
        if (!app.getDatabasePath(FocusApplication.FILE).exists()) return Result.success()
        val completed=CountDownLatch(1)
        var ok=false
        app.wellbeing.maintenance { ok=it; completed.countDown() }
        return if(maintenanceSucceeded(completed.await(90,TimeUnit.SECONDS),ok)) Result.success() else Result.retry()
    }

    companion object {
        const val NAME="focusguard-wellbeing"
        fun schedule(ctx:Context) {
            WorkManager.getInstance(ctx).enqueueUniquePeriodicWork(NAME,ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<WellbeingMaintenanceWorker>(15,TimeUnit.MINUTES).build())
        }
    }
}
