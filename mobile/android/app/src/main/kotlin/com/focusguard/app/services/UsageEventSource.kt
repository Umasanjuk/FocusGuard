package com.focusguard.app.services

import android.app.usage.UsageEvents.Event
import android.app.usage.UsageEventsQuery
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Build
import com.focusguard.app.domain.*

class UsageEventSource(private val ctx: Context) {
    private val manager = requireNotNull(ctx.getSystemService(UsageStatsManager::class.java))
    private val kinds = mapOf(
        Event.ACTIVITY_RESUMED to Kind.RESUME, Event.ACTIVITY_PAUSED to Kind.PAUSE,
        Event.ACTIVITY_STOPPED to Kind.STOP, Event.SCREEN_INTERACTIVE to Kind.INTERACTIVE,
        Event.SCREEN_NON_INTERACTIVE to Kind.OFF, Event.KEYGUARD_SHOWN to Kind.LOCK,
        Event.KEYGUARD_HIDDEN to Kind.UNLOCK, Event.DEVICE_SHUTDOWN to Kind.SHUTDOWN,
        Event.DEVICE_STARTUP to Kind.BOOT
    )

    @Suppress("DEPRECATION")
    fun read(start: Long, end: Long, includeDialogs: Boolean = false, diagnostic: Boolean = false): MutableList<Transition> {
        val stream = if (Build.VERSION.SDK_INT >= 35) {
            manager.queryEvents(UsageEventsQuery.Builder(start,end)
                .setEventTypes(*kinds.keys.toIntArray()).build())
        } else manager.queryEvents(start,end)
        checkNotNull(stream) { "Usage history unavailable" }
        val keyboard = Device.keyboard(ctx)
        val event = Event()
        val results = mutableListOf<Transition>()
        while (stream.hasNextEvent() && stream.getNextEvent(event)) {
            val kind = kinds[event.eventType] ?: continue
            val pkg = event.packageName.orEmpty()
            if (kind == Kind.RESUME || kind == Kind.PAUSE || kind == Kind.STOP) {
                val dialog = includeDialogs && pkg.endsWith(".permissioncontroller")
                if(pkg.isBlank()) {
                    if(!includeDialogs) continue
                } else if(!diagnostic && !dialog && Tracking.transient(pkg,keyboard)) continue
            }
            results.add(Transition(event.timeStamp,kind,pkg,event.className.orEmpty()))
        }
        return results
    }

    fun buckets(pkg: String, start: Long, end: Long): String =
        manager.queryUsageStats(UsageStatsManager.INTERVAL_DAILY,start,end).orEmpty()
            .filter { it.packageName == pkg }.joinToString("\n") {
                "Android bucket · ${it.totalTimeInForeground} ms\n${java.util.Date(it.firstTimeStamp)} – ${java.util.Date(it.lastTimeStamp)}"
            }.ifBlank { "Android bucket unavailable" }
}
