package com.focusguard.app.wellbeing

import android.database.sqlite.SQLiteDatabase
import java.time.*
import java.util.UUID

data class Checkpoint(val user: String, val wall: Long, val elapsed: Long, val boot: Long,
                      val active: String, val shield: String, val zone: String, val since: Long, val awake:Boolean)
data class Batch(val prior: Checkpoint, val next: Checkpoint, val start: Long, val slices: List<Slice>,
                 val labels: Map<String,String>, val issue: String?, val awake: Boolean)

class WellbeingStore(private val db: SQLiteDatabase) {
    /** Read-only, all-app figures. A session keeps its original source on extension. */
    fun monitoringSummary(now: Long): Map<String, Any> {
        val day = time(now, ZoneId.systemDefault()).toLocalDate().toString()
        return db.rawQuery("""SELECT d.covered_ms,d.day_start_ms,d.day_end_ms,d.coverage,
            coalesce(sum(CASE WHEN s.source='LIVE' THEN s.duration_ms ELSE 0 END),0),
            coalesce(sum(CASE WHEN s.source='RECOVERED' THEN s.duration_ms ELSE 0 END),0),
            coalesce(sum(CASE WHEN s.source='IMPORTED' THEN s.duration_ms ELSE 0 END),0)
            FROM wellbeing_days d LEFT JOIN wellbeing_sessions s ON s.user_id=d.user_id
            AND s.usage_date=d.usage_date AND s.kind='USAGE'
            WHERE d.usage_date=? GROUP BY d.user_id""",arrayOf(day)).use { c ->
            if (!c.moveToFirst()) return emptyMap()
            val elapsed = minOf(now, c.getLong(2)) - c.getLong(1)
            buildMap {
                put("coverage", c.getString(3))
                if (elapsed > 0 && c.getLong(0) in 0..elapsed && c.getString(3) !in listOf("UNKNOWN","INVALID")) {
                    put("coveragePercent", c.getLong(0) * 100.0 / elapsed)
                }
                put("liveMs", c.getLong(4))
                put("recoveredMs", c.getLong(5))
                put("importedMs", c.getLong(6))
            }
        }
    }

