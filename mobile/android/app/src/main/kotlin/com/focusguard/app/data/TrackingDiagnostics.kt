package com.focusguard.app.data

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log

data class Credit(val day: String, val pkg: String, val source: String, val ms: Long)

/** Best effort only. Never hold a focusguard.db transaction while writing this file. */
class TrackingDiagnostics(ctx: Context) : SQLiteOpenHelper(ctx, "tracking_diagnostics.db", null, 1) {
    override fun onUpgrade(db: SQLiteDatabase, old: Int, new: Int) = error("Unsupported diagnostics version")
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE events(id INTEGER PRIMARY KEY, at INTEGER, generation INTEGER, pkg TEXT, kind TEXT, reason TEXT)")
        db.execSQL("CREATE TRIGGER trim AFTER INSERT ON events BEGIN DELETE FROM events WHERE id<=NEW.id-512; END")
        db.execSQL("CREATE TABLE totals(day TEXT,pkg TEXT,source TEXT,ms INTEGER,PRIMARY KEY(day,pkg,source))")
    }

    private fun safely(write: (SQLiteDatabase) -> Unit) {
        try { write(writableDatabase) }
        catch (e: Exception) { Log.w("FocusGuard","Diagnostics: " + e.javaClass.simpleName) }
    }

    fun event(kind: String, reason: String, pkg: String = "", generation: Long = 0,
              at: Long = System.currentTimeMillis()) = safely { db ->
        db.execSQL("INSERT INTO events(at,generation,pkg,kind,reason) VALUES(?,?,?,?,?)",
            arrayOf<Any>(at,generation,pkg,kind,reason.take(160)))
    }

    fun credits(rows: List<Credit>) {
        if (rows.isEmpty()) return
        safely { db ->
            db.beginTransaction()
            try {
                for (r in rows) db.execSQL("""INSERT OR REPLACE INTO totals VALUES(?,?,?,
                    ?+coalesce((SELECT ms FROM totals WHERE day=? AND pkg=? AND source=?),0))""",
                    arrayOf<Any>(r.day,r.pkg,r.source,r.ms,r.day,r.pkg,r.source))
                db.execSQL("DELETE FROM totals WHERE day NOT IN (SELECT DISTINCT day FROM totals ORDER BY day DESC LIMIT 7)")
                db.setTransactionSuccessful()
            } finally { db.endTransaction() }
        }
    }

    // Query by event time because Android can deliver historical exits late.
    fun latest(kind: String, since: Long = 0): Pair<Long,String>? = runCatching {
        readableDatabase.rawQuery("""SELECT at,reason FROM events WHERE kind=? AND at>=?
            ORDER BY at DESC,id DESC LIMIT 1""",arrayOf(kind,since.toString())).use { c ->
            if (c.moveToFirst()) c.getLong(0) to c.getString(1) else null
        }
    }.getOrNull()

    fun periodicGaps(): List<Long> = runCatching {
        readableDatabase.rawQuery("SELECT at FROM events WHERE kind='PeriodicGap' ORDER BY id DESC LIMIT 12",null).use { c ->
            buildList { while (c.moveToNext()) add(c.getLong(0)) }
        }
    }.getOrDefault(emptyList())

    fun clear() {
        writableDatabase.delete("events",null,null)
        writableDatabase.delete("totals",null,null)
    }

    fun report(pkg: String, day: String): String = buildString {
        readableDatabase.rawQuery("SELECT source,ms FROM totals WHERE day=? AND pkg=?", arrayOf(day,pkg)).use { c ->
            val values = mutableMapOf<String,Long>()
            while (c.moveToNext()) values[c.getString(0)] = c.getLong(1)
            for (source in listOf("Live","Recovered","Imported","Shield")) appendLine("$source · ${values[source] ?: 0} ms")
        }
        appendLine("Breakdown since diagnostics began")
        for (kind in listOf("Exit","Overlay","Gap","Process","Transition","Service","Failure",
            "Startup","Collector","Access","Screen","Maintenance","Interruption","Sleep")) {
            readableDatabase.rawQuery("""SELECT at,reason,pkg,generation FROM events
                WHERE kind=? AND (pkg='' OR pkg=?) ORDER BY id DESC LIMIT 1""",arrayOf(kind,pkg)).use { c ->
                if (c.moveToFirst()) appendLine("$kind · ${java.util.Date(c.getLong(0))} · ${c.getString(1)} · #${c.getLong(3)}")
            }
        }
    }
}
