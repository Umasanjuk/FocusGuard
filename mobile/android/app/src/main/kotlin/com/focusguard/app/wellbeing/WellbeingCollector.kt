package com.focusguard.app.wellbeing

import android.os.*
import android.util.Log
import com.focusguard.app.FocusApplication
import com.focusguard.app.domain.Kind
import com.focusguard.app.services.Device
import com.focusguard.app.services.UsageEventSource
import java.time.ZoneId

/** Only reads Android history off the enforcement queue. All database access
 * runs on the existing storage queue, yielding between small import batches. */
class WellbeingCollector(private val host:FocusApplication) {
    private val thread = HandlerThread("wellbeing-reader",Process.THREAD_PRIORITY_BACKGROUND).apply { start() }
    private val reader = Handler(thread.looper)
    private val hints = mutableListOf<Observation>()
    private val callbacks = mutableListOf<(Boolean)->Unit>()
    private var busy=false
    private var again=false
    @Volatile private var running=false
    private var scheduled=false
    private var initial=true
    private var lastWindow=""
    private var epoch=0
    private val tick=object:Runnable {
        override fun run(){
            if(!running) return
            request()
            reader.postDelayed(this,20000)
        }
    }

    fun monitoring(enable:Boolean) {
        host.worker.post {
            running=enable
            reader.removeCallbacks(tick)
            if(enable) reader.post(tick) else request()
        }
    }
    fun reset() {
        epoch++
        scheduled=false
        initial=true
        runCatching { androidx.work.WorkManager.getInstance(host).cancelUniqueWork(WellbeingMaintenanceWorker.NAME); androidx.work.WorkManager.getInstance(host).cancelUniqueWork(WellbeingReminderWorker.NAME) }
        running=false
        reader.removeCallbacks(tick)
        hints.clear()
        lastWindow=""
    }
    fun observe(event:Observation) {
        host.worker.post {
            if(event.shield==null && !event.off && event.pkg==lastWindow) return@post
            if(event.shield==null) lastWindow=event.pkg
            if(hints.size>=512) {
                if(busy) { again=true;return@post }
                hints.clear()
            }
            hints.add(event)
            collect()
        }
    }
    fun request(done:((Boolean)->Unit)?=null) {
        host.worker.post {
            if(done!=null) callbacks.add(done)
            collect()
        }
    }

    fun parity(done:(String)->Unit) {
        host.worker.post {
            val now=System.currentTimeMillis()
            val zone=ZoneId.systemDefault()
            val today=java.time.Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
            val start=today.atStartOfDay(zone).toInstant().toEpochMilli()
            val snapshot=runCatching { host.store.wellbeing.parity(today.toString()) }.getOrNull()
                ?: return@post done("No snapshot available")
            reader.post {
                val reference=runCatching {
                    check(Device.usage(host))
                    val manager=host.getSystemService(android.app.usage.UsageStatsManager::class.java)
                    val buckets=manager.queryAndAggregateUsageStats(start,now)
                    check(buckets.isNotEmpty())
                    val raw=buckets.values.sumOf { it.totalTimeInForeground }
                    val events=UsageEventSource(host).read(start-21600000,now,includeDialogs=true,diagnostic=true)
                    val spans=WellbeingTimeline.replay(events,emptyList(),start,now,"","",Device.unlocked(host)).ranges
                    val classifier=WellbeingAppClassifier(host)
                    val totals=mutableMapOf<String,Long>()
                    val excluded=mutableMapOf<String,Long>()
                    for(s in spans) {
                        val reason=classifier.surface(s.pkg) ?: continue
                        val gaps=com.focusguard.app.domain.Span(s.start,s.end).gaps(snapshot.second)
                        val duration=gaps.sumOf { it.end-it.start }
                        totals[reason]=(totals[reason] ?: 0L)+duration
                        val pkg=s.pkg.ifBlank { "(no package supplied)" }
                        excluded[pkg]=(excluded[pkg] ?: 0L)+duration
                    }
                    buildString {
                        appendLine("Android buckets · ${measure(raw)}")
                        appendLine("These buckets can overlap or start outside local midnight. They are not Digital Wellbeing totals.")
                        val bySurface=buckets.values.groupBy { classifier.surface(it.packageName) }
                        var remaining=raw
                        for(key in listOf("FocusGuard","Launcher","System UI / IME","Unknown")) {
                            val ms=bySurface[key].orEmpty().sumOf { it.totalTimeInForeground }
                            remaining-=ms
                            appendLine("$key · ${measure(ms)}")
                        }
                        appendLine("Settings (eligible) · ${measure(buckets["com.android.settings"]?.totalTimeInForeground ?: 0L)}")
                        snapshot.third?.let { appendLine("Remaining bucket difference after exclusions vs credited · ${measure(remaining-it)}") }
                        appendLine("Excluded event spans since midnight")
                        for(key in listOf("FocusGuard","Launcher","System UI / IME","Unknown"))
                            appendLine("$key · ${measure(totals[key] ?: 0)}")
                        appendLine("Top excluded activities")
                        excluded.entries.sortedByDescending { it.value }.take(5).forEach {
                            appendLine("${it.key} · ${measure(it.value)}")
                        }
                        append("Available events only. Hidden labels use package names. Transient windows without activity events are not measurable.")
                    }
                }.getOrDefault("Android reference unavailable")
                done(snapshot.first+"\n"+reference)
            }
        }
    }

