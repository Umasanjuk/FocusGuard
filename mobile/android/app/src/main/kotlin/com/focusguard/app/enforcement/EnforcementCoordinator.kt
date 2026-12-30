package com.focusguard.app.enforcement

import android.content.Context
import com.focusguard.app.services.TrackingInvalidationBus
import com.focusguard.app.data.FocusStore
import com.focusguard.app.domain.Policy.Gate

/** Called on the native storage queue. The journal records policy, never OS suspension. */
class EnforcementCoordinator(private val context: Context) {
    companion object {
        // The SQLite edit is already committed. Even a failed recovery must
        // wake the live consumer so it releases any removed target.
        fun invalidateAfterRules(bus: TrackingInvalidationBus, refresh: () -> Unit) {
            try { refresh() } finally { bus.changed() }
        }

        fun removedTargets(previous: Set<String>, current: Set<String>) = previous - current
    }

    val suspension: AppSuspensionController = ConsumerSuspensionController

    fun refresh(store: FocusStore): Map<String, EnforcementState> {
        val registry = ProtectedPackageRegistry.current(context)
        return store.atomic {
            val t = store.now()
            store.promote(store.day(t))
            val scheduled = store.scheduled(store.local(t.wall))
            val states = store.targets().associate { target ->
                target.pkg to EnforcementPlanner.plan(target.pkg, registry) {
                    store.state(target.pkg, t, scheduled).verdict
                }
            }
            store.journal(states, t.wall)
            states
        }
    }

    fun studyBlock(store: FocusStore, pkg: String): com.focusguard.app.study.StudyPhase? {
        val phase = store.studyRuntime.phase(store.now()) ?: return null
        return phase.takeIf { EnforcementPlanner.studyBlocks(pkg, it, ProtectedPackageRegistry.current(context)) }
    }

    fun changed(store: FocusStore) {
        refresh(store)
    }

    fun challenge(store: FocusStore, pkg: String, offer: String?, slot: Int): Map<String, Any>? {
        require(refresh(store)[pkg]?.gate == Gate.CHALLENGE)
        if (offer == null) {
            val q = store.request(pkg) ?: return null
            return mapOf("id" to q.id, "prompt" to q.prompt, "options" to q.options)
        }
        require(slot in 1..4)
        val minutes = store.answer(pkg, offer, slot) ?: return null
        changed(store)
        return mapOf("minutes" to minutes)
    }
}
