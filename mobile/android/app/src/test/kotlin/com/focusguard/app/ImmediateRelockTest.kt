package com.focusguard.app

import com.focusguard.app.domain.Policy
import com.focusguard.app.domain.Tracking
import com.focusguard.app.domain.WindowSequence
import com.focusguard.app.domain.WindowSequence.Action
import org.junit.Assert.*
import org.junit.Test

class ImmediateRelockTest {
    private val chrome = "com.android.chrome"
    private val queue = WindowSequence()

    @Test fun vivoBurstBeforeWorkerCompletionKeepsFirstLockDecision() {
        // Relative uptime from 16:43:18.283. First Chrome window arrived at 16:43:19.922.
        val trace = listOf(
            1639L to chrome,
            1657L to "com.vivo.upslide",
            1981L to chrome,
            2109L to "com.vivo.systemuiplugin"
        )
        var generation = 0
        var pending = ""
        var verifyAt = Long.MAX_VALUE
        for ((time,pkg) in trace) {
            val decision = queue.offer(pkg,time,Tracking.transient(pkg,"ime"),"",true)
            when (decision.action) {
                Action.START -> {
                    generation++
                    pending = pkg
                    queue.begin()
                }
                Action.VERIFY -> verifyAt = minOf(verifyAt,time+Tracking.VERIFY)
                Action.IGNORE -> Unit
                Action.RECHECK -> fail("Worker has not finished yet")
            }
        }
        assertEquals(1,generation)
        assertEquals(chrome,pending)
        val verdict = Policy.decide(24,true,false,60,60000,0,0,null,Policy.Stamp(2109,2109,57))
        assertEquals(Policy.Gate.CHALLENGE,verdict.gate)
        assertEquals(listOf(WindowSequence.Decision(Action.RECHECK,chrome)),queue.complete(chrome,true))
        assertTrue(verifyAt - trace.first().first <= 1000)
        assertTrue(verifyAt < 24130L) // Previous relock at 16:43:42.413
    }

    @Test fun unknownControlPaneBeforeWorkerAndStaleEventsCannotReplaceApp() {
        assertEquals(Action.START,queue.offer(chrome,100,false,"",true).action)
        queue.begin()
        assertEquals(Action.VERIFY,queue.offer("vendor.gestures",101,true,"",true).action)
        assertEquals(Action.IGNORE,queue.offer("vendor.controlcenter",119,false,"",true).action)
        assertEquals(Action.IGNORE,queue.offer("launcher",105,false,"",true).action)
        assertEquals(listOf(WindowSequence.Decision(Action.VERIFY,"vendor.controlcenter")),
            queue.complete(chrome,true))
        assertEquals(Action.RECHECK,queue.offer(chrome,130,false,chrome,true).action)
        assertEquals(Action.VERIFY,queue.offer("launcher",140,false,chrome,true).action)
    }

    @Test fun reappearanceSupersedesOlderExitEvidenceEvenAtEqualEventTime() {
        queue.offer("launcher",200,false,chrome,true)
        val queried = queue.revision
        queue.offer("android",200,true,chrome,true)
        assertEquals(queried,queue.revision)
        assertEquals(Action.RECHECK,queue.offer(chrome,200,false,chrome,true).action)
        assertNotEquals(queried,queue.revision)
    }

    @Test fun untrackedLauncherDoesNotSwallowQueuedLaunchAndScreenOffDropsOldWork() {
        assertEquals(Action.START,queue.offer("launcher",0,false,"",true).action)
        queue.begin()
        queue.offer(chrome,10,false,"",true)
        assertEquals(listOf(WindowSequence.Decision(Action.START,chrome)),queue.complete("",true))
        queue.begin()
        queue.offer("other",12,false,"",true)
        queue.reset(20)
        assertTrue(queue.complete("",true).isEmpty())
        assertEquals(Action.IGNORE,queue.offer(chrome,15,false,"",true).action)
        assertEquals(Action.START,queue.offer(chrome,30,false,"",true).action)
    }
}
