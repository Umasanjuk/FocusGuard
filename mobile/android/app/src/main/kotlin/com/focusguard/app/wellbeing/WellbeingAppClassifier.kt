package com.focusguard.app.wellbeing

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import com.focusguard.app.services.Device

class WellbeingAppClassifier(private val ctx: Context) {
    private val pm = ctx.packageManager
    private val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
    private val homes = listOfNotNull(pm.resolveActivity(home,PackageManager.MATCH_DEFAULT_ONLY)
        ?.activityInfo?.packageName?.takeUnless { it=="android" }).toSet()
    private val ime = Device.keyboard(ctx)
    private val cache = mutableMapOf<String,String?>()
    fun surface(pkg:String) = WellbeingCoverage.surface(pkg,ctx.packageName,homes,ime)
    fun label(pkg:String):String? = cache.getOrPut(pkg) {
        // UsageEvents already identifies the foreground package. Visibility controls
        // label access, never eligibility. Preinstalled apps count too.
        if(surface(pkg)!=null) null else WellbeingCoverage.label(pkg,runCatching {
            pm.getApplicationInfo(pkg,0).loadLabel(pm).toString()
        }.getOrNull())
    }
}
