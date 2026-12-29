package com.focusguard.app.domain

import java.time.*

/** Pure rules. Durations use elapsed time, calendar rules use local civil time. */
object Policy {
    data class Candidate(val id: String, val source: String, val owner: String?,
                         val document: String?, val level: Int, val shown: Int)

    fun selectQuestion(user: String, count: Int, pool: List<Candidate>): String? =
        pool.filter {
            it.level == difficulty(count) && when (it.source) {
                "BUILTIN" -> it.owner == null && it.document == null
                "AI_STUDY_NOTE" -> it.owner == user && !it.document.isNullOrBlank()
                else -> false
            }
        }.shuffled().minByOrNull { it.shown }?.id

    const val LIVES = 3
    const val COOLDOWN = 30_000L

    fun quiz(age: Int): Boolean {
        require(age in 5..120)
        return age < 30
    }

    fun difficulty(extensions: Int): Int {
        require(extensions >= 0)
        return 1 + minOf(2, extensions)
    }

    fun contains(days: Collection<Int>, start: Int, end: Int, now: LocalDateTime): Boolean {
        require(start in 0..1439 && end in 0..1439 && start != end)
        val minute = now.hour * 60 + now.minute
        val today = now.dayOfWeek.value
        if (start < end) return today in days && minute in start until end
        return (today in days && minute >= start) ||
            (now.minusDays(1).dayOfWeek.value in days && minute < end)
    }

    data class Stamp(val wall: Long, val elapsed: Long, val boot: Long) {
        fun since(previous: Stamp) =
            if (boot == previous.boot) elapsed - previous.elapsed else wall - previous.wall
    }

    enum class Gate {
        OPEN,
        STUDY,
        CALM,
        CHALLENGE,
        WAIT,
        EXHAUSTED,
    }

    data class Verdict(val gate: Gate, val lives: Int, val waitMs: Long, val remainingMs: Long)

    fun decide(
        age: Int,
        enabled: Boolean,
        scheduled: Boolean,
        budgetSeconds: Int,
        usedMs: Long,
        extraSeconds: Long,
        mistakes: Int,
        lastError: Stamp?,
        now: Stamp,
    ): Verdict {
        val lives = (LIVES - mistakes).coerceIn(0, LIVES)
        val remaining = ((budgetSeconds + extraSeconds) * 1000L - usedMs).coerceAtLeast(0)
        val wait =
            lastError?.let {
                val delta = now.since(it)
                // After a reboot with a rolled-back wall clock, never impose an infinite wait.
                val time = if (delta < 0 && now.boot != it.boot) now.elapsed else delta
                (COOLDOWN - time).coerceIn(0, COOLDOWN)
            } ?: 0L
        val gate =
            when {
                scheduled -> Gate.STUDY
                !enabled -> Gate.OPEN
                quiz(age) && lives == 0 -> Gate.EXHAUSTED
                remaining > 0 -> Gate.OPEN
                !quiz(age) -> Gate.CALM
                wait > 0 -> Gate.WAIT
                else -> Gate.CHALLENGE
            }
        return Verdict(gate, lives, wait, remaining)
    }

    /** Partition half-open intervals at calendar midnight, including 23/25 hour days. */
    fun split(start: Long, end: Long, zone: ZoneId, emit: (LocalDate, Long, Long) -> Unit) {
        var cursor = start
        while (cursor < end) {
            val date = Instant.ofEpochMilli(cursor).atZone(zone).toLocalDate()
            val stop = minOf(end, date.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli())
            emit(date, cursor, stop)
            cursor = stop
        }
    }
}
