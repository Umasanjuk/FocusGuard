package com.focusguard.app

import com.focusguard.app.domain.*
import com.focusguard.app.domain.Policy.Stamp
import java.time.*
import org.junit.Assert.*
import org.junit.Test

class TrackingTest {
    private val charges = mutableListOf<Span>()
    private val timeline = Timeline { pkg, span -> if (pkg == "game") charges.add(span) }
    private fun event(time: Long, kind: Kind, component: String = "A") =
        timeline.accept(Transition(time, kind, "game", component))

    @Test fun overlaysDoNotTerminateGame() {
        event(0, Kind.RESUME)
        for (pkg in listOf("com.vivo.gamecube","com.android.systemui",
            "com.android.permissioncontroller","test.keyboard")) {
            assertTrue(Tracking.transient(pkg,"test.keyboard"))
            if (!Tracking.transient(pkg,"test.keyboard")) timeline.accept(Transition(35000,Kind.RESUME,pkg))
        }
        assertFalse(Tracking.transient("other.game","test.keyboard"))
        event(300000, Kind.PAUSE)
        assertEquals(listOf(Span(0,300000)), charges)
    }

    @Test fun overlappingActivitiesAndStopWithoutPause() {
        event(0,Kind.RESUME)
        event(10,Kind.RESUME,"B")
        event(11,Kind.PAUSE)
        event(12,Kind.STOP)
        assertTrue(charges.isEmpty())
        event(5000,Kind.STOP,"B")
        assertEquals(listOf(Span(0,5000)), charges)
        assertNull(timeline.open)
    }

    @Test fun unclosedResumeSurvivesCheckpoints() {
        event(0,Kind.RESUME)
        val start = Stamp(0,0,4)
        timeline.confirm(Stamp(35000,35000,4),true,null,start)
        assertTrue(charges.isEmpty())
        assertEquals(Session("game",0),timeline.open)
        timeline.confirm(Stamp(240000,240000,4),true,"game",start)
        event(300000,Kind.STOP)
        assertEquals(listOf(Span(0,240000),Span(0,300000)),charges)
        assertEquals(listOf(Span(240000,300000)),charges.last().gaps(charges.take(1)))
    }

    @Test fun coveredHeartbeatAndShieldAreNeverReplayed() {
        val live = Span(0,240000)
        val recovered = Span(0,300000)
        val extra = recovered.gaps(listOf(live)).sumOf { it.end-it.start }
        assertEquals(300000L,live.end+extra)
        assertEquals(listOf(Span(260000,300000)),recovered.gaps(listOf(live,Span(240000,260000))))
        assertTrue(recovered.gaps(listOf(recovered)).isEmpty())
    }

    @Test fun screenOffKeyguardAndShutdownCloseSessions() {
        for (kind in listOf(Kind.OFF,Kind.LOCK,Kind.SHUTDOWN)) {
            event(0,Kind.UNLOCK)
            event(1,Kind.RESUME)
            event(100,kind)
            event(120,Kind.RESUME)
            event(800,Kind.STOP)
            assertNull(timeline.open)
        }
        assertEquals(List(3){ Span(1,100) },charges)
    }

    @Test fun rebootAndSleepRejectOpenTime() {
        event(0, Kind.RESUME)
        val before = Stamp(0,0,2)
        val after = Stamp(300000,1000,3)
        timeline.confirm(after,true,"game",before)
        timeline.confirm(before.copy(wall=5000,elapsed=5000),false,"game",before)
        assertTrue(charges.isEmpty())
        assertNull(Tracking.live(before,after,true,1000))
        assertNull(Tracking.live(before,Stamp(5000,5000,2),true,200))
        event(600000,Kind.BOOT)
        assertNull(timeline.open)
    }

    @Test fun elapsedHeartbeatSplitsMidnight() {
        val start = Instant.parse("2026-12-31T23:59:58Z").toEpochMilli()
        val span = Tracking.live(Stamp(start,10,7),Stamp(start+5000,5010,7),true,5000)!!
        val parts = mutableListOf<Long>()
        Policy.split(span.start,span.end, ZoneOffset.UTC) { _,a,b -> parts.add(b-a) }
        assertEquals(listOf(2000L,3000L),parts)
    }

    @Test fun replayIncludesUnresolvedStartAndNeverCrossesBoot() {
        val now = Stamp(600000,500000,3)
        val prior = Stamp(550000,450000,3)
        assertEquals(120000L,Tracking.replayStart(now,prior,550000,0,120000,false))
        assertEquals(100000L,Tracking.replayStart(now,prior.copy(boot=2),550000,0,40000,false))
        assertEquals(490000L,Tracking.replayStart(now,prior,550000,0,0,false))
    }

    @Test fun transientSqliteFailureRetriesWithOriginalBaseline() {
        val retry = RetryBudget()
        val stamp = Stamp(0,0,4)
        var writes = 0
        var paid: Span? = null
        val scheduled = mutableListOf<Pair<Long, () -> Unit>>()
        fun commit() {
            try {
                writes++
                if (writes == 1) throw java.sql.SQLException("SQLite busy")
                paid = Tracking.live(stamp,Stamp(5500,5500,4),true,5500)
                retry.success()
            } catch (_: java.sql.SQLException) {
                retry.schedule({ delay, task -> scheduled.add(delay to task) }, ::commit)
            }
        }
        commit()
        assertNull(paid)
        assertEquals(500L,scheduled.single().first)
        scheduled.single().second()
        assertEquals(Span(0,5500),paid)
        assertEquals(2,writes)
        assertEquals(listOf(500L,1500L,4000L,null),List(4){ retry.next() })
    }
}
