package com.focusguard.app.services

import com.focusguard.app.enforcement.ProtectedPackageRegistry
import android.content.Context
import android.os.SystemClock
import com.focusguard.app.data.FocusStore
import com.focusguard.app.domain.*
import com.focusguard.app.domain.Policy.Stamp

/** Serialized on FocusApplication.worker. Only advance the in-memory clock after commit. */
class UsageTrackingService {
    private var active = ""
    private var last: Stamp? = null
    private var uptime = 0L
    private var shield = false

    fun finishRecovered(pkg: String) {
        if (active == pkg) last = null
    }

    fun switch(store: FocusStore, pkg: String, t: Stamp, awake: Boolean, boundary: Boolean, tick: Long) =
        advance(store, t, pkg, false, awake, boundary, tick)

    fun flush(store: FocusStore, t: Stamp, overlay: Boolean = shield) =
        advance(store, t, active, overlay, true, false)

    private fun advance(store: FocusStore, t: Stamp, pkg: String, overlay: Boolean,
                        awake: Boolean, boundary: Boolean, tick: Long = SystemClock.uptimeMillis()) {
        val prior = last
        val slept = prior != null && t.elapsed - prior.elapsed - (tick - uptime) > 250
        val span = prior?.let { Tracking.live(it, t, awake || boundary, tick - uptime) }
        // Delayed work must be reconciled against competing activities before credit.
        val delayed = prior != null && t.elapsed - prior.elapsed > Tracking.RECONCILE
        store.atomic {
            // Missing screen broadcast: do not let a later replay bridge deep sleep.
            if (slept) {
                store.boundary(prior.wall, false)
                if (awake) store.boundary(t.wall, true)
            }
            if (boundary) store.boundary(t.wall, awake)
            else if (active.isNotEmpty() && active != pkg) store.exit(t.wall)
            if (active.isNotEmpty() && span != null && (!delayed || shield)) store.append(active, span, shield, false)
            if (delayed) store.retainReplay(requireNotNull(prior).wall)
            store.session(pkg, t, awake, overlay)
        }
        active = pkg
        last = t
        uptime = tick
        shield = overlay
    }

    companion object {
        data class Evidence(val foreground: String?, val exited: String?, val exitAt: Long = 0,
                            val resumedAt: Long = 0)

        /** Re-read the open interval on each pass, including events preceding the cursor.
         * SQLite coverage (including shields) makes replays idempotent. */
        @Suppress("DEPRECATION")
        fun recover(ctx: Context, store: FocusStore, confirmed: String? = null,
                    full: Boolean = false): Evidence {
            val none = Evidence(null, null)
            if (!Device.usage(ctx)) return none
            val registry = ProtectedPackageRegistry.current(ctx)
            val targets = store.targets().filter { registry.allows(it.pkg) }.associateBy { it.pkg }
            val now = store.now()
            val saved = store.snapshot()
            val sameBoot = Tracking.sameBoot(saved.stamp, now)
            val start = Tracking.replayStart(now, saved.stamp, saved.reconciled, saved.start,
                saved.replayFrom, full)
            // During study we still need transition evidence even with zero daily rules.
            if (start >= now.wall || (targets.isEmpty() && store.studyRuntime.phase(now) == null)) return none
            val events = UsageEventSource(ctx).read(start, now.wall)
            val midnight = store.local(now.wall).toLocalDate().atStartOfDay(java.time.ZoneId.systemDefault())
                .toInstant().toEpochMilli()
            events.addAll(store.boundaries(start))
            val awake = Device.unlocked(ctx)
            val spans = mutableListOf<Pair<String,Span>>()
            val timeline = Timeline { pkg, span ->
                if (pkg in targets) spans.add(pkg to span)
            }
            UsageReplay.apply(events.sortedBy { it.time },timeline)
            // Only restore a missing resume if no later Android transition contradicts it.
            if (timeline.open == null && sameBoot && saved.awake && saved.pkg in targets &&
                saved.start >= start && saved.start > 0 && confirmed == saved.pkg &&
                events.none { it.time >= saved.start && it.kind != Kind.INTERACTIVE }) {
                timeline.accept(Transition(saved.start, Kind.RESUME, saved.pkg!!, synthetic = true))
            }
            val observed = timeline.open?.pkg?.takeIf { timeline.observed }
            if (!saved.shield) timeline.confirm(now, awake, observed ?: confirmed,
                if (observed != null) now else saved.stamp)
            store.atomic {
                for ((pkg, span) in spans) {
                    val since = targets.getValue(pkg).since
                    for ((part, imported) in Tracking.creditParts(span,since,midnight,start))
                        store.append(pkg,part,false,true,imported)
                }
                if (full) for (target in targets.values) {
                    if (target.since >= midnight && (start > midnight || events.none { it.pkg == target.pkg })) {
                        store.markPartial(target.pkg,store.day(now))
                    }
                }
                store.reconciled(now.wall, timeline.open?.takeIf { it.pkg in targets }?.start ?: 0L)
            }
            return Evidence(timeline.open?.pkg?.takeIf { awake }, timeline.lastExit,
                timeline.lastExitAt, timeline.open?.start ?: 0L)
        }
    }
}
