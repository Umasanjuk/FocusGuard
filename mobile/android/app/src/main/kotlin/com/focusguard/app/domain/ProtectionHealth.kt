package com.focusguard.app.domain

object ProtectionHealth {
    fun fresh(enabled: Boolean, bound: Boolean, age: Long, active: Boolean): Boolean =
        enabled && bound && age in 0..(if (active) Tracking.HEARTBEAT else Tracking.RECONCILE) * 3

    fun overlayError(expected: Boolean, attached: Boolean, failure: String?): String? =
        if (!expected || attached) null else failure ?: "Window detached"
}
