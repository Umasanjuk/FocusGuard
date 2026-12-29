package com.focusguard.app.study

import android.database.sqlite.SQLiteDatabase

/** Uses FocusStore's serialized WAL connection. Dart owns runtime writes and revision checks. */
class StudyRuntimeStore(private val db: SQLiteDatabase) {
    fun revision(id: String): Long = db.rawQuery(
        "SELECT revision FROM study_session_runtime WHERE session_id=?", arrayOf(id)
    ).use { if (it.moveToFirst()) it.getLong(0) else -1L }
}
