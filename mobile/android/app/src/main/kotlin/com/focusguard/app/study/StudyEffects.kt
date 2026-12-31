package com.focusguard.app.study

import android.app.*
import android.content.*
import android.os.Build
import android.os.SystemClock
import android.text.format.DateFormat
import android.util.Log
import com.focusguard.app.FocusApplication
import com.focusguard.app.MainActivity
import com.focusguard.app.services.Device
import java.util.Date

/** A successful null means finished. An exception cannot authorize teardown. */
internal class StudyReadGate {
    private val budget=com.focusguard.app.domain.RetryBudget()
    fun reset()=budget.success()
    fun <T> resolve(sample:Result<StudyPhase?>, retry:(Long)->Unit, unavailable:()->T,
                    confirmed:(StudyPhase?)->T):T {
        if(sample.isFailure) {
            budget.next()?.let(retry)
            return unavailable()
        }
        reset()
        return confirmed(sample.getOrThrow())
    }
}

class StudyBoundaryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext as FocusApplication
        val pending = goAsync()
        app.worker.post {
            try { app.study.refresh(true) } finally { pending.finish() }
        }
    }
}

/** Serialized on FocusApplication.worker. No foreground service or exact-alarm access. */
class StudyEffects(private val app: FocusApplication) {
    val zen = StudyZen(app)
    val contacts = EmergencyContact(app)
    private val manager = requireNotNull(app.getSystemService(NotificationManager::class.java))
    private val alarms = requireNotNull(app.getSystemService(AlarmManager::class.java))
    private val alarm = PendingIntent.getBroadcast(app, 93, Intent(app, StudyBoundaryReceiver::class.java),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    private val recovery = StudyReadGate()
    private val tick = Runnable { refresh(false) }
    private var lastPhase: Pair<String, Boolean>? = null
    private var deadline = -1L
    private var rule = "Off"
    private var posted = false
    private val channel = "study_session"
    private val id = 321
    private fun allowed() = manager.areNotificationsEnabled() &&
        manager.getNotificationChannel(channel)?.importance != NotificationManager.IMPORTANCE_NONE
    private fun promoted() = Build.VERSION.SDK_INT >= 36 &&
        runCatching { manager.canPostPromotedNotifications() }.getOrDefault(false)

    private fun note(p: StudyPhase, styled: Boolean): Notification {
        fun action(exit: Boolean) = PendingIntent.getActivity(app,if (exit) 91 else 90,
            studyIntent(app,exit),PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val back = action(false)
        val until = System.currentTimeMillis() + p.remaining
        val title = if (p.focus) "Focus session" else "Study break"
        val ends = DateFormat.getTimeFormat(app).format(Date(until))
        val b = Notification.Builder(app,channel).setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(title).setContentText("Session ends $ends")
            .setOnlyAlertOnce(true).setOngoing(true).setShowWhen(true)
            .setWhen(until).setUsesChronometer(true).setChronometerCountDown(true)
            .setTimeoutAfter(p.remaining).setContentIntent(back)
            .addAction(Notification.Action.Builder(null as android.graphics.drawable.Icon?, "Return to Study", back).build())
            .addAction(Notification.Action.Builder(null as android.graphics.drawable.Icon?, "Emergency Exit", action(true)).build())
        val progress = (100 * p.committed / p.total).toInt()
        if (Build.VERSION.SDK_INT >= 36 && styled) {
            b.setStyle(Notification.ProgressStyle()
                .addProgressSegment(Notification.ProgressStyle.Segment(100)).setProgress(progress))
            if (Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1 && promoted())
                b.setRequestPromotedOngoing(true)
        } else b.setProgress(100,progress,false)
        return b.build()
    }

    private fun publish(p: StudyPhase?) {
        if (p == null || !allowed()) {
            manager.cancel(id)
            posted = false
            return
        }
        manager.createNotificationChannel(NotificationChannel(channel,"Study sessions",NotificationManager.IMPORTANCE_LOW))
        runCatching { manager.notify(id,note(p,true)) }
            .getOrElse { manager.notify(id,note(p,false)) }
        posted = true
    }

    fun refresh(invalidate: Boolean): Map<String,Any> {
        app.worker.removeCallbacks(tick)
        val sample = runCatching { app.store.let { it.studyRuntime.phase(it.now()) } }
        return recovery.resolve(sample, { app.worker.postDelayed(tick,it) }, {
            status("Unavailable · study state unknown","Unknown · check Android","Unknown · check Android")
        }) { applyPhase(it,invalidate) }
    }

    private fun applyPhase(p:StudyPhase?,invalidate:Boolean):Map<String,Any> {
        val pair = p?.let { it.id to it.focus }
        val changed = pair != lastPhase
        lastPhase = pair
        val next = if (p == null) -1L else SystemClock.elapsedRealtime() + p.untilBoundary
        if (next < 0 || kotlin.math.abs(next - deadline) > 500 || changed || invalidate) {
            runCatching {
                if (next < 0) alarms.cancel(alarm)
                else alarms.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,next,alarm)
                deadline = next
            }.onFailure { Log.w("Study","Boundary alarm unavailable") }
        }
        if (p != null) app.worker.postDelayed(tick,minOf(30000L,p.untilBoundary.coerceAtLeast(20)))
        rule = runCatching { zen.reconcile(p?.focus == true) }.getOrDefault("Unavailable")
        runCatching { publish(p) }.onFailure { posted = false }
        if (invalidate || changed) app.invalidation.changed()
        val ready = app.protection.healthy && Device.canShow(app)
        return status(when {
            !ready -> "Unavailable · check permissions"
            !Device.usage(app) -> "Limited · usage access off"
            p == null -> "Ready"
            !p.focus -> "On break"
            else -> "Active"
        },rule,when {
                !allowed() -> "Permission or channel off"
                p == null -> "Ready"
                posted && runCatching { manager.activeNotifications.any { it.id == id } }
                    .getOrDefault(false) -> "Ongoing"
                posted -> "Requested · check Android"
                else -> "Unavailable"
            })
    }

    private fun status(blocking:String,dnd:String,notifications:String)=mapOf(
        "blocking" to blocking, "dnd" to dnd, "enabled" to zen.enabled, "repeat" to zen.repeat,
        "policyAccess" to zen.access, "api" to Build.VERSION.SDK_INT,
        "contact" to contacts.available, "notifications" to notifications,"promotion" to promoted())

    fun erase() {
        recovery.reset()
        app.worker.removeCallbacks(tick)
        alarms.cancel(alarm)
        manager.cancel(id)
        zen.erase()
        contacts.clear()
        lastPhase = null
    }

    companion object {
        const val RETURN = "com.focusguard.app.STUDY"
        const val EXIT = "com.focusguard.app.STUDY_EXIT"
        fun studyIntent(context: Context, exit: Boolean = false) =
            Intent(context, MainActivity::class.java).setAction(if (exit) EXIT else RETURN)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
    }
}
