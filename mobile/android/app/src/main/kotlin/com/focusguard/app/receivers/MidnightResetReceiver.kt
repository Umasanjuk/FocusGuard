package com.focusguard.app.receivers

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter

/** Wake an active overlay on clock changes. Date-keyed rows reset even if this never runs. */
class MidnightResetReceiver(private val onChange: (String) -> Unit) : BroadcastReceiver() {
    val filter = IntentFilter().apply {
        addAction(Intent.ACTION_DATE_CHANGED)
        addAction(Intent.ACTION_TIME_CHANGED)
        addAction(Intent.ACTION_TIMEZONE_CHANGED)
        addAction(Intent.ACTION_SCREEN_OFF)
        addAction(Intent.ACTION_SCREEN_ON)
        addAction(Intent.ACTION_SHUTDOWN)
        addAction(Intent.ACTION_USER_PRESENT)
    }

    override fun onReceive(context: Context, intent: Intent) {
        intent.action?.let(onChange)
    }
}
