package com.focusguard.app.study

import android.database.sqlite.SQLiteDatabase
import com.focusguard.app.domain.Policy.Stamp

/** All native writes run inside FocusStore.atomic on the storage worker.
 * Flutter owns terminal completion and XP. A native edit invalidates its revision. */
class StudyRuntimeStore(private val db: SQLiteDatabase) {
    fun revision(id: String): Long = db.rawQuery(
        "SELECT revision FROM study_session_runtime WHERE session_id=?", arrayOf(id)
    ).use { if (it.moveToFirst()) it.getLong(0) else -1L }

    fun phase(now: Stamp): StudyPhase? = db.rawQuery("""
        SELECT s.id,s.subject_tag,r.strikes,s.focus_minutes,s.break_minutes,s.cycles,
               r.last_utc_ms,r.last_elapsed_ms,r.boot_count,r.elapsed_ms,
               (SELECT group_concat(app_ref, ',') FROM study_session_apps WHERE session_id=s.id)
        FROM study_sessions s JOIN study_session_runtime r ON r.session_id=s.id
        WHERE s.status IN ('RUNNING','WARNING') AND s.timing_integrity='MONOTONIC' LIMIT 1
    """, null).use { c ->
        if (!c.moveToFirst()) return null
        StudyAnchor(c.getString(0), c.getString(1), c.getString(10)?.split(',')?.toSet().orEmpty(),
            c.getInt(2), c.getLong(3)*60000, c.getLong(4)*60000, c.getInt(5),
            Stamp(c.getLong(6), c.getLong(7), c.getLong(8)), c.getLong(9)).phase(now)
    }

    fun change(id: String, now: Stamp, exit: Boolean) {
        check(db.inTransaction())
        val p = phase(now)?.takeIf { it.id == id && it.focus } ?: return
        val end = if (exit) now.wall else null
        val warning = if (exit) null else now.wall + 3000
        db.execSQL("""UPDATE study_session_runtime SET revision=revision+1,
            strikes=strikes+?, warning_until_utc_ms=?, last_elapsed_ms=?, last_utc_ms=?,
            elapsed_ms=?, committed_focus_ms=?, phase_end_utc_ms=? WHERE session_id=?""",
            arrayOf<Any?>(if (exit) 0 else 1, warning, now.elapsed, now.wall,
                p.elapsed, p.committed, end ?: now.wall + p.untilBoundary, id))
        db.execSQL("UPDATE study_sessions SET status=?, ended_at_utc_ms=? WHERE id=?",
            arrayOf<Any?>(if (exit) "ABANDONED" else "WARNING", end, id))
    }
}
