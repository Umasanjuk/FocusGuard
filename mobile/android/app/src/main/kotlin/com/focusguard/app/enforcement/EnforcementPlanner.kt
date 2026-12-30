package com.focusguard.app.enforcement

import com.focusguard.app.domain.Policy.Verdict

object EnforcementPlanner {
    fun studyBlocks(pkg: String, phase: com.focusguard.app.study.StudyPhase?,
                    registry: ProtectedPackageRegistry): Boolean =
        phase?.focus == true && pkg !in phase.allowed && registry.allows(pkg) &&
            !com.focusguard.app.domain.Tracking.transient(pkg, "")


    fun plan(pkg: String, registry: ProtectedPackageRegistry, verdict: () -> Verdict): EnforcementState {
        if (!registry.allows(pkg)) return EnforcementState(pkg, null, 0)
        val decision = verdict()
        return EnforcementState(pkg, decision.gate, decision.waitMs)
    }
}