    fun checkpoint(): Checkpoint? = db.rawQuery("""SELECT p.user_id,s.last_reconciled_ms,s.last_elapsed_ms,
        s.boot_count,s.active_package,s.shielded,s.timezone,s.session_start_ms,s.screen_interactive FROM wellbeing_preferences p
        LEFT JOIN wellbeing_tracking_state s ON s.singleton=1 WHERE p.enabled=1""",null).use { c ->
        if (!c.moveToFirst()) null else Checkpoint(c.getString(0),c.getLong(1),c.getLong(2),c.getLong(3),
            c.getString(4).orEmpty(),if(c.getInt(5)==1) c.getString(4).orEmpty() else "",
            c.getString(6).orEmpty(),c.getLong(7),c.getInt(8)==1)
    }
    private fun exec(sql:String,vararg args: Any?) = db.execSQL(sql,args)
    private fun time(ms: Long,zone: ZoneId) = Instant.ofEpochMilli(ms).atZone(zone)
    private fun add(user:String,s:Slice,zone:ZoneId,label:String,source:String) {
        val at = time(s.start,zone)
        val date = at.toLocalDate().toString()
        val prev = db.rawQuery("""SELECT id,session_id,package_name,kind,end_ms,usage_date,start_ms
            FROM wellbeing_sessions WHERE user_id=? AND start_ms<? ORDER BY start_ms DESC LIMIT 1""",
            arrayOf(user,s.end.toString())).use { c ->
            if(c.moveToFirst()) List(7){ c.getString(it) } else null
        }
        val last = prev?.get(4)?.toLong() ?: 0L
        if(last>=s.end) return
        val start = maxOf(s.start,last)
        val same = prev!=null && prev[2]==s.pkg && last==start &&
            ((s.kind=="SHIELD") == (prev[3]=="SHIELD"))
        val session = if(same) prev[1] else UUID.randomUUID().toString()
        val kind = if(s.kind=="SHIELD") "SHIELD" else if(same) prev[3] else "BLOCKED"
        val extends = same && prev[5]==date &&
            time(prev[6].toLong(),zone).let { it.hour==at.hour && it.offset==at.offset }
        if(extends) {
            exec("UPDATE wellbeing_sessions SET end_ms=?,duration_ms=?-start_ms WHERE id=?",s.end,s.end,prev[0])
        } else {
            exec("""INSERT INTO wellbeing_sessions(id,user_id,session_id,package_name,usage_date,start_ms,end_ms,
                duration_ms,kind,source,timezone) VALUES(?,?,?,?,?,?,?,?,?,?,?)""",
                UUID.randomUUID().toString(),user,session,s.pkg,date,start,s.end,s.end-start,kind,source,zone.id)
        }
        if(kind=="SHIELD") return
        // A provisional opening can span midnight. Promote all of its slices
        // in the SAME transaction, paying exactly one opening on its first day.
        if(kind=="BLOCKED") {
            val prior = db.rawQuery("""SELECT id,start_ms,duration_ms FROM wellbeing_sessions
                WHERE user_id=? AND session_id=? ORDER BY start_ms""",arrayOf(user,session)).use { c ->
                buildList { while(c.moveToNext()) add(Triple(c.getString(0),c.getLong(1),c.getLong(2))) }
            }
            if (!WellbeingCoverage.confirmed(prior.sumOf { it.third })) return
            exec("""UPDATE wellbeing_sessions SET kind='USAGE',counts_as_open=CASE WHEN id=? THEN 1 ELSE 0 END
                WHERE user_id=? AND session_id=?""",prior.first().first,user,session)
            for ((index,row) in prior.withIndex()) {
                aggregate(user,s.pkg,session,row.second,row.third,index==0,label,zone)
            }
        } else aggregate(user,s.pkg,session,start,s.end-start,false,label,zone)
    }

    private fun aggregate(user:String,pkg:String,session:String,start:Long,ms:Long,
                          opened:Boolean,label:String,zone:ZoneId) {
        val at=time(start,zone)
        val day=at.toLocalDate().toString()
        val opens=if(opened) 1 else 0
        // Indexed by logical session. Never scan an entire app history per flush.
        val longest=db.rawQuery("""SELECT sum(duration_ms) FROM wellbeing_sessions
            WHERE user_id=? AND session_id=? AND usage_date=? AND kind='USAGE' AND start_ms<=?""",
            arrayOf(user,session,day,start.toString())).use { c -> check(c.moveToFirst());c.getLong(0) }
        val first=if(longest==ms) 1 else 0
        exec("""INSERT OR IGNORE INTO wellbeing_daily_apps(user_id,usage_date,package_name,app_label)
                VALUES(?,?,?,?)""",user,day,pkg,label)
        exec("""UPDATE wellbeing_daily_apps SET foreground_ms=foreground_ms+?,goal_counted_ms=goal_counted_ms+?,
            open_count=open_count+?,session_count=session_count+?,longest_session_ms=max(longest_session_ms,?),
            app_label=? WHERE user_id=? AND usage_date=? AND package_name=?""",
            ms,ms,opens,first,longest,label,user,day,pkg)
        exec("""INSERT OR IGNORE INTO wellbeing_hourly_apps(user_id,usage_date,package_name,hour)
            VALUES(?,?,?,?)""",user,day,pkg,at.hour)
        exec("""UPDATE wellbeing_hourly_apps SET foreground_ms=foreground_ms+?,
            goal_counted_ms=goal_counted_ms+?,open_count=open_count+?
            WHERE user_id=? AND usage_date=? AND package_name=? AND hour=?""",
            ms,ms,opens,user,day,pkg,at.hour)
        exec("""UPDATE wellbeing_days SET total_ms=total_ms+?,goal_counted_ms=goal_counted_ms+?
            WHERE user_id=? AND usage_date=?""",ms,ms,user,day)
    }

