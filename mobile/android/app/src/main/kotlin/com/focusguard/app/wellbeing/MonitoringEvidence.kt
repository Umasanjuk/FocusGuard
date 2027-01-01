package com.focusguard.app.wellbeing

import com.focusguard.app.domain.Kind
import com.focusguard.app.domain.Transition

/** Evidence only. No output from this class is used to decide coverage or awards. */
internal object MonitoringEvidence {
    fun live(enabled: Boolean, bound: Boolean, healthy: Boolean, access: Boolean,
             tickAge: Long, commitAge: Long): String = when {
        !access -> "Usage access off"
        !enabled -> "Accessibility off"
        !bound -> "Accessibility disconnected"
        !healthy -> "Service heartbeat interrupted"
        tickAge !in 0..60000L -> "Waiting for collector heartbeat"
        commitAge !in 0..60000L -> "Waiting for a saved checkpoint"
        else -> "Active"
    }

    // A locked display alone is not proof of screen-off. Require an actual
    // non-interactive boundary and no subsequent wake or foreground evidence.
    fun screenOff(events: List<Transition>, start: Long, interactive: Boolean, previouslyOff: Boolean = false): Boolean {
        if (interactive) return false
        val boundary = events.lastOrNull { it.time <= start && it.kind in boundaries }
        return (previouslyOff || boundary?.kind == Kind.OFF) && events.none { it.time > start && it.kind in wake }
    }
    private val wake = setOf(Kind.INTERACTIVE, Kind.UNLOCK, Kind.RESUME, Kind.BOOT, Kind.SHUTDOWN)
    private val boundaries = wake + Kind.OFF

    fun interruption(issue: String, enabled: Boolean?, bound: Boolean, restarted: Boolean,
                     exit: String?, maintenance: Boolean, off: Boolean): String {
        val reason = when (issue) {
            "USAGE_REVOKED" -> "Usage access was unavailable"
            "SERVICE_GAP" -> when {
                exit == "LOW_MEMORY" -> "Android ended FocusGuard under memory pressure"
                exit == "REMOVE TASK" -> "FocusGuard was removed from Recents"
                exit == "USER REQUESTED" -> "Android recorded a user-requested exit"
                restarted -> "Process restarted, cause unknown"
                enabled == false -> "Accessibility was switched off"
                !bound -> "Accessibility was disconnected"
                off -> "Screen remained off"
                else -> "Collector checkpoint delayed"
            }
            "BOOT" -> "Device restarted"
            "CLOCK_CHANGE" -> "Clock or time zone changed"
            "OVERLAY_UNKNOWN" -> "Overlay state was unavailable"
            "CLASSIFICATION_UNKNOWN" -> "Foreground app could not be identified"
            "EVENTS_MISSING" -> "No prior checkpoint"
            else -> "Collector could not save a complete sample"
        }
        return buildString {
            append(reason)
            if (off && reason != "Screen remained off") append(" · screen off")
            if (maintenance) append(" · background check")
        }
    }

    fun periodicGap(issue: String?, duration: Long, enabled: Boolean?, off: Boolean) =
        issue == "SERVICE_GAP" && duration in 720000L..1200000L && enabled == true && !off

    fun suggestGuide(enabled: Boolean, gapTimes: List<Long>, now: Long): Boolean =
        enabled && gapTimes.distinct().count { now - it in 0..5400000L } >= 2
}

/** Storage queue only. Never reuse a live heartbeat across binding generations. */
internal class CollectorHeartbeat {
    private var bound = false
    private var last = -1L
    private var saved = -1L

    fun binding(enabled: Boolean, record: (String) -> Unit) {
        bound = enabled
        last = -1
        saved = -1
        record(if (enabled) "Bound" else "Unbound")
    }

    fun tick(elapsed: Long): Long {
        if (!bound) return -1
        val interval = if (last < 0) 0 else elapsed-last
        last = elapsed
        return interval
    }

    fun commit(elapsed: Long) { saved = if (bound && last >= 0 && elapsed >= last) elapsed else -1 }
    fun age(now: Long) = if (last < 0) -1L else now-last
    fun savedAge(now: Long) = if (saved < 0) -1L else now-saved
}
