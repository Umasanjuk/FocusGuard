package com.focusguard.app.domain

/** Main-thread handoff. Keep the current evaluation valid until its UI result is posted. */
class WindowSequence {
    enum class Action { START, VERIFY, RECHECK, IGNORE }
    data class Decision(val action: Action, val pkg: String)

    private val waiting = ArrayDeque<String>()
    private var evaluating = false
    private var latest = -1L
    @Volatile var revision = 0L
        private set

    fun offer(pkg: String, uptime: Long, transient: Boolean, active: String,
              canVerify: Boolean): Decision {
        if (uptime < latest) return Decision(Action.IGNORE, pkg)
        latest = uptime
        if (transient) return Decision(Action.VERIFY, pkg)
        revision++
        if (evaluating) {
            // Collapse consecutive duplicates only. A → B → A must retain both handoffs.
            if (waiting.lastOrNull() != pkg) waiting.addLast(pkg)
            return Decision(Action.IGNORE, pkg)
        }
        return decide(pkg, active, canVerify)
    }

    private fun decide(pkg: String, active: String, canVerify: Boolean): Decision {
        val action = when {
            pkg == active -> Action.RECHECK
            active.isNotEmpty() && canVerify -> Action.VERIFY
            else -> Action.START
        }
        return Decision(action, pkg)
    }

    fun begin() { evaluating = true }

    fun complete(active: String, canVerify: Boolean): List<Decision> {
        evaluating = false
        return buildList {
            while (waiting.isNotEmpty()) {
                val next = decide(waiting.removeFirst(), active, canVerify)
                add(next)
                if (next.action == Action.START) break
            }
        }
    }

    fun reset(uptime: Long) {
        revision++
        waiting.clear()
        evaluating = false
        latest = maxOf(latest, uptime)
    }
}
