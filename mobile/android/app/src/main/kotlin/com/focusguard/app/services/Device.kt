package com.focusguard.app.services

import android.app.*
import android.content.*
import android.os.*
import android.provider.Settings
import com.focusguard.app.enforcement.ProtectedPackageRegistry


object Device {
    fun keyboard(ctx: Context): String = Settings.Secure.getString(
        ctx.contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD).orEmpty().substringBefore('/')

    fun vivo() = listOf(Build.MANUFACTURER, Build.BRAND).any {
        it.equals("vivo", true) || it.equals("iqoo", true)
    }

    fun usage(ctx: Context): Boolean {
        val ops = requireNotNull(ctx.getSystemService(AppOpsManager::class.java))
        @Suppress("DEPRECATION")
        return ops.checkOpNoThrow(
            AppOpsManager.OPSTR_GET_USAGE_STATS,
            android.os.Process.myUid(),
            ctx.packageName,
        ) == AppOpsManager.MODE_ALLOWED
    }

    fun safe(ctx: Context, pkg: String) = ProtectedPackageRegistry.current(ctx).allows(pkg)

    fun apps(ctx: Context): List<Map<String, String>> {
        val pm = ctx.packageManager
        val registry = ProtectedPackageRegistry.current(ctx)
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(intent, 0)
            .distinctBy { it.activityInfo.packageName }
            .filter { registry.allows(it.activityInfo.packageName) }
            .map { mapOf("package" to it.activityInfo.packageName, "label" to it.loadLabel(pm).toString()) }
            .sortedBy { it.getValue("label").lowercase() }
    }

    fun openAppInfo(ctx: Context, pkg: String): Boolean = runCatching {
        require(safe(ctx,pkg))
        ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            android.net.Uri.fromParts("package", pkg, null)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }.isSuccess

    fun canShow(ctx: Context) = Settings.canDrawOverlays(ctx)

    fun unlocked(ctx: Context) =
        requireNotNull(ctx.getSystemService(PowerManager::class.java)).isInteractive &&
            !requireNotNull(ctx.getSystemService(KeyguardManager::class.java)).isKeyguardLocked
}