    fun claim(day:String,minute:Int,now:Long,notifying:Boolean):String? {
        check(db.inTransaction())
        return db.rawQuery("""SELECT p.user_id,p.reminders_enabled,p.reminder_cap,
            coalesce(p.quiet_start_minute,1260),coalesce(p.quiet_end_minute,480),
            EXISTS(SELECT 1 FROM study_sessions WHERE status IN ('RUNNING','WARNING')),
            (SELECT count(*) FROM wellbeing_reminders WHERE usage_date=? AND user_id=p.user_id),
            d.checked_at_ms IS NULL AND d.qualified_focus_ms IS NULL,
            d.coverage='OPEN' AND d.gap_flags=0 AND d.goal_counted_ms>=g.target_minutes*48000
            FROM wellbeing_preferences p JOIN wellbeing_days d ON d.user_id=p.user_id
            LEFT JOIN wellbeing_goals g ON g.id=d.goal_id WHERE p.enabled=1 AND d.usage_date=?""",
            arrayOf(day,day)).use { c ->
            if(!c.moveToFirst() || !ReminderPolicy.allowed(c.getInt(1)==1,notifying,c.getInt(5)==1,
                ReminderPolicy.quiet(minute,c.getInt(3),c.getInt(4)),c.getInt(6),c.getInt(2))) return null
            val kind=when {
                minute>=1080 && c.getInt(7)==1 -> "STREAK"
                minute>=720 && c.getInt(8)==1 -> "GOAL"
                else -> return null
            }
            val statement=db.compileStatement("INSERT OR IGNORE INTO wellbeing_reminders VALUES(?,?,?,?,?,NULL)")
            statement.use {
                it.bindString(1,c.getString(0));it.bindString(2,day);it.bindLong(3,c.getLong(6)+1)
                it.bindString(4,kind);it.bindLong(5,now)
                if(it.executeInsert()==-1L) null else kind
            }
        }
    }

    fun sent(day:String,kind:String)=exec("UPDATE wellbeing_reminders SET sent_at_ms=? WHERE usage_date=? AND kind=?",
        System.currentTimeMillis(),day,kind)

    fun parity(day:String):Triple<String,List<com.focusguard.app.domain.Span>,Long?> {
        val cp=checkpoint() ?: error("Tracking unavailable")
        var credited:Long?=null
        val summary=db.rawQuery("SELECT coverage,total_ms FROM wellbeing_days WHERE usage_date=? AND user_id=?",
            arrayOf(day,cp.user)).use { c ->
            if(c.moveToFirst()) credited=c.getLong(1)
            if(credited!=null) "${c.getString(0)} · credited ${measure(c.getLong(1))}" else "UNKNOWN"
        }
        var shield=0L
        var blocked=0L
        val protected=db.rawQuery("SELECT start_ms,end_ms,kind FROM wellbeing_sessions WHERE user_id=? AND usage_date=? AND kind!='USAGE' ORDER BY start_ms",
            arrayOf(cp.user,day)).use { c -> buildList {
            while(c.moveToNext()) {
                val span=com.focusguard.app.domain.Span(c.getLong(0),c.getLong(1))
                add(span)
                if(c.getString(2)=="SHIELD") shield+=span.end-span.start else blocked+=span.end-span.start
            }
        } }
        return Triple("""$summary
Shielded ${cp.shield.isNotEmpty()} · interactive ${cp.awake}
SHIELD ${measure(shield)}
BLOCKED ${measure(blocked)}""",protected,credited)
    }

