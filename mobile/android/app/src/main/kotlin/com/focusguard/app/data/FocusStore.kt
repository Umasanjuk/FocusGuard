package com.focusguard.app.data

import android.content.Context
import com.focusguard.app.enforcement.EnforcementState
import com.focusguard.app.enforcement.EnforcementCoordinator
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.os.SystemClock
import android.provider.Settings
import com.focusguard.app.domain.Policy
import com.focusguard.app.domain.Policy.Stamp
import com.focusguard.app.domain.Span
import com.focusguard.app.domain.Tracking
import com.focusguard.app.domain.Transition
import com.focusguard.app.domain.Kind
import java.time.*
import java.util.UUID

data class Target(val pkg: String, val since: Long)
data class Snapshot(val pkg: String?, val start: Long, val stamp: Stamp, val awake: Boolean,
                    val shield: Boolean, val reconciled: Long, val replayFrom: Long)
data class State(
    val user: String, val label: String, val verdict: Policy.Verdict, val extension: Int,
    val count: Int, val offer: String?, val question: String?, val gentle: Boolean,
    val remind: Boolean, val bedtime: Boolean,
)
data class Challenge(
    val id: String, val day: String, val category: String, val prompt: String,
    val options: List<String>, val explanation: String?,
)

class FocusStore(context: Context, private val db: SQLiteDatabase, private val log: TrackingDiagnostics) {
    private val credits = mutableListOf<Credit>()
    val wellbeing = com.focusguard.app.wellbeing.WellbeingStore(db)
    val studyRuntime = com.focusguard.app.study.StudyRuntimeStore(db)
    private val boot = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
    fun now() = Stamp(System.currentTimeMillis(), SystemClock.elapsedRealtime(), boot.toLong())
    fun local(wall: Long): LocalDateTime =
        Instant.ofEpochMilli(wall).atZone(ZoneId.systemDefault()).toLocalDateTime()
    fun day(t: Stamp) = local(t.wall).toLocalDate().toString()
    fun close() = db.close()

    fun <T> atomic(block: () -> T): T {
        if (db.inTransaction()) return block()
        credits.clear()
        db.beginTransactionNonExclusive()
        try {
            val result = block()
            db.setTransactionSuccessful()
            db.endTransaction()
            log.credits(credits)
            return result
        } finally {
            if (db.inTransaction()) db.endTransaction()
            credits.clear()
        }
    }

    private fun <T> rows(sql: String, vararg args: String, read: (Cursor) -> T): List<T> =
        db.rawQuery(sql, args).use { cursor ->
            buildList { while (cursor.moveToNext()) add(read(cursor)) }
        }

    fun targets() = rows("SELECT package_name,tracking_since_ms FROM app_limits WHERE deleted_at IS NULL") {
        Target(it.getString(0), it.getLong(1))
    }

    fun tracks(pkg: String) =
        rows("SELECT 1 FROM app_limits WHERE deleted_at IS NULL AND package_name=?", pkg) { true }.isNotEmpty()

    fun promote(day: String) {
        db.execSQL("""UPDATE app_limits SET deleted_at=strftime('%Y-%m-%dT%H:%M:%fZ','now'),
            is_active=0,next_date=NULL,next_minutes=NULL,next_active=NULL,next_extension=NULL,
            sync_status='PENDING',updated_at=datetime('now')
            WHERE deleted_at IS NULL AND package_name IN
            (SELECT package_name FROM restriction_removals WHERE due_date<=?)""",arrayOf(day))
        db.execSQL("""UPDATE app_limits SET daily_limit_minutes=next_minutes,
            extension_minutes=next_extension, is_active=next_active, next_date=NULL,
            next_minutes=NULL, next_extension=NULL, next_active=NULL,
            updated_at=datetime('now'), sync_status='PENDING'
            WHERE deleted_at IS NULL AND next_date IS NOT NULL AND next_date<=?""", arrayOf(day))
    }

    fun scheduled(now: LocalDateTime): Set<String> =
        rows("""SELECT a.package_name, f.days_of_week, f.start_time_hhmm, f.end_time_hhmm
            FROM focus_schedules f JOIN schedule_apps s ON f.id=s.schedule_id
            JOIN app_limits a ON s.limit_id=a.id WHERE a.deleted_at IS NULL AND s.deleted_at IS NULL AND f.deleted_at IS NULL AND f.is_enabled=1 AND f.strict_lock=1""") { c ->
            val days = c.getString(1).split(',').map(String::toInt)
            val start = LocalTime.parse(c.getString(2)).toSecondOfDay() / 60
            val end = LocalTime.parse(c.getString(3)).toSecondOfDay() / 60
            if (Policy.contains(days, start, end, now)) c.getString(0) else null
        }.filterNotNull().toSet()

