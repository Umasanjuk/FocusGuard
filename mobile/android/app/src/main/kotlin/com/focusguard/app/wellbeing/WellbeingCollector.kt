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
        runCatching { androidx.work.WorkManager.getInstance(host).cancelUniqueWork(WellbeingMaintenanceWorker.NAME) }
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
                scheduled=runCatching { WellbeingMaintenanceWorker.schedule(host) }.isSuccess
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
                    val lower=if(safe && prior.active.isNotEmpty()) minOf(start,prior.since.coerceAtLeast(cutoff)) else start
                    val events=if(permitted && now.wall>lower && issue!="CLOCK_CHANGE")
                        UsageEventSource(host).read(lower,now.wall,includeDialogs=true) else emptyList()
                    val slept = !prior.awake && events.firstOrNull()?.kind in
                        setOf(null,Kind.UNLOCK,Kind.INTERACTIVE,Kind.OFF,Kind.LOCK)
                    if(issue=="SERVICE_GAP" && slept && running && prior.wall>=cutoff) issue=null
                    val classifier=WellbeingAppClassifier(host)
                    val playback=WellbeingTimeline.replay(events,
                        if(permitted) pending else emptyList(),start,now.wall,
                        if(safe && (issue==null || events.any { it.kind==Kind.PAUSE || it.kind==Kind.STOP }))
                            prior.active else "",if(!cold && sameBoot) prior.shield else "",awake)
                    val labels=mutableMapOf<String,String>()
                    val slices=playback.ranges.flatMap { s ->
                        val label=classifier.label(s.pkg) ?: return@flatMap emptyList()
                        labels[s.pkg]=label
                        WellbeingTimeline.split(s,zone)
                    }
                    if(issue==null && classifier.unknown) issue="CLASSIFICATION_UNKNOWN"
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