    fun prepare(b:Batch) {
        val n=b.next
        val zone=ZoneId.of(n.zone)
        val today=time(n.wall,zone).toLocalDate()
        var day=time(b.start,zone).toLocalDate()
        while(day<=today) {
            val from=day.atStartOfDay(zone).toInstant().toEpochMilli()
            val until=day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
            if(until>from) {
                // A missing day first observed at noon must never acquire morning coverage.
                if(from<b.start) exec("""INSERT INTO wellbeing_gaps
                    SELECT ?,?,?,?,'EVENTS_MISSING' WHERE NOT EXISTS
                    (SELECT 1 FROM wellbeing_days WHERE user_id=? AND usage_date=?)""",
                    UUID.randomUUID().toString(),n.user,from,b.start,n.user,day.toString())
                val partial=b.prior.wall==0L || from<b.start || b.issue!=null
                exec("""INSERT OR IGNORE INTO wellbeing_days(user_id,usage_date,timezone,day_start_ms,day_end_ms,coverage,goal_id)
                    VALUES(?,?,?,?,?,?,(SELECT id FROM wellbeing_goals WHERE user_id=? AND effective_date<=?
                    ORDER BY effective_date DESC,revision DESC LIMIT 1))""",n.user,day.toString(),zone.id,from,until,
                    if(partial) "PARTIAL" else "OPEN",n.user,day.toString())
            }
            day=day.plusDays(1)
        }
    }

    fun write(b:Batch,slices:List<Slice>) {
        val zone=ZoneId.of(b.next.zone)
        val source=when { b.prior.wall==0L -> "IMPORTED"; b.issue!=null -> "RECOVERED"; else -> "LIVE" }
        for(s in slices) {
            if(s.start>=b.start) add(b.next.user,s,zone,b.labels.getValue(s.pkg),source)
            else {
                // Never replace a live, shielded, blocked or already-imported interval.
                val covered=db.rawQuery("""SELECT start_ms,end_ms FROM wellbeing_sessions
                    WHERE user_id=? AND start_ms>=? AND start_ms<? AND end_ms>? ORDER BY start_ms""",
                    arrayOf(b.next.user,(s.start-86400000L).toString(),s.end.toString(),s.start.toString())).use { c ->
                    buildList { while(c.moveToNext()) add(com.focusguard.app.domain.Span(c.getLong(0),c.getLong(1))) }
                }
                for(gap in com.focusguard.app.domain.Span(s.start,s.end).gaps(covered))
                    add(b.next.user,s.copy(start=gap.start,end=gap.end),zone,b.labels.getValue(s.pkg),"RECOVERED")
            }
        }
    }