    private fun ensure(pkg: String, day: String) {
        db.execSQL("""INSERT INTO daily_usage_logs(id,user_id,package_name,usage_date)
            SELECT ?,user_id,package_name,? FROM app_limits WHERE package_name=?
            AND NOT EXISTS (SELECT 1 FROM daily_usage_logs WHERE package_name=? AND usage_date=?)""",
            arrayOf(UUID.randomUUID().toString(), day, pkg, pkg, day))
    }

    /** All producers use this transaction for both exclusion and payment. */
    fun append(pkg: String, span: Span, shield: Boolean, recovered: Boolean, imported: Boolean = false) {
        check(db.inTransaction())
        if (span.end <= span.start) return
        val covered = rows("""SELECT start_ms,end_ms FROM tracking_coverage
            WHERE package_name=? AND end_ms>=? AND start_ms<=? ORDER BY start_ms""",
            pkg, span.start.toString(), span.end.toString()) { Span(it.getLong(0), it.getLong(1)) }
        val gaps = span.gaps(covered)
        if (gaps.isEmpty()) return
        for (gap in gaps) {
            Policy.split(gap.start, gap.end, ZoneId.systemDefault()) { date, start, end ->
                val ms = end - start
                val source = when {
                    shield -> "Shield"
                    imported -> "Imported"
                    recovered -> "Recovered"
                    else -> "Live"
                }
                credits.add(Credit(date.toString(),pkg,source,ms))
                if (shield) return@split
                ensure(pkg, date.toString())
                db.execSQL("""UPDATE daily_usage_logs SET
                    used_seconds=used_seconds+(used_remainder_ms+?)/1000,
                    used_remainder_ms=(used_remainder_ms+?)%1000, is_partial=max(is_partial,?),
                    updated_at=datetime('now'),sync_status='PENDING'
                    WHERE package_name=? AND usage_date=?""",
                    arrayOf<Any>(ms, ms, if (recovered) 1 else 0, pkg, date.toString()))
                check(rows("SELECT changes()") { it.getInt(0) }.single() == 1) {
                    "Expected one daily usage row"
                }
            }
        }
        db.execSQL("DELETE FROM tracking_coverage WHERE package_name=? AND end_ms>=? AND start_ms<=?",
            arrayOf<Any>(pkg, span.start, span.end))
        db.execSQL("INSERT INTO tracking_coverage VALUES(?,?,?)", arrayOf<Any>(pkg,
            minOf(span.start, covered.firstOrNull()?.start ?: span.start),
            maxOf(span.end, covered.lastOrNull()?.end ?: span.end)))
        db.execSQL("UPDATE app_limits SET observed_until_ms=max(observed_until_ms,?) WHERE package_name=?",
            arrayOf<Any>(span.end, pkg))
        db.execSQL("""UPDATE tracking_session_state SET
            last_committed_ms=max(coalesce(last_committed_ms,0),?)""", arrayOf<Any>(span.end))
    }

    fun snapshot() = rows("""SELECT package_name,session_started_ms,last_wall_ms,last_elapsed_ms,
        coalesce(boot_count,-1),screen_interactive,is_shielded,last_reconciled_ms,replay_from_ms
        FROM tracking_session_state""") {
        Snapshot(it.getString(0), it.getLong(1), Stamp(it.getLong(2),it.getLong(3),it.getLong(4)),
            it.getInt(5)==1, it.getInt(6)==1, it.getLong(7), it.getLong(8))
    }.single()

    fun session(pkg: String, t: Stamp, awake: Boolean, shield: Boolean) {
        db.execSQL("""UPDATE tracking_session_state SET session_started_ms=CASE
            WHEN ?='' THEN NULL WHEN package_name=? AND boot_count=? THEN session_started_ms ELSE ? END,
            package_name=nullif(?,''),boot_count=?,last_elapsed_ms=?,last_wall_ms=?,
            screen_interactive=?,is_shielded=?,last_heartbeat_ms=?""",
            arrayOf<Any>(pkg,pkg,t.boot,t.wall,pkg,t.boot,t.elapsed,t.wall,
                if (awake) 1 else 0, if (shield) 1 else 0,t.wall))
    }

    fun boundary(wall: Long, unlocked: Boolean) {
        db.execSQL("INSERT OR REPLACE INTO tracking_boundaries VALUES(?,?)",
            arrayOf<Any>(wall, if (unlocked) 1 else 0))
    }

    fun exit(wall: Long) {
        db.execSQL("INSERT OR IGNORE INTO tracking_boundaries VALUES(?,2)", arrayOf(wall))
    }

