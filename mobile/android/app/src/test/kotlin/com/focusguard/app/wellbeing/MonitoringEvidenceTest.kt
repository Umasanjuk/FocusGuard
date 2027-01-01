package com.focusguard.app.wellbeing

import com.focusguard.app.domain.Kind
import com.focusguard.app.domain.Transition
import org.junit.Assert.*
import org.junit.Test

class MonitoringEvidenceTest {
    private val evidence = MonitoringEvidence

    @Test fun unbindAndRebindInvalidateOldPulse() {
        val events = mutableListOf<String>()
        val heart = CollectorHeartbeat()
        heart.binding(true,events::add)
        heart.tick(100)
        heart.commit(101)
        assertEquals(2L,heart.age(102))
        heart.binding(false,events::add)
        assertEquals(-1L,heart.tick(103))
        heart.binding(true,events::add)
        assertEquals(listOf("Bound","Unbound","Bound"),events)
        assertEquals(-1L,heart.age(104))
        heart.tick(105)
        heart.commit(101)
        assertEquals(-1L,heart.savedAge(106))
        heart.commit(107)
        assertEquals(1L,heart.savedAge(108))
    }

    @Test fun staleOrMissingChannelsCannotShowActive() {
        assertEquals("Active",evidence.live(true,true,true,true,500,400))
        assertNotEquals("Active",evidence.live(true,true,true,true,61000,0))
        assertNotEquals("Active",evidence.live(true,true,true,true,0,61000))
        assertNotEquals("Active",evidence.live(true,false,true,true,0,0))
        assertNotEquals("Active",evidence.live(true,true,true,false,0,0))
    }

    @Test fun repeatedQuarterHourRequiresEvidence() {
        assertTrue(evidence.periodicGap("SERVICE_GAP",900000,true,false))
        assertFalse(evidence.periodicGap("SERVICE_GAP",900000,true,true))
        assertFalse(evidence.periodicGap("SERVICE_GAP",900000,false,false))
        assertFalse(evidence.periodicGap("USAGE_REVOKED",900000,true,false))
        val two = listOf(900000L,1800000L)
        assertTrue(evidence.suggestGuide(true,two,1800010))
        assertFalse(evidence.suggestGuide(false,two,1800010))
        assertFalse(evidence.suggestGuide(true,two,8000000))
        assertFalse(evidence.suggestGuide(true,listOf(1,1),2))
    }

    @Test fun overnightNeedsAnOffBoundaryWithoutAWakeOrForegroundEvent() {
        val events = listOf(Transition(100,Kind.OFF),Transition(110,Kind.LOCK))
        assertTrue(evidence.screenOff(events,120,false))
        assertFalse(evidence.screenOff(emptyList(),120,false))
        assertFalse(evidence.screenOff(events,120,true))
        for (kind in listOf(Kind.INTERACTIVE,Kind.UNLOCK,Kind.RESUME,Kind.BOOT)) {
            assertFalse(evidence.screenOff(events + Transition(200,kind),120,false))
        }
    }

    @Test fun gapAttributionUsesObservedExitAndWorkerSeparately() {
        fun reason(exit:String?=null,bound:Boolean=true,cold:Boolean=false) =
            evidence.interruption("SERVICE_GAP",true,bound,cold,exit,true,false)
        assertTrue(reason("LOW_MEMORY").contains("memory pressure"))
        assertTrue(reason(cold=true).contains("cause unknown"))
        assertTrue(reason(bound=false).contains("disconnected"))
        assertTrue(reason().contains("delayed"))
        assertTrue(reason().contains("background check"))
        assertTrue(evidence.interruption("USAGE_REVOKED",true,false,true,null,false,false).contains("Usage access"))
    }
}
