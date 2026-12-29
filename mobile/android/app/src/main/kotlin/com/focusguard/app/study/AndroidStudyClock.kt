package com.focusguard.app.study

import android.content.Context
import android.os.SystemClock
import android.provider.Settings

class AndroidStudyClock(private val context: Context) {
    fun sample() = mapOf(
        "utc" to System.currentTimeMillis(),
        "elapsed" to SystemClock.elapsedRealtime(),
        "boot" to Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1).toLong()
    )
}
