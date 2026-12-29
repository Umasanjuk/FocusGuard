package com.focusguard.app.enforcement

interface AppSuspensionController {
    val supported: Boolean
    fun reconcile(desired: Set<String>): Result<Unit>
    fun releaseAll(): Result<Unit>
}
