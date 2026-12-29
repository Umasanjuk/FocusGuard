package com.focusguard.app.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import java.io.File

class AppIconRepository(private val context: Context) {
    private val folder get() = File(context.cacheDir,"launcher-icons")

    @Synchronized fun path(pkg: String): String? = runCatching {
        val pm = context.packageManager
        val info = pm.getPackageInfo(pkg, 0)
        val file = cached(folder, pkg, info.lastUpdateTime) { tmp ->
            val intent = requireNotNull(pm.getLaunchIntentForPackage(pkg))
            val icon = pm.getActivityIcon(intent).mutate()
            val bitmap = Bitmap.createBitmap(96,96,Bitmap.Config.ARGB_8888)
            try {
                icon.setBounds(0,0,96,96)
                icon.draw(Canvas(bitmap))
                tmp.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG,100,it)) }
            } finally { bitmap.recycle() }
        }
        file?.absolutePath
    }.getOrNull()

    @Synchronized fun clear() { folder.listFiles()?.forEach { it.delete() } }

    companion object {
        internal fun cached(dir: File, pkg: String, version: Long, render: (File) -> Unit): File? =
            runCatching {
                require(pkg.matches(Regex("[A-Za-z0-9_.]+")))
                dir.mkdirs()
                val file = File(dir,"$pkg-$version.png")
                if (file.length() == 0L) {
                    val tmp = File.createTempFile("icon", ".tmp", dir)
                    try {
                        render(tmp)
                        check(tmp.length() > 0 && tmp.renameTo(file))
                    } finally { tmp.delete() }
                    dir.listFiles()?.filter { it.name.startsWith("$pkg-") && it != file }
                        ?.forEach { it.delete() }
                }
                file
            }.getOrNull()
    }
}
