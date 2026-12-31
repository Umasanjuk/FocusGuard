package com.focusguard.app

import com.focusguard.app.domain.*
import com.focusguard.app.wellbeing.*
import org.junit.Assert.assertEquals
import org.junit.Test

class ReplayParityTest {
    private fun app(at:Long, kind:Kind) = Transition(at,kind,"linkedin","Feed")
    private fun checkBoth(events:List<Transition>, expected:Long) {
        val spans = mutableListOf<Span>()
        val timeline = Timeline { _, span -> spans.add(span) }
        UsageReplay.apply(events.sortedBy { it.time },timeline)
        val report = WellbeingTimeline.replay(events,emptyList(),0,20000,"","",true)
        assertEquals("wellbeing",expected,report.ranges.sumOf { it.end-it.start })
        assertEquals("limits",expected,spans.sumOf { it.end-it.start })
    }

    @Test fun recreatedWithLateStop() = checkBoth(listOf(app(0,Kind.RESUME),app(1000,Kind.PAUSE),
        app(1030,Kind.RESUME),app(1100,Kind.STOP),app(10000,Kind.PAUSE)),9970)
    @Test fun vivoUnlock() = checkBoth(listOf(Transition(0,Kind.LOCK),app(100,Kind.RESUME),
        Transition(300,Kind.UNLOCK),app(10000,Kind.PAUSE)),9700)
    @Test fun stopWithoutLaterPauseStillCloses() = checkBoth(listOf(app(0,Kind.RESUME),app(1000,Kind.PAUSE),
        app(1030,Kind.RESUME),app(1100,Kind.STOP)),1070)
    @Test fun realStop() = checkBoth(listOf(app(0,Kind.RESUME),app(1000,Kind.STOP)),1000)
    @Test fun staleLockedResume() = checkBoth(listOf(Transition(0,Kind.LOCK),app(100,Kind.RESUME),
        Transition(4000,Kind.UNLOCK),app(10000,Kind.PAUSE)),0)
}