    // Reprice only unfinalized days with opted-in rules. Study time stays
    // counted until a completed monotonic runtime proves the focus intervals.
    private fun price(user:String) {
        db.rawQuery("""SELECT d.usage_date,e.package_name,e.scope FROM wellbeing_days d
            JOIN wellbeing_goal_exclusions e ON e.goal_id=d.goal_id
            WHERE d.user_id=? AND d.finalized_at_ms IS NULL""",arrayOf(user)).use { rows ->
            val days=mutableSetOf<String>()
            while(rows.moveToNext()) {
                val day=rows.getString(0)
                val pkg=rows.getString(1)
                days.add(day)
                if(rows.getString(2)=="ESSENTIAL") {
                    exec("UPDATE wellbeing_hourly_apps SET goal_counted_ms=0 WHERE user_id=? AND usage_date=? AND package_name=?",user,day,pkg)
                } else {
                    exec("""WITH RECURSIVE phases(start,finish,step,remaining) AS (
                        SELECT s.started_at_utc_ms,s.started_at_utc_ms+s.focus_minutes*60000,
                        (s.focus_minutes+s.break_minutes)*60000,s.cycles
                        FROM study_sessions s JOIN study_session_runtime r ON r.session_id=s.id
                        JOIN study_session_apps a ON a.session_id=s.id
                        WHERE s.user_id=? AND a.app_ref=? AND s.timing_integrity='MONOTONIC'
                        AND s.status='COMPLETED' AND r.committed_focus_ms>=s.focus_minutes*s.cycles*60000
                        AND s.ended_at_utc_ms>=s.started_at_utc_ms+(s.focus_minutes*s.cycles+s.break_minutes*(s.cycles-1))*60000
                        UNION ALL SELECT start+step,finish+step,step,remaining-1 FROM phases WHERE remaining>1
                    )
                    UPDATE wellbeing_hourly_apps SET goal_counted_ms=max(0,foreground_ms-coalesce((
                        SELECT sum(min(w.end_ms,p.finish)-max(w.start_ms,p.start))
                        FROM wellbeing_sessions w JOIN phases p ON w.start_ms<p.finish AND w.end_ms>p.start
                        WHERE w.kind='USAGE' AND w.user_id=? AND w.usage_date=? AND w.package_name=?
                        AND cast(strftime('%H',w.start_ms/1000,'unixepoch','localtime') AS INTEGER)=wellbeing_hourly_apps.hour
                    ),0)) WHERE user_id=? AND usage_date=? AND package_name=?""",
                        user,pkg,user,day,pkg,user,day,pkg)
                }
                exec("""UPDATE wellbeing_daily_apps SET goal_counted_ms=coalesce((SELECT sum(goal_counted_ms)
                    FROM wellbeing_hourly_apps WHERE user_id=? AND usage_date=? AND package_name=?),foreground_ms)
                    WHERE user_id=? AND usage_date=? AND package_name=?""",user,day,pkg,user,day,pkg)
            }
            for(day in days) exec("""UPDATE wellbeing_days SET goal_counted_ms=coalesce((SELECT sum(goal_counted_ms)
                FROM wellbeing_daily_apps WHERE user_id=? AND usage_date=?),total_ms) WHERE user_id=? AND usage_date=?""",user,day,user,day)
        }
    }

    private fun refreshPartialCoverage(user:String,from:Long,through:Long) {
        val days=db.rawQuery("""SELECT usage_date,day_start_ms,day_end_ms FROM wellbeing_days
            WHERE user_id=? AND coverage='PARTIAL' AND day_start_ms<? AND day_end_ms>?""",
            arrayOf(user,through.toString(),from.toString())).use { c ->
            buildList { while(c.moveToNext()) add(Triple(c.getString(0),c.getLong(1),c.getLong(2))) }
        }
        for((date,start,end) in days) {
            val coveredThrough=minOf(end,through)
            if(coveredThrough<=start) continue
            val gaps=db.rawQuery("""SELECT start_ms,coalesce(end_ms,?) FROM wellbeing_gaps
                WHERE user_id=? AND start_ms<? AND (end_ms IS NULL OR end_ms>?) ORDER BY start_ms""",
                arrayOf(coveredThrough.toString(),user,coveredThrough.toString(),start.toString())).use { c ->
                buildList {
                    while(c.moveToNext())
                        add(com.focusguard.app.domain.Span(c.getLong(0),c.getLong(1)))
                }
            }
            val covered=WellbeingCoverage.covered(com.focusguard.app.domain.Span(start,coveredThrough),gaps)
            exec("UPDATE wellbeing_days SET covered_ms=? WHERE user_id=? AND usage_date=? AND coverage='PARTIAL'",
                covered,user,date)
        }
    }

