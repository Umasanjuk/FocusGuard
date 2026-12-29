package com.focusguard.app

import com.focusguard.app.enforcement.EnforcementCoordinator
import com.focusguard.app.services.TrackingInvalidationBus
import org.junit.Assert.*
import org.junit.Test

class RemovalTest {
    @Test fun committedRemovalDropsOnlyTheExhaustedTargetAndInvalidatesLiveConsumer() {
        val removed = "com.android.chrome"
        val retained = "com.brave.browser"
        val journal = mutableSetOf(removed, retained)
        val bus = TrackingInvalidationBus()
        var active: String? = removed
        var signals = 0
        bus.listener = {
            signals++
            active = active?.takeIf { it in journal }
        }
        EnforcementCoordinator.invalidateAfterRules(bus) {
            journal.removeAll(EnforcementCoordinator.removedTargets(journal, setOf(retained)))
        }
        assertNull(active)
        assertEquals(setOf(retained), journal)
        assertEquals(1, signals)
    }

    @Test fun failedRefreshStillNotifiesConsumerOfCommittedChange() {
        val bus = TrackingInvalidationBus()
        var signals = 0
        bus.listener = { signals++ }
        val result = runCatching {
            EnforcementCoordinator.invalidateAfterRules(bus) { error("recovery unavailable") }
        }
        assertTrue(result.isFailure)
        assertEquals(1, signals)
    }
}
