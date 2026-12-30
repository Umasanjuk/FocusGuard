package com.focusguard.app.enforcement

import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.telecom.TelecomManager
import com.focusguard.app.services.Device

class ProtectedPackageRegistry(private val reserved: Set<String>) {
    fun allows(pkg: String) = pkg.isNotBlank() && pkg !in excluded && pkg !in reserved

    companion object {
        private val excluded =
            setOf(
                "android",
                "com.focusguard.app",
                "com.android.systemui",
                "com.android.settings",
                "com.android.phone",
                "com.android.dialer",
                "com.google.android.dialer",
                "com.android.emergency",
                "com.android.server.telecom",
                "com.android.contacts",
                "com.google.android.contacts",
                "com.android.cellbroadcastreceiver",
                "com.google.android.cellbroadcastreceiver",
                "com.google.android.apps.emergencyassist",
                "com.android.emergencydialer",
                "com.android.intentresolver",
                "com.google.android.intentresolver",
                "com.android.permissioncontroller",
                "com.google.android.permissioncontroller",
                "com.android.packageinstaller",
                "com.google.android.packageinstaller",
                "com.google.android.apps.safetyhub",
                "com.android.incallui",
                "com.samsung.android.incallui",
            )

        // Recheck defaults at enforcement time. They may have changed since selection.
        fun current(ctx: Context): ProtectedPackageRegistry {
            val packages = excluded.toMutableSet()
            packages.add(ctx.packageName)
            packages.add(Device.keyboard(ctx))
            ctx.getSystemService(android.app.admin.DevicePolicyManager::class.java)?.activeAdmins
                ?.forEach { packages.add(it.packageName) }
            ctx.getSystemService(TelecomManager::class.java)?.defaultDialerPackage?.let {
                packages.add(it)
            }
            val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val pm = ctx.packageManager
            for (intent in
                listOf(launcher, Intent(Settings.ACTION_SETTINGS), Intent(Intent.ACTION_DIAL),
                    Intent(Intent.ACTION_DIAL, android.net.Uri.parse("tel:")),
                    Intent(Intent.ACTION_PICK).setType(android.provider.ContactsContract.CommonDataKinds.Phone.CONTENT_TYPE))) {
                for (entry in pm.queryIntentActivities(intent, 0)) packages.add(
                    entry.activityInfo.packageName
                )
            }
            return ProtectedPackageRegistry(packages)
        }
    }
}
