package com.focusguard.app.wellbeing

import android.app.*
import android.content.*
import androidx.work.*
import com.focusguard.app.FocusApplication
import com.focusguard.app.MainActivity
import java.time.*
import java.util.concurrent.TimeUnit
import java.util.concurrent.CompletableFuture

object ReminderPolicy {
    fun quiet(now:Int,start:Int,end:Int) = if(start<end) now in start until end else now>=start || now<end
    fun allowed(enabled:Boolean,notifying:Boolean,study:Boolean,quiet:Boolean,count:Int,cap:Int)=
        enabled && notifying && !study && !quiet && count<minOf(cap,2)
}

class WellbeingReminderWorker(ctx:Context,params:WorkerParameters):Worker(ctx,params) {
    override fun doWork():Result {
        val host=applicationContext as FocusApplication
        if(!host.getDatabasePath(FocusApplication.FILE).exists()) return Result.success()
        val result=CompletableFuture<Result>()
        host.worker.post {
            try {
                val nm=host.getSystemService(NotificationManager::class.java)
                val now=ZonedDateTime.now()
                val day=now.toLocalDate().toString()
                val store=host.store
                val claim=store.atomic {
                    store.wellbeing.claim(day,now.hour*60+now.minute,now.toInstant().toEpochMilli(),
                        nm.areNotificationsEnabled() && nm.currentInterruptionFilter==NotificationManager.INTERRUPTION_FILTER_ALL &&
                        nm.getNotificationChannel(NAME)?.importance!=NotificationManager.IMPORTANCE_NONE)
                }
                if(claim!=null) {
                    nm.createNotificationChannel(NotificationChannel(NAME,"Wellbeing reminders",NotificationManager.IMPORTANCE_LOW))
                    val intent=PendingIntent.getActivity(host,43,Intent(host,MainActivity::class.java),PendingIntent.FLAG_IMMUTABLE)
                    val msg=if(claim=="GOAL") "A short screen break might feel good." else "Take a moment to check in with your day."
                    nm.notify(4402,Notification.Builder(host,NAME).setSmallIcon(android.R.drawable.ic_dialog_info)
                        .setContentTitle("FocusGuard").setContentText(msg).setContentIntent(intent)
                        .setAutoCancel(true).setTimeoutAfter(3600000).build())
                    store.atomic { store.wellbeing.sent(day,claim) }
                }
                result.complete(Result.success())
            } catch(e:Exception) {
                android.util.Log.w("FocusGuard","Reminder skipped: "+e.javaClass.simpleName)
                result.complete(Result.retry())
            }
        }
        return runCatching { result.get(30,TimeUnit.SECONDS) }.getOrDefault(Result.retry())
    }
    companion object {
        const val NAME="focusguard-gentle"
        fun schedule(ctx:Context) {
            WorkManager.getInstance(ctx).enqueueUniquePeriodicWork(NAME,ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<WellbeingReminderWorker>(1,TimeUnit.HOURS).build())
        }
    }
}