    fun boundaries(from: Long) = rows(
        "SELECT wall_ms,boundary_kind FROM tracking_boundaries WHERE wall_ms>=? ORDER BY wall_ms",
        from.toString()) { Transition(it.getLong(0), when (it.getInt(1)) { 1 -> Kind.UNLOCK; 2 -> Kind.EXIT; else -> Kind.OFF }) }

    fun retainReplay(from: Long) {
        db.execSQL("UPDATE tracking_session_state SET replay_from_ms=min(coalesce(replay_from_ms,?),?)",
            arrayOf<Any>(from,from))
    }

    fun reconciled(now: Long, unresolved: Long) {
        db.execSQL("UPDATE tracking_session_state SET last_reconciled_ms=?, replay_from_ms=nullif(?,0)", arrayOf(now, unresolved))
        db.execSQL("DELETE FROM tracking_coverage WHERE end_ms<?", arrayOf<Any>(now-Tracking.HISTORY))
        db.execSQL("DELETE FROM tracking_boundaries WHERE wall_ms<?", arrayOf<Any>(now-Tracking.HISTORY))
    }

    fun markPartial(pkg: String, day: String) {
        ensure(pkg,day)
        db.execSQL("UPDATE daily_usage_logs SET is_partial=1 WHERE package_name=? AND usage_date=? AND is_partial=0",arrayOf(pkg,day))
    }

    fun recovered() {
        db.execSQL("UPDATE tracking_session_state SET interrupted=0 WHERE interrupted=1")
    }

    fun breakdown(pkg: String, day: String) = rows("""SELECT daily_limit_minutes,is_active,next_minutes,
        next_active,next_date,coalesce(used_seconds*1000+used_remainder_ms,0),extension_minutes,next_extension
        FROM app_limits a LEFT JOIN daily_usage_logs d ON a.user_id=d.user_id AND a.package_name=d.package_name
        AND usage_date=? WHERE a.package_name=? AND a.deleted_at IS NULL""",day,pkg) {
        val current = if (it.getInt(1)==1) "${it.getInt(0)} min" else "Off"
        val pending = if (it.isNull(4)) "None" else
            (if (it.getInt(3)==1) "${it.getInt(2)} min" else "Off") + " · +${it.getInt(7)} min · ${it.getString(4)}"
        "Credited · ${it.getLong(5)} ms\nActive · $current · +${it.getInt(6)} min\nPending · $pending"
    }.single()

    fun failure(code: String) {
        db.execSQL("UPDATE tracking_session_state SET last_error_ms=?,last_error=?,interrupted=1",
            arrayOf<Any>(System.currentTimeMillis(), code))
    }

    fun diagnostics(): Map<String,Any> = rows("""SELECT package_name,last_heartbeat_ms,
        last_reconciled_ms,last_error_ms,last_error,interrupted,boot_count FROM tracking_session_state""") {
        mapOf("activePackage" to it.getString(0).orEmpty(), "heartbeat" to it.getLong(1),
            "reconciled" to it.getLong(2), "errorTime" to it.getLong(3),
            "lastError" to it.getString(4).orEmpty(), "interrupted" to
                (it.getInt(5)==1 || (!it.isNull(1) && (it.getInt(6)!=boot ||
                    System.currentTimeMillis()-it.getLong(1) !in 0..(if (it.isNull(0))
                        Tracking.RECONCILE*3 else Tracking.HEARTBEAT*3)))))
    }.single()

    fun journal(states: Map<String, EnforcementState>, now: Long) {
        val old = rows("SELECT package_name,gate FROM enforcement_journal") {
            it.getString(0) to it.getString(1)
        }.toMap()
        for (pkg in EnforcementCoordinator.removedTargets(old.keys, states.keys)) {
            db.delete("enforcement_journal","package_name=?", arrayOf(pkg))
            db.delete("enforcement_preferences","package_name=?", arrayOf(pkg))
        }
        for ((pkg,state) in states) {
            if (old[pkg] == state.status) continue
            val args = arrayOf<Any>(pkg,state.status,now)
            db.execSQL("INSERT OR REPLACE INTO enforcement_journal VALUES(?,?,?)", args)
            db.execSQL("INSERT INTO enforcement_diagnostics(package_name,gate,recorded_ms) VALUES(?,?,?)", args)
        }
    }

