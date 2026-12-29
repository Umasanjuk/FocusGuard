package com.focusguard.app.enforcement

import com.focusguard.app.domain.Policy.Gate

data class EnforcementState(val pkg: String, val gate: Gate?, val waitMs: Long) {
    val status get() = gate?.name ?: "PROTECTED"
    val locked get() = gate != null && gate != Gate.OPEN
}
