package com.focusguard.app.study

import android.app.AutomaticZenRule
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Build
import android.service.notification.Condition
import android.service.notification.ZenPolicy
import com.focusguard.app.MainActivity

class StudyZen(private val context: Context) {
    private val prefs = context.getSharedPreferences("study_policy", Context.MODE_PRIVATE)
    private val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
    private val condition = Uri.parse("condition://${context.packageName}/study")
    private val config = ComponentName(context, MainActivity::class.java)
    val enabled get() = prefs.getBoolean("enabled", false)
    val repeat get() = prefs.getBoolean("repeat", true)
    val access get() = manager.isNotificationPolicyAccessGranted
    fun configure(enabled: Boolean, repeat: Boolean) {
        prefs.edit().putBoolean("enabled",enabled).putBoolean("repeat",repeat).apply()
    }

    @android.annotation.TargetApi(29)
    private fun rule(): AutomaticZenRule {
        val builder = ZenPolicy.Builder().allowCalls(ZenPolicy.PEOPLE_TYPE_STARRED)
            .allowRepeatCallers(repeat).allowMessages(ZenPolicy.PEOPLE_TYPE_NONE)
            .allowAlarms(true).allowMedia(true).allowEvents(false).allowReminders(false)
        if (Build.VERSION.SDK_INT >= 30)
            builder.allowConversations(ZenPolicy.CONVERSATION_SENDERS_IMPORTANT)
        val priority = NotificationManager.INTERRUPTION_FILTER_PRIORITY
        return if (Build.VERSION.SDK_INT >= 35)
            AutomaticZenRule.Builder("FocusGuard Study",condition)
                .setConfigurationActivity(config).setType(AutomaticZenRule.TYPE_OTHER)
                .setZenPolicy(builder.build()).setInterruptionFilter(priority)
                .setTriggerDescription("During FocusGuard study periods").setEnabled(true).build()
        else AutomaticZenRule("FocusGuard Study",null,config,condition,builder.build(),priority,true)
    }

    // Never write the global interruption filter or change a user-disabled rule.
    fun reconcile(focus: Boolean): String {
        if (ZenSupport.forSdk(Build.VERSION.SDK_INT) == ZenSupport.MANUAL) return "Manual DND only"
        if (!access) return when {
            prefs.getBoolean("requested",false) -> "Access revoked · check Android DND"
            enabled -> "Access needed"
            else -> "Off"
        }
        return runCatching {
            val desired = enabled && focus
            var id = prefs.getString("rule",null)
            val old = id?.let { manager.getAutomaticZenRule(it) }
            if (old != null && (old.conditionId != condition || old.configurationActivity != config))
                return "Rule ownership mismatch"
            if (old == null) {
                if (!desired) return if (enabled) "Ready" else "Off"
                if (id != null) {
                    prefs.edit().remove("rule").putBoolean("enabled",false).apply()
                    return "Rule removed · enable again"
                }
                id = requireNotNull(manager.addAutomaticZenRule(rule()))
                prefs.edit().putString("rule",id).putBoolean("appliedRepeat",repeat)
                    .remove("requested").commit()
            } else if (enabled && !old.isEnabled && desired) {
                prefs.edit().remove("requested").apply()
                return "Disabled in Android"
            } else if (desired && repeat != prefs.getBoolean("appliedRepeat",true)) {
                check(manager.updateAutomaticZenRule(requireNotNull(id),rule()))
                prefs.edit().putBoolean("appliedRepeat",repeat).remove("requested").apply()
            }
            val key = requireNotNull(id)
            if (!prefs.contains("requested") || prefs.getBoolean("requested",false) != desired) {
                manager.setAutomaticZenRuleState(key,Condition(condition,"FocusGuard Study",
                    if (desired) Condition.STATE_TRUE else Condition.STATE_FALSE))
                prefs.edit().putBoolean("requested",desired).commit()
            }
            when {
                !desired && enabled && old?.isEnabled == false -> "Disabled in Android"
                !desired -> if (enabled) "Ready" else "Off"
                Build.VERSION.SDK_INT < 35 -> "Requested · check Android"
                manager.getAutomaticZenRuleState(key) == Condition.STATE_TRUE -> "Active"
                else -> "Inactive in Android"
            }
        }.getOrElse { "Rule unavailable · check Android" }
    }

    fun erase() {
        reconcile(false)
        val id = prefs.getString("rule",null)
        if (access && id != null && Build.VERSION.SDK_INT >= 29) runCatching {
            val r = manager.getAutomaticZenRule(id)
            if (r?.conditionId == condition && r.configurationActivity == config)
                manager.removeAutomaticZenRule(id)
        }
        prefs.edit().clear().commit()
    }
}
