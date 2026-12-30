package com.focusguard.app.wellbeing

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import com.focusguard.app.services.Device

class WellbeingAppClassifier(private val ctx: Context) {
    private val pm = ctx.packageManager
    private val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
    private val homes = pm.queryIntentActivities(home,0).map { it.activityInfo.packageName }.toSet() +
        listOfNotNull(pm.resolveActivity(home,PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName)
    private val ime = Device.keyboard(ctx)
    private val cache = mutableMapOf<String,String?>()
    var unknown = false
        private set

    fun label(pkg: String): String? {
        if (pkg !in cache) cache[pkg] = resolve(pkg)
        return cache[pkg]
    }

    private fun resolve(pkg: String): String? {
        if (WellbeingCoverage.excluded(pkg,ctx.packageName,homes,ime,false)) return null
        val info = runCatching { pm.getApplicationInfo(pkg,0) }.getOrNull()
        if (info == null) {
            unknown = true
            return null
        }
        if (info.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0 ||
            pm.checkPermission("android.permission.STATUS_BAR_SERVICE",pkg)==PackageManager.PERMISSION_GRANTED ||
            pm.checkPermission("android.permission.MANAGE_ACTIVITY_TASKS",pkg)==PackageManager.PERMISSION_GRANTED) return null
        return WellbeingCoverage.label(pkg,runCatching { info.loadLabel(pm).toString() }.getOrNull())
    }
}
