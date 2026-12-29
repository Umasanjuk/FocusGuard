package com.focusguard.app.services

import android.app.*
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import androidx.work.*
import com.focusguard.app.FocusApplication
import com.focusguard.app.MainActivity
import com.focusguard.app.R
import com.focusguard.app.domain.ProtectionHealth
import java.util.concurrent.TimeUnit

class ProtectionHealthWorker(ctx: Context, params: WorkerParameters) : Worker(ctx,params) {
    override fun doWork(): Result {
        val app = applicationContext as FocusApplication
        return try {
            app.protection.inspect()
            Result.success()
        } catch (e: Exception) {
            app.diagnostics.event("Failure","Watchdog " + e.javaClass.simpleName)
            Result.retry()
        }
    }
}

/** No accessibility self-start. Only a service callback can renew the in-process heartbeat. */
class ProtectionMonitor(private val app: FocusApplication) {
    private val prefs = app.getSharedPreferences("protection",Context.MODE_PRIVATE)
    private val notifications = requireNotNull(app.getSystemService(NotificationManager::class.java))
    private val target = ComponentName(app,AppMonitorAccessibilityService::class.java)
    private val workName = "focusguard-protection"
    @Volatile var bound = false
        private set
    @Volatile var generation = 0L
        private set
    @Volatile private var heartbeat = -1L
    @Volatile private var tracking = false
    @Volatile private var failed = false
    private var scheduled = false
    @Volatile private var requiresVerifiedLock = false
    val age get() = if (heartbeat < 0) -1 else SystemClock.elapsedRealtime() - heartbeat
    val enabled get() = Settings.Secure.getString(app.contentResolver,
        Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES).orEmpty().split(':')
        .any { ComponentName.unflattenFromString(it) == target }
    val healthy get() = !failed && ProtectionHealth.fresh(enabled,bound,age,tracking)
    val ongoing get() = prefs.getBoolean("ongoing",false)
    val reviewed get() = prefs.getBoolean("reviewed",false)

    @Synchronized fun schedule() {
        if (scheduled) return
        WorkManager.getInstance(app).enqueueUniquePeriodicWork(workName, ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<ProtectionHealthWorker>(15,TimeUnit.MINUTES)
                .setInitialDelay(15,TimeUnit.MINUTES).build())
        scheduled = true
    }

    @Synchronized fun connect() {
        generation = prefs.getLong("generation",0)+1
        prefs.edit().putLong("generation",generation).putBoolean("armed",true).apply()
        heartbeat = -1
        bound = true
        failed = false
    }

    @Synchronized fun disconnect() { bound = false; failed = true }

    @Synchronized fun pulse(active: Boolean, owner: Long) {
        if (!bound || generation != owner) return
        val recovered = failed || heartbeat < 0 || prefs.contains("gap")
        tracking = active
        heartbeat = SystemClock.elapsedRealtime()
        if (!active && requiresVerifiedLock) return
        requiresVerifiedLock = false
        failed = false
        if (recovered) {
            prefs.edit().remove("gap").apply()
            notifications.cancel(32)
            if (ongoing && healthy) notify(false)
        }
    }

    @Synchronized fun gap(reason: String, overlay: Boolean = false) {
        if (overlay) requiresVerifiedLock = true
        if (!prefs.getBoolean("armed",false)) return
        failed = true
        if (!prefs.contains("gap")) {
            prefs.edit().putLong("gap",System.currentTimeMillis()).apply()
            app.diagnostics.event("Gap",reason,generation=generation)
            notifications.cancel(31)
        }
        notify(true)
    }

    @Synchronized fun inspect() {
        exits()
        if (!prefs.getBoolean("armed",false)) return
        if (!healthy && (!bound || age >= 0) && (Device.unlocked(app) || !enabled || !bound))
            gap("No fresh bound service heartbeat")
    }

    @Synchronized fun exits() {
        if (Build.VERSION.SDK_INT < 30) return
        runCatching {
            val manager = requireNotNull(app.getSystemService(ActivityManager::class.java))
            val last = prefs.getLong("exit",0)
            val history = manager.getHistoricalProcessExitReasons(app.packageName,0,12)
                .filter { it.timestamp > last }.sortedBy { it.timestamp }
            for (exit in history) {
                val reason = when (exit.reason) {
                    ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
                    ApplicationExitInfo.REASON_USER_REQUESTED ->
                        if (exit.description.orEmpty().replace("-"," ").contains("remove task",true))
                            "REMOVE TASK" else "USER REQUESTED"
                    else -> "OTHER (${exit.reason})"
                }
                app.diagnostics.event("Process",reason,generation=generation,at=exit.timestamp)
                if (prefs.getBoolean("armed",false))
                    app.diagnostics.event("Gap","Process exited · $reason",generation=generation,at=exit.timestamp)
            }
            history.lastOrNull()?.let { prefs.edit().putLong("exit",it.timestamp).apply() }
        }.onFailure { app.diagnostics.event("Failure","Exit history unavailable") }
    }

    fun configure(key: String, value: Boolean) {
        require(key == "ongoing" || key == "reviewed")
        prefs.edit().putBoolean(key,value).apply()
        if (key == "ongoing") {
            if (value && healthy) notify(false) else notifications.cancel(31)
        }
    }

    private fun notify(paused: Boolean) {
        if (!notifications.areNotificationsEnabled()) return
        runCatching {
            val channel = if (paused) NotificationChannel("protection-alerts","Protection alerts",
                NotificationManager.IMPORTANCE_HIGH) else NotificationChannel("protection-status",
                "Protection status",NotificationManager.IMPORTANCE_LOW)
            notifications.createNotificationChannel(channel)
            val settings = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            val open = if (paused && !enabled && settings.resolveActivity(app.packageManager) != null)
                settings else Intent(app,MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val tap = PendingIntent.getActivity(app,if (paused) 32 else 31,open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val note = Notification.Builder(app,channel.id).setSmallIcon(R.drawable.mark)
                .setContentTitle(if (paused) "Protection paused — tap to restore" else "FocusGuard monitoring")
                .setContentText(if (paused) "Review accessibility and background access." else "Tap to check current protection.")
                .setOngoing(!paused).setOnlyAlertOnce(true).setContentIntent(tap).setAutoCancel(paused).build()
            notifications.notify(if (paused) 32 else 31,note)
        }.onFailure { app.diagnostics.event("Failure","Notification " + it.javaClass.simpleName) }
    }

    @Synchronized fun erase() {
        scheduled = false
        prefs.edit().clear().apply()
        WorkManager.getInstance(app).cancelUniqueWork(workName)
    }
}
