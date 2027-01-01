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
            if (erasure.pending) runCatching { erase() }
            else {
                if (getDatabasePath(FILE).exists()) {
                    diagnostics.event("Startup", "Process started")
                    runCatching { protection.exits() }
                }
                runCatching { CaptureCache(cacheDir).clean() }
                if (getDatabasePath(FILE).exists()) study.refresh(false)
            }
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
            check(!erasure.pending)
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

    private val erasure by lazy { Erasure(java.io.File(noBackupFilesDir,"erase.pending")) }
    fun resumeErasure() {
        if(erasure.pending) erase()
    }

    fun erase() {
        check(Looper.myLooper() == worker.looper)
        erasure.run {
            wellbeing.reset()
            study.erase()
            opened?.close()
            opened=null
            if(getDatabasePath(FILE).exists()) check(deleteDatabase(FILE))
            for(suffix in listOf("", "-wal", "-shm", "-journal")) {
                val file=getDatabasePath(FILE+suffix)
                check(!file.exists() || file.delete())
            }
            for(name in listOf("cloud","study_policy","emergency_contacts_refs","MainActivity"))
                check(getSharedPreferences(name, MODE_PRIVATE).edit().clear().commit())
            protection.erase()
            diagnostics.clear()
            icons.clear()
            LocalProfile.erase(this)
            ContactVault.clear()
            getSystemService(android.app.NotificationManager::class.java)?.cancelAll()
        }
    }

    companion object { internal const val FILE = "focusguard.db" }
}

/** Every step is repeatable, including deletion of already absent keys and files. */
internal class Erasure(private val marker:java.io.File) {
    val pending get()=marker.exists()
    fun run(cleanup:()->Unit) {
        if(!pending) marker.outputStream().use { it.write(1); it.fd.sync() }
        cleanup()
        check(marker.delete())
    }
}
