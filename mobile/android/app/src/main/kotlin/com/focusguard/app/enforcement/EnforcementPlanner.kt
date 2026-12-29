package com.focusguard.app.enforcement

import com.focusguard.app.domain.Policy.Verdict

object EnforcementPlanner {
    fun plan(pkg: String, registry: ProtectedPackageRegistry, verdict: () -> Verdict): EnforcementState {
        if (!registry.allows(pkg)) return EnforcementState(pkg, null, 0)
        val decision = verdict()
        return EnforcementState(pkg, decision.gate, decision.waitMs)
    }
}