    private fun collect(){
        if(busy){ again=true; return }
        busy=true
        val generation=epoch
        val listeners=callbacks.toList()
        callbacks.clear()
        fun complete(ok:Boolean) {
            busy=false
            listeners.forEach { it(ok && generation==epoch) }
            if(again) {
                again=false
                host.worker.post { collect() }
            }
        }
        fun failed(e:Throwable) {
            Log.w("FocusGuard","Wellbeing snapshot: "+e.javaClass.simpleName)
            complete(false)
        }
        try {
            val store=host.store
            val data=store.wellbeing
            val prior=data.checkpoint() ?: return complete(false)
            if(!scheduled) {
                scheduled=runCatching { WellbeingMaintenanceWorker.schedule(host); WellbeingReminderWorker.schedule(host) }.isSuccess
            }
            val now=store.now()
            val pending=hints.toList()
            val cold=initial
            reader.post {
                try {
                    val zone=ZoneId.systemDefault()
                    val cutoff=WellbeingCoverage.cutoff(now.wall,zone)
                    val start=prior.wall.coerceIn(cutoff,now.wall)
                    val permitted=Device.usage(host)
                    val awake=Device.unlocked(host)
                    val sameBoot=prior.boot==now.boot && now.boot>=0
                    val drift=kotlin.math.abs((now.wall-prior.wall)-(now.elapsed-prior.elapsed))
                    var issue=when {
                        !permitted -> "USAGE_REVOKED"
                        prior.wall==0L -> "EVENTS_MISSING"
                        !sameBoot -> "BOOT"
                        cold && prior.shield.isNotEmpty() -> "OVERLAY_UNKNOWN"
                        drift>3000 || prior.zone!=zone.id -> "CLOCK_CHANGE"
                        now.wall-prior.wall>60000 -> "SERVICE_GAP"
                        else -> null
                    }
                    val safe=sameBoot && (issue==null || issue=="SERVICE_GAP")
                    // Replay today's uncredited holes once after upgrade/restart. A short
                    // overlap on normal ticks catches late event delivery.
                    val midnight=java.time.Instant.ofEpochMilli(now.wall).atZone(zone).toLocalDate().atStartOfDay(zone).toInstant().toEpochMilli()
                    val replayFrom=when {
                        !permitted || issue=="CLOCK_CHANGE" -> start
                        cold -> minOf(start,midnight)
                        else -> maxOf(midnight,start-60000L).coerceAtMost(start)
                    }
                    val lower=minOf(replayFrom-(if(cold) 6*3600000L else 60000L),
                        if(safe && prior.active.isNotEmpty()) prior.since.coerceAtLeast(cutoff) else start)
                    val events=if(permitted && now.wall>lower && issue!="CLOCK_CHANGE")
                        UsageEventSource(host).read(lower,now.wall,includeDialogs=true) else emptyList()
                    val slept = !prior.awake && events.firstOrNull { it.time>=start }?.kind in
                        setOf(null,Kind.UNLOCK,Kind.INTERACTIVE,Kind.OFF,Kind.LOCK)
                    if(issue=="SERVICE_GAP" && slept && running && prior.wall>=cutoff) issue=null
                    val classifier=WellbeingAppClassifier(host)
                    val recovered=if(replayFrom<start) WellbeingTimeline.replay(events,emptyList(),
                        replayFrom,start,"","",false).ranges else emptyList()
                    val liveEvents=when {
                        !safe && prior.wall!=0L -> events.filter { it.time>=start }
                        issue=="SERVICE_GAP" && events.none { it.time>=start && it.kind in setOf(Kind.PAUSE,Kind.STOP,Kind.OFF,Kind.LOCK) } ->
                            events.filter { it.time>=start }
                        else -> events
                    }
                    val playback=WellbeingTimeline.replay(liveEvents,
                        if(permitted) pending else emptyList(),start,now.wall,
                        if(safe && (issue==null || events.any { it.time>=start && it.pkg==prior.active && (it.kind==Kind.PAUSE || it.kind==Kind.STOP) }))
                            prior.active else "",if(!cold && sameBoot && prior.awake) prior.shield else "",awake)
                    val labels=mutableMapOf<String,String>()
                    val slices=(recovered+playback.ranges).flatMap { s ->
                        val label=classifier.label(s.pkg) ?: return@flatMap emptyList()
                        labels[s.pkg]=label
                        WellbeingTimeline.split(s,zone)
                    }
                    if(issue==null && (recovered+playback.ranges).any { it.pkg.isBlank() }) issue="CLASSIFICATION_UNKNOWN"
                    val active=if(playback.shield.isEmpty()) playback.foreground else playback.shield
                    val since=if(active==prior.active && safe) prior.since else
                        events.lastOrNull { it.pkg==active && it.kind==Kind.RESUME }?.time ?: start
                    val batch=Batch(prior,Checkpoint(prior.user,now.wall,now.elapsed,now.boot,
                        active,playback.shield,zone.id,since,awake),start,slices,labels,issue,awake)
                    fun commit(index:Int) {
                        if(generation!=epoch) return complete(false)
                        try {
                            val until=minOf(index+12,slices.size)
                            store.atomic {
                                if(index==0) data.prepare(batch)
                                data.write(batch,slices.subList(index,until))
                                if(until==slices.size) data.finish(batch)
                            }
                            if(until<slices.size) host.worker.post { commit(until) }
                            else {
                                initial=false
                                hints.subList(0,pending.size).clear()
                                complete(permitted)
                            }
                        } catch(e:Exception){ failed(e) }
                    }
                    host.worker.post { commit(0) }
                } catch(e:Exception){ host.worker.post { failed(e) } }
            }
        } catch(e:Exception){ failed(e) }
    }
}

internal fun measure(ms:Long)="$ms ms (${ms/60000} min)"
