package com.focusguard.app

import com.focusguard.app.domain.Policy
import com.focusguard.app.domain.Policy.Gate
import com.focusguard.app.domain.Policy.Stamp
import java.time.*
import org.junit.Assert.*
import org.junit.Test

class PolicyTest {
    @Test fun privateQuestionsRespectOwnerLevelAndRotation() {
        val builtin = Policy.Candidate("base", "BUILTIN", null, null, 1, 2)
        val own = Policy.Candidate("private", "AI_STUDY_NOTE", "me", "doc", 1, 1)
        val pool = listOf(builtin, own, own.copy(owner = "other", shown = 0),
            own.copy(document = null, shown = 0), own.copy(level = 3, id = "advanced"))
        assertEquals("private", Policy.selectQuestion("me", 0, pool))
        assertEquals("base", Policy.selectQuestion("third", 0, pool))
        assertNull(Policy.selectQuestion("me", 1, pool))
        assertEquals("advanced", Policy.selectQuestion("me", 4, pool))
    }

    private fun evaluate(
        age: Int = 29,
        spent: Long = 60000,
        mistakes: Int = 0,
        extra: Long = 0,
        study: Boolean = false,
        enabled: Boolean = true,
        last: Stamp? = null,
        clock: Stamp = Stamp(100000, 60000, 1),
    ) = Policy.decide(age, enabled, study, 60, spent, extra, mistakes, last, clock)

    @Test
    fun routing() {
        assertTrue(Policy.quiz(29))
        assertFalse(Policy.quiz(30))
        assertEquals(Gate.CALM, evaluate(age = 30).gate)
        assertThrows(IllegalArgumentException::class.java) { Policy.quiz(0) }
    }

    @Test
    fun exactBoundary() {
        assertEquals(Gate.OPEN, evaluate(spent = 59999).gate)
        assertEquals(Gate.CHALLENGE, evaluate().gate)
        assertEquals(Gate.CHALLENGE, evaluate(spent = 60001).gate)
    }

    @Test
    fun awards() {
        assertEquals(listOf(1, 2, 3, 3), (0..3).map(Policy::difficulty))
        assertEquals(300000L, evaluate(extra = 300).remainingMs)
        assertEquals(2, evaluate(extra = 300, mistakes = 1).lives)
        assertEquals(Gate.CHALLENGE, evaluate(extra = 300, spent = 360000).gate)
    }

    @Test
    fun independentBudgets() {
        assertEquals(Gate.EXHAUSTED, evaluate(mistakes = 3).gate)
        assertEquals(3, evaluate().lives)
        assertEquals(Gate.OPEN, evaluate(enabled = false).gate)
    }

    @Test
    fun cooldownAcrossRestart() {
        assertEquals(1L, evaluate(last = Stamp(0, 30001, 1)).waitMs)
        assertEquals(Gate.CHALLENGE, evaluate(last = Stamp(0, 30000, 1)).gate)
        assertEquals(Gate.WAIT, evaluate(last = Stamp(92000, 1000, 0)).gate)
        assertEquals(22000L, evaluate(last = Stamp(92000, 1000, 0)).waitMs)
    }

    @Test
    fun overnight() {
        val mon = LocalDateTime.of(2026, 12, 28, 22, 0)
        fun active(t: LocalDateTime) = Policy.contains(listOf(1), 1320, 360, t)
        assertFalse(active(mon.minusMinutes(1)))
        assertTrue(active(mon))
        assertTrue(active(mon.plusHours(7)))
        assertFalse(active(mon.plusHours(8)))
        assertEquals(Gate.STUDY, evaluate(extra = 600, study = true).gate)
        assertEquals(Gate.STUDY, evaluate(enabled = false, study = true).gate)
    }

    @Test
    fun midnightAndDaylightSaving() {
        val zone = ZoneId.of("America/New_York")
        val start = LocalDate.of(2026, 3, 8).atStartOfDay(zone).toInstant().toEpochMilli()
        val durations = mutableListOf<Long>()
        Policy.split(start - 5, start + 23 * 3600000 + 10, zone) { _, a, b -> durations.add(b - a) }
        assertEquals(listOf(5L, 23 * 3600000L, 10L), durations)
    }

    @Test
    fun delayedDayChange() {
        val zone = ZoneId.of("Asia/Kolkata")
        val midnight = LocalDate.of(2027, 1, 1).atStartOfDay(zone).toInstant().toEpochMilli()
        val dates = mutableListOf<String>()
        Policy.split(midnight - 200, midnight + 250, zone) { date, a, b -> dates.add("$date/${b-a}") }
        assertEquals(listOf("2026-12-31/200", "2027-01-01/250"), dates)
        assertEquals(Gate.EXHAUSTED, evaluate(mistakes = 3, last = Stamp(0, 59999, 1)).gate)
        assertEquals(Gate.OPEN, evaluate(spent = 0).gate)
        assertEquals(Gate.CHALLENGE, evaluate(extra = 600, spent = 660000).gate)
    }
}