    fun finish(b:Batch) {
        val n=b.next
        val zone=ZoneId.of(n.zone)
        val today=time(n.wall,zone).toLocalDate()
        if (b.issue!=null) {
            exec("UPDATE wellbeing_days SET coverage='PARTIAL',gap_flags=1,discipline_result=NULL WHERE user_id=? AND day_end_ms>? AND day_start_ms<=?",n.user,b.start,maxOf(n.wall,b.prior.wall))
            if(b.issue=="CLOCK_CHANGE" && b.prior.zone.isNotBlank()) {
                val previous=time(b.prior.wall,ZoneId.of(b.prior.zone)).toLocalDate()
                exec("UPDATE wellbeing_days SET coverage='PARTIAL',gap_flags=1,discipline_result=NULL WHERE user_id=? AND usage_date=?",
                    n.user,previous.toString())
            }
            if(n.wall>b.start) exec("INSERT INTO wellbeing_gaps VALUES(?,?,?,?,?)",
                UUID.randomUUID().toString(),n.user,b.start,n.wall,b.issue)
        }
        exec("""UPDATE wellbeing_days SET covered_ms=min(day_end_ms,?)-day_start_ms,
            coverage=CASE WHEN day_end_ms<=? THEN 'COMPLETE' ELSE 'OPEN' END
            WHERE user_id=? AND coverage='OPEN' AND day_start_ms<=?""",n.wall,n.wall,n.user,n.wall)
        refreshPartialCoverage(n.user,b.start,n.wall)
        exec("""INSERT OR REPLACE INTO wellbeing_tracking_state(singleton,last_reconciled_ms,last_committed_ms,
             last_elapsed_ms,boot_count,active_package,shielded,screen_interactive,timezone,session_start_ms,
             last_error_ms,last_error_code) VALUES(1,?,?,?,?,?,?,?,?,?,?,?)""",n.wall,n.wall,n.elapsed,n.boot,
             n.shield.ifEmpty { n.active },if(n.shield.isEmpty()) 0 else 1,if(b.awake) 1 else 0,
             n.zone,n.since,if(b.issue!=null) n.wall else null,b.issue)
        if(n.active.isNotEmpty()) exec("""UPDATE wellbeing_tracking_state SET active_session_id=(
            SELECT session_id FROM wellbeing_sessions WHERE user_id=? AND package_name=? AND end_ms=?
            ORDER BY start_ms DESC LIMIT 1) WHERE singleton=1""",n.user,n.active,n.wall)
        // Completed focus can qualify even if Today has not yet been opened.
        exec("""UPDATE wellbeing_days SET qualified_focus_ms=(SELECT max(r.committed_focus_ms)
            FROM study_sessions s JOIN study_session_runtime r ON s.id=r.session_id
            WHERE s.user_id=? AND s.status='COMPLETED' AND s.timing_integrity='MONOTONIC'
            AND r.committed_focus_ms>=300000 AND s.ended_at_utc_ms>=day_start_ms AND s.ended_at_utc_ms<day_end_ms
            AND s.ended_at_utc_ms<=?) WHERE usage_date=? AND user_id=? AND qualified_focus_ms IS NULL""",
            n.user,n.wall,today.toString(),n.user)
        price(n.user)
        if(b.prior.wall==0L || time(b.prior.wall,zone).toLocalDate()!=today) {
            val cut=WellbeingCoverage.cutoff(n.wall,zone)
            exec("DELETE FROM wellbeing_sessions WHERE end_ms<? AND session_id NOT IN (SELECT session_id FROM wellbeing_sessions WHERE end_ms>=?)",cut,cut)
            exec("DELETE FROM wellbeing_hourly_apps WHERE usage_date<?",today.minusDays(90).toString())
            exec("DELETE FROM wellbeing_daily_apps WHERE usage_date<?",today.minusDays(400).toString())
            exec("DELETE FROM wellbeing_gaps WHERE end_ms<?",n.wall-90*86400000L)
            exec("DELETE FROM wellbeing_days WHERE usage_date<?",today.minusDays(730).toString())
            exec("DELETE FROM wellbeing_reminders WHERE usage_date<?",today.minusDays(30).toString())
            exec("DELETE FROM wellbeing_suggestions WHERE resolved_at_ms<?",n.wall-90*86400000L)
        }
    }
}

object ReminderPolicy {
    fun quiet(now:Int,start:Int,end:Int) = if(start<end) now in start until end else now>=start || now<end
    fun allowed(enabled:Boolean,notifying:Boolean,study:Boolean,quiet:Boolean,count:Int,cap:Int)=
        enabled && notifying && !study && !quiet && count<minOf(cap,2)
}

internal fun measure(ms:Long)="$ms ms (${ms/60000} min)"
