package com.focusguard.app

import com.focusguard.app.domain.Policy.Gate
import com.focusguard.app.domain.Policy.Stamp
import com.focusguard.app.domain.Policy.Verdict
import com.focusguard.app.enforcement.EnforcementPlanner
import com.focusguard.app.enforcement.ProtectedPackageRegistry
import com.focusguard.app.study.*
import org.junit.Assert.*
import org.junit.Test

class StudyPolicyTest {
    private val registry = ProtectedPackageRegistry(setOf("home","ime","oem.dialer"))
    private fun at(ms:Long) = Stamp(1000000+ms,ms,7)
    private val anchor = StudyAnchor("id","Physics",setOf("notes"),0,300000,60000,2,at(0),0)
    private fun blocked(pkg:String,ms:Long=1) = EnforcementPlanner.studyBlocks(pkg,anchor.phase(at(ms)),registry)

    @Test fun noDailyLimitRequiredAndOnlyFocusPhasesBlock() {
        assertTrue(blocked("unlimited.browser"))
        assertFalse(blocked("unlimited.browser",300000))
        assertTrue(blocked("unlimited.browser",360000))
        assertFalse(blocked("unlimited.browser",660000))
        assertEquals(300000L,anchor.phase(at(331000))!!.committed)
    }

    @Test fun allowlistDoesNotOverrideScheduledOrHardLock() {
        assertFalse(blocked("notes"))
        for (gate in listOf(Gate.EXHAUSTED, Gate.STUDY)) {
            assertEquals(gate,EnforcementPlanner.plan("notes",registry) { Verdict(gate,0,0,0) }.gate)
        }
    }

    @Test fun emergencyToolsLauncherAndTransientWindowsRemainAvailable() {
        for (pkg in listOf("home","ime","oem.dialer","com.focusguard.app","com.android.settings",
            "com.android.emergency","com.google.android.dialer","com.android.incallui",
            "com.android.systemui","com.vivo.upslide","com.vivo.systemuiplugin")) assertFalse(pkg,blocked(pkg))
    }

    @Test fun oneStrikePerEntryNotHeartbeatOrWindow() {
        val entry = StudyEntry()
        var count = 0
        repeat(20) { entry.observe("id","browser") { count++ } }
        assertEquals(1,count)
        entry.observe(null,null) { fail() }
        entry.observe("id","browser") { count++ }
        entry.observe("id","game") { count++ }
        entry.observe("new","game") { count++ }
        assertEquals(4,count)
    }

    @Test fun failedStrikeCommitDoesNotSuppressRetry() {
        val entry = StudyEntry()
        runCatching { entry.observe("id","browser") { error("busy") } }
        var saved = false
        entry.observe("id","browser") { saved = true }
        assertTrue(saved)
    }

    @Test fun clockTamperAndRebootReleaseBlocking() {
        assertNull(anchor.phase(at(500).copy(boot=8)))
        assertNull(anchor.phase(at(500).copy(wall=0)))
        assertNull(anchor.copy(last=at(800)).phase(at(500)))
    }

    @Test fun scopedZenSupportByApi() {
        for (i in 26..28) assertEquals(ZenSupport.MANUAL,ZenSupport.forSdk(i))
        assertEquals(ZenSupport.STARRED,ZenSupport.forSdk(29))
        for (i in 30..34) assertEquals(ZenSupport.PRIORITY_CHATS,ZenSupport.forSdk(i))
        for (i in 35..37) assertEquals(ZenSupport.BUILDER,ZenSupport.forSdk(i))
    }
}
