package com.focusguard.app.study

import com.focusguard.app.domain.Policy.Stamp
import kotlin.math.abs

data class StudyPhase(
    val id: String, val subject: String, val allowed: Set<String>, val strikes: Int,
    val focus: Boolean, val elapsed: Long, val committed: Long, val total: Long,
    val remaining: Long, val untilBoundary: Long
)

data class StudyAnchor(
    val id: String, val subject: String, val allowed: Set<String>, val strikes: Int,
    val focusMs: Long, val restMs: Long, val cycles: Int, val last: Stamp, val elapsed: Long
) {
    // Same monotonic and clock-integrity checks as StudySession.advance.
    fun phase(now: Stamp): StudyPhase? {
        val delta = now.elapsed - last.elapsed
        if (last.boot < 0 || now.boot != last.boot || delta < 0 ||
            abs(now.wall - last.wall - delta) > 5000) return null
        val period = focusMs + restMs
        val duration = cycles * period - restMs
        val measured = elapsed + delta
        if (measured >= duration) return null
        val offset = measured % period
        val focus = offset < focusMs
        return StudyPhase(id, subject, allowed, strikes, focus, measured,
            measured / period * focusMs + minOf(offset, focusMs), focusMs * cycles,
            duration - measured, (if (focus) focusMs else period) - offset)
    }
}

class StudyEntry {
    private var last: Pair<String, String>? = null
    fun observe(session: String?, blockedPackage: String?, strike: () -> Unit) {
        val next = if (session != null && blockedPackage != null) session to blockedPackage else null
        if (next != null && last != next) strike()
        last = next
    }
}

enum class ZenSupport {
    MANUAL, STARRED, PRIORITY_CHATS, BUILDER;
    companion object {
        fun forSdk(api: Int) = when {
            api >= 35 -> BUILDER
            api >= 30 -> PRIORITY_CHATS
            api == 29 -> STARRED
            else -> MANUAL
        }
    }
}
