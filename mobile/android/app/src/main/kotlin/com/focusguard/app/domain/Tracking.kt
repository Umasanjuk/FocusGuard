package com.focusguard.app.domain

import com.focusguard.app.domain.Policy.Stamp

data class Span(val start: Long, val end: Long) {
    fun gaps(covered: List<Span>): List<Span> = buildList {
        var next = start
        for (range in covered) {
            if (range.start >= end) break
            if (range.start > next) add(Span(next, range.start))
            next = maxOf(next, range.end)
        }
        if (next < end) add(Span(next, end))
    }
}

enum class Kind { RESUME, PAUSE, STOP, EXIT, INTERACTIVE, OFF, LOCK, UNLOCK, SHUTDOWN, BOOT }
data class Transition(val time: Long, val kind: Kind, val pkg: String = "", val component: String = "",
                      val instance: Int? = null, val synthetic: Boolean = false)
data class Session(val pkg: String, val start: Long)

object Tracking {
    const val HEARTBEAT = 5_000L
    const val RECONCILE = 30_000L
    const val VERIFY = 750L
    const val HISTORY = 48 * 3600_000L

    fun transient(pkg: String, keyboard: String) = pkg == keyboard ||
        pkg in setOf("com.vivo.gamecube", "com.vivo.upslide", "com.vivo.systemuiplugin",
            "com.android.systemui", "android",
            "com.android.permissioncontroller", "com.google.android.permissioncontroller")

    fun sameBoot(previous: Stamp, now: Stamp) =
        previous.boot >= 0 && previous.boot == now.boot && now.elapsed >= previous.elapsed

    fun replayStart(now: Stamp, previous: Stamp, reconciled: Long, liveStart: Long,
                    unresolved: Long, full: Boolean): Long {
        val floor = maxOf(now.wall - HISTORY, now.wall - now.elapsed)
        if (full || !sameBoot(previous, now) || reconciled > now.wall) return floor
        return maxOf(floor, minOf(reconciled - 60_000,
            liveStart.takeIf { it > 0 } ?: now.wall, unresolved.takeIf { it > 0 } ?: now.wall))
    }

    /** Only pre-creation time from this local day is eligible for import. */
    fun creditParts(span: Span, since: Long, midnight: Long, lowerBound: Long): List<Pair<Span,Boolean>> {
        val start = maxOf(span.start,minOf(since,midnight),lowerBound)
        if (start >= span.end) return emptyList()
        val cut = since.coerceIn(start,span.end)
        return buildList {
            if (start < cut) add(Span(start,cut) to true)
            if (cut < span.end) add(Span(cut,span.end) to false)
        }
    }

    fun live(previous: Stamp, now: Stamp, awake: Boolean, uptimeDelta: Long): Span? {
        val duration = now.elapsed - previous.elapsed
        if (!awake || duration <= 0 || previous.boot != now.boot ||
            duration - uptimeDelta > 250) return null
        return Span(previous.wall, previous.wall + duration)
    }
}

/** Replay activity lifecycles in event order. An unseen end is never a clock reading. */
class Timeline(private val charge: (String, Span) -> Unit) {
    // Public Android UsageEvents does not expose instanceId on current SDKs.
    // Count overlapping resumes per class and consume PAUSE/STOP pairs only once.
    private val components = mutableListOf<String>()
    private val paused = mutableListOf<String>()
    private var locked = false
    var observed = false
        private set
    private var enabled = true
    var open: Session? = null
        private set
    var lastExit: String? = null
        private set

    var lastExitAt = 0L
        private set

    private fun close(at: Long) {
        open?.let {
            if (at > it.start) charge(it.pkg, Span(it.start, at))
            lastExit = it.pkg
            lastExitAt = at
        }
        components.clear()
        paused.clear()
        observed = false
        open = null
    }

    fun accept(event: Transition) {
        val (time, kind, pkg) = event
        val component = event.instance?.let { "#$it" } ?: event.component
        when (kind) {
            Kind.OFF, Kind.LOCK, Kind.SHUTDOWN -> {
                close(time)
                if (kind != Kind.OFF) locked = true
                enabled = false
            }
            Kind.BOOT -> {
                close(time)
                locked = true
                enabled = false
            }
            Kind.UNLOCK -> { locked = false; enabled = true }
            Kind.INTERACTIVE -> if (!locked) enabled = true
            // Legacy v4 EXIT was a window hint. It can end a synthetic seed only.
            Kind.EXIT -> if (!observed) close(time)
            Kind.RESUME -> if (enabled) {
                if (open?.pkg != pkg) {
                    close(time)
                    open = Session(pkg, time)
                }
                if (!event.synthetic) observed = true
                if (component.isNotEmpty()) components.remove("")
                if (event.instance != null) components.remove(component)
                if (component.isNotEmpty() || components.isEmpty()) components.add(component)
            }
            Kind.PAUSE, Kind.STOP -> if (pkg == open?.pkg) {
                if (kind == Kind.STOP && paused.remove(component)) return
                if (component.isEmpty() || components == listOf("")) components.clear()
                else if (components.remove(component) && kind == Kind.PAUSE) paused.add(component)
                if (components.isEmpty()) close(time)
            }
        }
    }

    fun confirm(now: Stamp, awake: Boolean, confirmed: String?, previous: Stamp?) {
        val session = open ?: return
        if (!awake || confirmed != session.pkg || previous == null ||
            !Tracking.sameBoot(previous, now) || now.wall <= session.start) return
        charge(session.pkg, Span(session.start, now.wall))
    }
}

class RetryBudget {
    private var failures = 0
    fun success() { failures = 0 }
    fun schedule(post: (Long, () -> Unit) -> Unit, task: () -> Unit): Boolean {
        val delay = next() ?: return false
        post(delay, task)
        return true
    }

    fun next(): Long? = when (failures++) {
        0 -> 500L
        1 -> 1500L
        2 -> 4000L
        else -> null
    }
}
