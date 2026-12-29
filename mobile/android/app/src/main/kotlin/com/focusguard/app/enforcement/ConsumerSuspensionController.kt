package com.focusguard.app.enforcement

object ConsumerSuspensionController : AppSuspensionController {
    override val supported = false
    override fun reconcile(desired: Set<String>): Result<Unit> =
        Result.failure(UnsupportedOperationException("Package suspension unavailable"))
    override fun releaseAll() = reconcile(emptySet())
}
