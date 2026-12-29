package com.focusguard.app

import com.focusguard.app.data.AppIconRepository
import com.focusguard.app.domain.Policy
import com.focusguard.app.enforcement.*
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class EnforcementTest {
    private val registry = ProtectedPackageRegistry(setOf("launcher","ime","com.focusguard.app"))

    @Test fun syncedUnsafeRulesCannotRequestLocks() {
        for (pkg in listOf("android","com.android.settings","launcher","ime","com.focusguard.app","com.android.dialer")) {
            val state = EnforcementPlanner.plan(pkg,registry) { error("unsafe target evaluated") }
            assertFalse(state.locked)
            assertEquals("PROTECTED",state.status)
        }
    }

    @Test fun plannerReflectsPolicyAfterExtensionAndSchedule() {
        fun plan(extra: Long, study: Boolean) = EnforcementPlanner.plan("example.game",registry) {
            Policy.decide(22,true,study,60,60000L,extra,0,null,Policy.Stamp(1,1,1))
        }
        assertEquals(Policy.Gate.CHALLENGE,plan(0,false).gate)
        assertFalse(plan(300,false).locked)
        assertEquals(Policy.Gate.STUDY,plan(300,true).gate)
    }

    @Test fun consumerNeverClaimsSuspension() {
        assertFalse(ConsumerSuspensionController.supported)
        assertTrue(ConsumerSuspensionController.reconcile(setOf("game")).isFailure)
        assertTrue(ConsumerSuspensionController.releaseAll().isFailure)
    }

    @Test fun cachedIconsInvalidateAndFailSafely() {
        val dir = Files.createTempDirectory("icons").toFile()
        try {
            val first = AppIconRepository.cached(dir,"example.game",1){ it.writeText("first") }
            assertNotNull(first)
            assertEquals(first,AppIconRepository.cached(dir,"example.game",1){ error("rerender") })
            assertNull(AppIconRepository.cached(dir,"example.game",2){ error("missing") })
            assertNull(AppIconRepository.cached(dir,"../game",2){ it.writeText("unsafe") })
            assertNotNull(AppIconRepository.cached(dir,"example.game",2){ it.writeText("new") })
            assertFalse(first!!.exists())
        } finally { dir.deleteRecursively() }
    }
}
