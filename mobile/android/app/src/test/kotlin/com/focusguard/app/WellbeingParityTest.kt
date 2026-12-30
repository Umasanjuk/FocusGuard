package com.focusguard.app
import com.focusguard.app.wellbeing.*
import com.focusguard.app.domain.*
import org.junit.Assert.*
import org.junit.Test
import java.time.*

class WellbeingParityTest {
    @Test fun preinstalledAndHiddenAppsCount() {
        for(pkg in listOf("com.android.chrome","com.google.android.youtube","com.android.incallui",
            "com.android.settings","com.android.camera","com.android.vending","hidden.app")) {
            assertNull(WellbeingCoverage.surface(pkg,"guard",setOf("home"),"ime"))
            assertEquals(pkg,WellbeingCoverage.label(pkg,null))
        }
    }
    @Test fun vivoUnlockRace() {
        val events=listOf(Transition(0,Kind.LOCK),Transition(100,Kind.RESUME,"video"),
            Transition(250,Kind.UNLOCK),Transition(260,Kind.INTERACTIVE),Transition(731250,Kind.OFF))
        assertEquals(listOf(Slice("video",250,731250)),WellbeingTimeline.replay(events,emptyList(),0,740000,"","",false).ranges)
    }
    @Test fun staleShieldClearsAndLateReplayCannotDoubleBill(){
        val play=WellbeingTimeline.replay(listOf(Transition(4000,Kind.OFF)),emptyList(),0,5000,"video","video",false)
        assertEquals("",play.shield)
        assertEquals(4000L,play.ranges.single().end)
        assertEquals(listOf(Span(4000,5000)),Span(0,5000).gaps(listOf(Span(0,4000))))
    }
    @Test fun reminderGates(){
        assertTrue(ReminderPolicy.quiet(30,1260,480))
        assertFalse(ReminderPolicy.quiet(480,1260,480))
        assertTrue(ReminderPolicy.allowed(true,true,false,false,1,2))
        assertFalse(ReminderPolicy.allowed(true,true,true,false,1,2))
        assertFalse(ReminderPolicy.allowed(true,false,false,false,0,2))
        assertFalse(ReminderPolicy.allowed(true,true,false,false,2,3))
    }
    @Test fun kolkataCarryIn(){
        val z=ZoneId.of("Asia/Kolkata")
        val m=Instant.parse("2026-12-29T18:30:00Z").toEpochMilli()
        val spans=WellbeingTimeline.replay(listOf(Transition(m-12000,Kind.RESUME,"video"),
            Transition(m+2330815,Kind.PAUSE,"video")),emptyList(),m,m+3000000,"","",false).ranges
        assertEquals(m,WellbeingTimeline.split(spans.single(),z).single().start)
    }
}
