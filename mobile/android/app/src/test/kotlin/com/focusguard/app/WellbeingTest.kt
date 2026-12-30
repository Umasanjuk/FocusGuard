package com.focusguard.app

import com.focusguard.app.domain.*
import com.focusguard.app.wellbeing.*
import java.time.*
import org.junit.Assert.*
import org.junit.Test

class WellbeingTimelineTest {
    private val start=Transition(0,Kind.RESUME,"app","A")
    private fun play(events:List<Transition>,hints:List<Observation> = emptyList())=
        WellbeingTimeline.replay(events,hints,0,60000,"","",true)

    @Test fun unlimitedWithoutTargets() {
        assertEquals(listOf(Slice("app",0,60000)),play(listOf(start)).ranges)
    }
    @Test fun provisionalBounceDoesNotOpen() {
        val rows=play(listOf(start),listOf(Observation(190,"app",true))).ranges
        assertFalse(WellbeingCoverage.confirmed(rows.first().end-rows.first().start))
        assertEquals(Slice("app",190,60000,"SHIELD"),rows.last())
    }
    @Test fun overlappingActivitiesAndStop() {
        val events=listOf(start,Transition(100,Kind.RESUME,"app","B"),
            Transition(200,Kind.PAUSE,"app","A"),Transition(300,Kind.STOP,"app","A"),
            Transition(50000,Kind.STOP,"app","B"))
        assertEquals(listOf(Slice("app",0,50000)),play(events).ranges)
    }
    @Test fun lockAndScreenOff() {
        for(kind in listOf(Kind.LOCK,Kind.OFF,Kind.SHUTDOWN,Kind.BOOT)){
            assertEquals(10000L,play(listOf(start,Transition(10000,kind))).ranges.single().end)
        }
    }
    @Test fun shieldMasksOnlyCoveredTime(){
        val result=play(listOf(start),listOf(Observation(30000,"app",true),Observation(55000,"",false)))
        assertEquals(35000L,result.ranges.filter { it.kind=="USAGE" }.sumOf { it.end-it.start })
        assertEquals(60000L,result.ranges.sumOf { it.end-it.start })
    }
    @Test fun orientationDoesNotReopen(){
        assertEquals(1,play(listOf(start,Transition(4000,Kind.PAUSE,"app","A"),
            start.copy(time=4200))).ranges.size)
    }
    @Test fun launcherDisplacesPriorApp(){
        val result=play(listOf(start, Transition(20000,Kind.RESUME,"home")))
        assertEquals(20000L,result.ranges.first().end)
    }
}
class WellbeingCoverageTest {
    @Test fun checkpointClipsPreviouslyPaidTime(){
        val result=WellbeingTimeline.replay(listOf(Transition(0,Kind.RESUME,"app")),emptyList(),
            240000,300000,"app","",true)
        assertEquals(listOf(Slice("app",240000,300000)),result.ranges)
    }
    @Test fun partialDayCoverageExcludesMergedMissingIntervals(){
        val day=Span(100,1100)
        val gaps=listOf(Span(650,1200),Span(0,200),Span(400,700))
        assertEquals(200L,WellbeingCoverage.covered(day,gaps))
    }
    @Test fun savedForegroundSurvivesMissingResume(){
        assertEquals("app",WellbeingTimeline.replay(emptyList(),emptyList(),1,20000,"app","",true).foreground)
        assertTrue(WellbeingTimeline.replay(emptyList(),emptyList(),1,20000,"app","",false).ranges.isEmpty())
    }
    @Test fun retainThreeWholeDatesEvenAtSpringForward(){
        val zone=ZoneId.of("America/New_York")
        val now=LocalDate.of(2026,3,9).atStartOfDay(zone).toInstant().toEpochMilli()
        assertTrue(now-WellbeingCoverage.cutoff(now,zone)>=72*3600000L)
    }
}
class WellbeingClassifierTest {
    @Test fun excludesDynamicAndOemWindows(){
        for(pkg in listOf("guard","home","keyboard","com.vivo.upslide","com.vivo.systemuiplugin",
            "com.android.systemui","com.android.permissioncontroller")) {
            assertTrue(WellbeingCoverage.excluded(pkg,"guard",setOf("home"),"keyboard",false))
        }
        assertTrue(WellbeingCoverage.excluded("oem.panel","guard",emptySet(),"",true))
        assertFalse(WellbeingCoverage.excluded("user.game","guard",emptySet(),"",false))
    }
    @Test fun labelFallback(){
        assertEquals("hidden.app",WellbeingCoverage.label("hidden.app"," "))
        assertEquals("hidden.app",WellbeingCoverage.label("hidden.app",null))
    }
}
class WellbeingAggregationTest {
    @Test fun repeatedAndSkippedHoursPreserveDuration(){
        val zone=ZoneId.of("America/New_York")
        for((date,hours) in listOf(LocalDate.of(2026,3,8) to 23, LocalDate.of(2026,11,1) to 25)){
            val start=date.atStartOfDay(zone).toInstant().toEpochMilli()
            val end=date.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
            val slices=WellbeingTimeline.split(Slice("game",start,end),zone)
            assertEquals(hours,slices.size)
            assertEquals(end-start,slices.sumOf { it.end-it.start })
            assertTrue(slices.zipWithNext().all { (a,b)->a.end==b.start })
        }
    }
    @Test fun midnightSplitAndOpenThreshold(){
        val parts=WellbeingTimeline.split(Slice("app",86399500,86400500),ZoneOffset.UTC)
        assertEquals(2,parts.size)
        assertFalse(WellbeingCoverage.confirmed(999))
        assertTrue(WellbeingCoverage.confirmed(parts.sumOf { it.end-it.start }))
    }
}
