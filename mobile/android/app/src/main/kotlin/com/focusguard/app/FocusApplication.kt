package com.focusguard.app

import android.app.Application
import android.database.sqlite.SQLiteDatabase
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import com.focusguard.app.data.ContactVault
import com.focusguard.app.data.FocusStore

/** Only the storage queue touches the native handle. Flutter creates and versions the file. */
data class ClockSample(val wall: Long, val elapsed: Long, val uptime: Long)

class FocusApplication : Application() {
    fun clockSample() = ClockSample(System.currentTimeMillis(),android.os.SystemClock.elapsedRealtime(),
        android.os.SystemClock.uptimeMillis())
    val worker by lazy { Handler(HandlerThread("focus-storage").apply { start() }.looper) }
    val ui by lazy { Handler(Looper.getMainLooper()) }
    val study by lazy { com.focusguard.app.study.StudyEffects(this) }
    override fun onCreate() {
        super.onCreate()
        worker.post {
            if (getDatabasePath(FILE).exists()) study.refresh(false)
        }
    }
    val wellbeing by lazy { com.focusguard.app.wellbeing.WellbeingCollector(this) }
    val enforcement by lazy { com.focusguard.app.enforcement.EnforcementCoordinator(this) }
    val icons by lazy { com.focusguard.app.data.AppIconRepository(this) }
    val diagnostics by lazy { com.focusguard.app.data.TrackingDiagnostics(this) }
    val invalidation = com.focusguard.app.services.TrackingInvalidationBus()
    val protection by lazy { com.focusguard.app.services.ProtectionMonitor(this) }
    private var opened: FocusStore? = null

    val store: FocusStore
        get() {
            check(Looper.myLooper() == worker.looper)
            opened?.let { return it }
            val file = getDatabasePath(FILE)
            check(file.isFile)
            val db = SQLiteDatabase.openDatabase(file.path, null,
                SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.ENABLE_WRITE_AHEAD_LOGGING)
            try {
                check(db.version == 7)
                db.rawQuery("PRAGMA busy_timeout=5000", null).use { check(it.moveToFirst()) }
                db.setForeignKeyConstraintsEnabled(true)
                db.execSQL("PRAGMA recursive_triggers=ON")
                return FocusStore(this, db, diagnostics).also { opened = it }
            } catch (failure: Exception) {
                db.close()
                throw failure
            }
        }

    fun erase() {
        check(Looper.myLooper() == worker.looper)
        wellbeing.reset()
        study.erase()
        opened?.close()
        opened = null
        if (getDatabasePath(FILE).exists()) check(deleteDatabase(FILE))
        getSharedPreferences("cloud", MODE_PRIVATE).edit().clear().commit()
        protection.erase()
        diagnostics.clear()
        icons.clear()
        LocalProfile.erase(this)
        ContactVault.clear()
    }

    companion object { internal const val FILE = "focusguard.db" }
}
