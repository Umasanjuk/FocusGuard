package com.focusguard.app.services

/** Single live consumer. Rules are durable even when Android unbinds the service. */
class TrackingInvalidationBus {
    @Volatile var listener: (() -> Unit)? = null
    fun changed() { listener?.invoke() }
}
