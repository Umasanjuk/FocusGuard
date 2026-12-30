package com.focusguard.app.wellbeing

import com.focusguard.app.domain.*
import java.time.*

data class Slice(val pkg: String, val start: Long, val end: Long, val kind: String = "USAGE")
data class Observation(val at: Long, val pkg: String, val shield: Boolean? = null, val off: Boolean = false)
data class Playback(val ranges: List<Slice>, val foreground: String, val shield: String)

object WellbeingTimeline {
    // Excluded applications still close the previous app. Filter labels only after replay.
    fun replay(events: List<Transition>, hints: List<Observation>, start: Long, end: Long,
               previous: String, shielded: String, awake: Boolean): Playback {
        val spans = mutableListOf<Slice>()
        val timeline = Timeline { pkg, span ->
            if (span.end > start) spans.add(Slice(pkg, maxOf(start, span.start), span.end))
        }
        val history = events.filter { it.time < end }.toMutableList()
        if (previous.isNotEmpty() && history.none { it.time <= start && it.kind == Kind.RESUME && it.pkg == previous })
            history.add(Transition(start,Kind.RESUME,previous,synthetic=true))
        for (hint in hints) {
            if (hint.off) history.add(Transition(hint.at, Kind.OFF))
            else if (hint.shield == null && hint.pkg.isNotEmpty() &&
                events.none { it.pkg == hint.pkg && it.kind == Kind.RESUME && kotlin.math.abs(it.time-hint.at)<1000 })
                history.add(Transition(hint.at,Kind.RESUME,hint.pkg,synthetic=true))
        }
        // Vivo can publish RESUMED just before KEYGUARD_HIDDEN. Delay that
        // resume until unlock, without billing any of the locked interval.
        history.sortBy { it.time }
        var pending: Transition? = null
        var asleep = false
        var locked = false
        for ((i,event) in history.withIndex()) {
            // Collapse an in-package activity recreation only when no other
            // foreground, keyguard or screen transition intervened.
            if(event.kind==Kind.PAUSE && event.pkg==timeline.open?.pkg) {
                val next=history.getOrNull(i+1)
                if(next!=null && next.kind==Kind.RESUME && next.pkg==event.pkg &&
                    next.component==event.component && next.time-event.time<=Tracking.VERIFY) continue
            }
            if(event.kind==Kind.RESUME && i>0) {
                val prior=history[i-1]
                if(prior.kind==Kind.PAUSE && prior.pkg==event.pkg && event.pkg==timeline.open?.pkg &&
                    prior.component==event.component && event.time-prior.time<=Tracking.VERIFY) continue
            }
            if (event.time > end) break
            if (event.synthetic && timeline.open?.pkg == event.pkg) continue
            when(event.kind) {
                Kind.OFF,Kind.LOCK,Kind.BOOT,Kind.SHUTDOWN -> {
                    asleep=true
                    if(event.kind!=Kind.OFF) locked=true
                    pending=null
                }
                Kind.RESUME -> if(asleep) pending=event
                Kind.PAUSE,Kind.STOP -> if(event.pkg==pending?.pkg) pending=null
                Kind.UNLOCK,Kind.INTERACTIVE -> {
                    if(event.kind==Kind.UNLOCK) locked=false
                    if(!locked) asleep=false
                }
                else -> Unit
            }
            timeline.accept(event)
            if(!asleep && pending!=null) {
                if(event.time-pending.time in 0..3000L) timeline.accept(pending.copy(time=event.time))
                pending=null
            }
        }
        val active = timeline.open
        if (active != null && awake && end > maxOf(start,active.start))
            spans.add(Slice(active.pkg, maxOf(start,active.start),end))
        val masks = mutableListOf<Slice>()
        var shield = shielded
        var since = start
        val boundaries=history.filter { it.kind in setOf(Kind.OFF,Kind.LOCK,Kind.SHUTDOWN,Kind.BOOT) && it.time>=start }
            .map { Observation(it.time,"",off=true) }
        for (hint in (hints+boundaries).sortedBy { it.at }) {
            if (hint.shield == null && !hint.off &&
                (shield.isEmpty() || hint.pkg==shield || hint.pkg.isBlank() || hint.at<start)) continue
            val at = hint.at.coerceIn(start,end)
            if (shield.isNotEmpty() && at>since) masks.add(Slice(shield,since,at,"SHIELD"))
            shield = if (hint.shield == true) hint.pkg else ""
            since = at
        }
        if (shield.isNotEmpty() && end>since) masks.add(Slice(shield,since,end,"SHIELD"))
        val result = mutableListOf<Slice>()
        val covered = masks.map { Span(it.start,it.end) }
        for (s in spans) for (gap in Span(s.start,s.end).gaps(covered)) {
            result.add(s.copy(start=gap.start,end=gap.end))
        }
        if(!awake) shield=""
        return Playback((result+masks).sortedBy { it.start },if(awake) active?.pkg.orEmpty() else "",shield)
    }

    fun split(slice: Slice, zone: ZoneId): List<Slice> = buildList {
        var cursor = slice.start
        while (cursor < slice.end) {
            val at = Instant.ofEpochMilli(cursor).atZone(zone)
            val hour = at.toLocalDateTime().withMinute(0).withSecond(0).withNano(0)
                .plusHours(1).atZone(zone).toInstant().toEpochMilli()
            val transition = zone.rules.nextTransition(at.toInstant())?.instant?.toEpochMilli() ?: Long.MAX_VALUE
            val cut = minOf(hour,transition,slice.end)
            check(cut > cursor)
            add(slice.copy(start=cursor,end=cut))
            cursor = cut
        }
    }
}

object WellbeingCoverage {
    fun cutoff(now: Long, zone: ZoneId) = minOf(now-72*3600000L,
        Instant.ofEpochMilli(now).atZone(zone).toLocalDate().minusDays(3).atStartOfDay(zone).toInstant().toEpochMilli())
    fun confirmed(ms: Long) = ms>=1000L
    fun covered(span: Span, gaps: List<Span>): Long {
        if (span.end <= span.start) return 0L
        return span.gaps(gaps.sortedBy { it.start }).sumOf { it.end-it.start }
    }
    fun label(pkg: String, label: String?) = label?.trim()?.takeIf { it.isNotBlank() } ?: pkg
    fun surface(pkg:String,own:String,home:Set<String>,ime:String):String? = when {
        pkg.isBlank() -> "Unknown"
        pkg==own -> "FocusGuard"
        pkg in home -> "Launcher"
        Tracking.transient(pkg,ime) || pkg.endsWith(".permissioncontroller") ||
            pkg=="com.android.bbk.lockscreen3" -> "System UI / IME"
        else -> null
    }
    fun excluded(pkg: String, own: String, home: Set<String>, ime: String, system: Boolean) =
        system || pkg.isBlank() || pkg == own || pkg in home || Tracking.transient(pkg,ime)
}
