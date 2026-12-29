package com.focusguard.app

import com.focusguard.app.domain.*
import com.focusguard.app.domain.Policy.Stamp
import com.focusguard.app.services.TrackingInvalidationBus
import org.junit.Assert.*
import org.junit.Test

class HardeningTest {
    private val brave = "com.brave.browser"
    private val chrome = "org.chromium.chrome.browser.ChromeTabbedActivity"

    @Test fun vivoExitHintsCannotCutContinuousBraveVideo() {
        val spans = mutableListOf<Span>()
        val timeline = Timeline { _, span -> spans.add(span) }
        val start = 1798530840000L // 13:24:00 IST
        timeline.accept(Transition(start,Kind.RESUME,brave,chrome))
        timeline.accept(Transition(start+2707,Kind.EXIT))
        timeline.accept(Transition(start+60068,Kind.EXIT))
        timeline.accept(Transition(start+190000,Kind.PAUSE,brave,chrome))
        timeline.accept(Transition(start+191000,Kind.STOP,brave,chrome))
        assertEquals(listOf(Span(start,start+190000)),spans)
        val coverage = listOf(Span(start+150,start+2707),Span(start+3408,start+60015),
            Span(start+60016,start+60068))
        assertEquals(130784L,spans.single().gaps(coverage).sumOf { it.end-it.start })
    }

    @Test fun chromeInstancesBalanceBothWithAndWithoutIds() {
        for (ids in listOf(true,false)) {
            val paid = mutableListOf<Span>()
            val t = Timeline { _, span -> paid.add(span) }
            fun event(ms: Long,k: Kind,id: Int) =
                t.accept(Transition(ms,k,brave,chrome,if (ids) id else null))
            event(0,Kind.RESUME,1)
            event(3000,Kind.RESUME,2)
            event(3050,Kind.PAUSE,1)
            event(3100,Kind.STOP,1)
            assertTrue(paid.isEmpty())
            event(60000,Kind.STOP,2)
            assertEquals(listOf(Span(0,60000)),paid)
        }
    }

    @Test fun realCompetitorAndLockOverrideLocalHints() {
        val paid = mutableListOf<Span>()
        val t = Timeline { p,s -> if (p==brave) paid.add(s) }
        t.accept(Transition(0,Kind.RESUME,brave))
        t.accept(Transition(100,Kind.EXIT))
        t.accept(Transition(600,Kind.RESUME,"launcher"))
        t.accept(Transition(700,Kind.LOCK))
        t.accept(Transition(800,Kind.INTERACTIVE))
        t.accept(Transition(900,Kind.RESUME,brave))
        assertNull(t.open)
        assertEquals(listOf(Span(0,600)),paid)
    }

    @Test fun delayedHeartbeatReplaysWithoutDuplicatingBaseline() {
        val prior = Stamp(0,0,57)
        val now = Stamp(190000,190000,57)
        assertEquals(Span(0,190000),Tracking.live(prior,now,true,190000))
        assertNull(Tracking.live(prior,now,true,1000))
        val paid = mutableListOf<Span>()
        val timeline = Timeline { _,span -> paid.add(span) }
        timeline.accept(Transition(0,Kind.RESUME,brave))
        timeline.confirm(now,true,timeline.open?.pkg,prior)
        val baseline = Span(0,60000)
        assertEquals(listOf(Span(60000,190000)),paid.single().gaps(listOf(baseline)))
        assertTrue(baseline.gaps(paid).isEmpty())
    }

    @Test fun midnightImportSplitsAtCreationAndDeduplicates() {
        val parts = Tracking.creditParts(Span(0,220000),150000,10000,0)
        assertEquals(listOf(Span(10000,150000) to true,Span(150000,220000) to false),parts)
        val covered = listOf(Span(10000,60000),Span(150000,220000))
        assertEquals(listOf(Span(60000,150000)),parts.flatMap { it.first.gaps(covered) })
        assertTrue(Tracking.creditParts(Span(0,9000),150000,10000,0).isEmpty())
    }

    @Test fun stricterRuleInvalidatesLiveConsumerImmediately() {
        val bus = TrackingInvalidationBus()
        var gate = Policy.Gate.OPEN
        bus.listener = { gate = Policy.decide(24,true,false,60,120000,0,0,null,Stamp(0,0,0)).gate }
        bus.changed()
        assertEquals(Policy.Gate.CHALLENGE,gate)
    }

    @Test fun attachedWindowRequiredForLockSuccess() {
        assertEquals("Window detached",ProtectionHealth.overlayError(true,false,null))
        assertEquals("BadToken",ProtectionHealth.overlayError(true,false,"BadToken"))
        assertNull(ProtectionHealth.overlayError(true,true,null))
    }

    @Test fun enabledBoundAndFreshAreAllRequired() {
        assertTrue(ProtectionHealth.fresh(true,true,14999,true))
        assertFalse(ProtectionHealth.fresh(true,true,15001,true))
        assertFalse(ProtectionHealth.fresh(true,true,90001,false))
        assertFalse(ProtectionHealth.fresh(true,false,0,false))
        assertFalse(ProtectionHealth.fresh(false,true,0,true))
        assertFalse(ProtectionHealth.fresh(true,true,-1,false))
    }
}