    /** Caller holds the same transaction for checking eligibility and consuming an offer. */
    fun state(pkg: String, t: Stamp, snapshot: Set<String>? = null): State {
        val date = day(t)
        val local = local(t.wall)
        if (snapshot == null) {
            promote(date)
            ensure(pkg, date)
        }
        val scheduled = pkg in (snapshot ?: scheduled(local))
        return rows("""SELECT a.user_id, a.app_label, a.is_active, a.daily_limit_minutes,
            a.extension_minutes, p.age, p.remind, p.bedtime_start, p.bedtime_end,
            d.used_seconds*1000 + d.used_remainder_ms - d.overrun_ms,
            d.granted_extension_seconds, coalesce(d.lives_remaining,3), d.cooldown_until_utc,
            d.cooldown_elapsed_ms, d.cooldown_boot, d.extensions_count,
            d.pending_attempt_id, d.pending_question_id
            FROM app_limits a JOIN user_profile p ON p.id=a.user_id
            LEFT JOIN daily_usage_logs d ON d.user_id=a.user_id AND d.package_name=a.package_name AND d.usage_date=?
            WHERE a.deleted_at IS NULL AND p.is_onboarding_complete=1 AND a.package_name=?""",
            date, pkg) { c ->
            val error = if (c.isNull(12)) null else Stamp(
                Instant.parse(c.getString(12)).toEpochMilli() - Policy.COOLDOWN,
                c.getLong(13) - Policy.COOLDOWN, c.getLong(14))
            val age = c.getInt(5)
            val verdict = Policy.decide(age, c.getInt(2) == 1, scheduled,
                c.getInt(3)*60, c.getLong(9), c.getLong(10),
                Policy.LIVES - c.getInt(11), error, t)
            val bedtime = !c.isNull(7) && Policy.contains((1..7).toList(),
                c.getInt(7), c.getInt(8), local)
            State(c.getString(0), c.getString(1), verdict, c.getInt(4), c.getInt(15),
                c.getString(16), c.getString(17), !Policy.quiz(age), c.getInt(6)==1, bedtime)
        }.single()
    }

    fun request(pkg: String): Challenge? = atomic {
        val t = now()
        val day = day(t)
        val state = state(pkg, t)
        if (state.verdict.gate != Policy.Gate.CHALLENGE) return@atomic null
        val id = state.offer ?: UUID.randomUUID().toString()
        val qid = state.question ?: Policy.selectQuestion(state.user, state.count,
            rows("""SELECT id,source_type,user_id,document_id,difficulty,times_shown
                    FROM question_bank WHERE difficulty=?""",
                Policy.difficulty(state.count).toString()) {
                Policy.Candidate(it.getString(0), it.getString(1), it.getString(2),
                    it.getString(3), it.getInt(4), it.getInt(5))
            }) ?: return@atomic null
        if (state.offer == null) {
            db.execSQL("""UPDATE daily_usage_logs SET pending_attempt_id=?, pending_question_id=?,
                cooldown_until_utc=NULL, cooldown_elapsed_ms=NULL, cooldown_boot=NULL,
                updated_at=datetime('now'),sync_status='PENDING'
                WHERE package_name=? AND usage_date=?""", arrayOf(id, qid, pkg, day))
            db.execSQL("""UPDATE question_bank SET times_shown=times_shown+1,
                last_shown_at=datetime('now') WHERE id=?""", arrayOf(qid))
        }
        rows("""SELECT category, question_text, option_a, option_b, option_c, option_d, explanation
            FROM question_bank WHERE id=?""", qid) { c ->
            Challenge(id, day, c.getString(0), c.getString(1), (2..5).map { c.getString(it) }, c.getString(6))
        }.single()
    }

    /** Returns minutes granted, zero for an error, or null for an outdated callback. */
    fun answer(pkg: String, offer: String, slot: Int): Int? = atomic {
        require(slot in 1..4)
        val t = now()
        val state = state(pkg, t)
        if (state.verdict.gate != Policy.Gate.CHALLENGE || offer != state.offer) return@atomic null
        val question = requireNotNull(state.question)
        val choice = "ABCD"[slot - 1].toString()
        val correct = rows("SELECT correct_option FROM question_bank WHERE id=?", question) {
            it.getString(0) == choice
        }.single()
        val minutes = if (correct) state.extension else 0
        val lives = state.verdict.lives - (if (correct) 0 else 1)
        // trg_verify_attempt and trg_apply_attempt consume this offer exactly once.
        db.execSQL("""INSERT INTO unlock_attempts
            (id,user_id,package_name,usage_date,question_id,selected_option,is_correct,
             extension_granted_minutes,lives_after_attempt,attempted_ms,elapsed_ms,boot_count)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?)""",
            arrayOf<Any>(offer, state.user, pkg, day(t), question, choice, if (correct) 1 else 0,
                minutes, lives, t.wall, t.elapsed, t.boot))
        minutes
    }
}
