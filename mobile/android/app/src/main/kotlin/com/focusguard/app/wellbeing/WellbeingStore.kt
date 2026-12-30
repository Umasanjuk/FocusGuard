package com.focusguard.app.wellbeing

import android.database.sqlite.SQLiteDatabase
import java.time.*
import java.util.UUID

data class Checkpoint(val user: String, val wall: Long, val elapsed: Long, val boot: Long,
                      val active: String, val shield: String, val zone: String, val since: Long, val awake:Boolean)
data class Batch(val prior: Checkpoint, val next: Checkpoint, val start: Long, val slices: List<Slice>,
                 val labels: Map<String,String>, val issue: String?, val awake: Boolean)

class WellbeingStore(private val db: SQLiteDatabase) {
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

    fun prepare(b:Batch) {
        val n=b.next
        val zone=ZoneId.of(n.zone)
        val today=time(n.wall,zone).toLocalDate()
        var day=time(b.start,zone).toLocalDate()
        while(day<=today) {
            val from=day.atStartOfDay(zone).toInstant().toEpochMilli()
            val until=day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
            if(until>from) {
                val partial=b.prior.wall==0L || from<b.start && b.prior.wall!=b.start || b.issue!=null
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
        for(s in slices) add(b.next.user,s,zone,b.labels.getValue(s.pkg),source)
    }

    fun finish(b:Batch) {
        val n=b.next
        val zone=ZoneId.of(n.zone)
        val today=time(n.wall,zone).toLocalDate()
        if (b.issue!=null) {
            exec("UPDATE wellbeing_days SET coverage='PARTIAL',gap_flags=1 WHERE day_end_ms>? AND day_start_ms<=?",b.start,n.wall)
            if(n.wall>b.start) exec("INSERT INTO wellbeing_gaps VALUES(?,?,?,?,?)",
                UUID.randomUUID().toString(),n.user,b.start,n.wall,b.issue)
        }
        exec("""UPDATE wellbeing_days SET covered_ms=min(day_end_ms,?)-day_start_ms,
            coverage=CASE WHEN day_end_ms<=? THEN 'COMPLETE' ELSE 'OPEN' END
            WHERE coverage='OPEN' AND day_start_ms<=?""",n.wall,n.wall,n.wall)
        exec("""INSERT OR REPLACE INTO wellbeing_tracking_state(singleton,last_reconciled_ms,last_committed_ms,
             last_elapsed_ms,boot_count,active_package,shielded,screen_interactive,timezone,session_start_ms,
             last_error_ms,last_error_code) VALUES(1,?,?,?,?,?,?,?,?,?,?,?)""",n.wall,n.wall,n.elapsed,n.boot,
             n.shield.ifEmpty { n.active },if(n.shield.isEmpty()) 0 else 1,if(b.awake) 1 else 0,
             n.zone,n.since,if(b.issue!=null) n.wall else null,b.issue)
        if(n.active.isNotEmpty()) exec("""UPDATE wellbeing_tracking_state SET active_session_id=(
            SELECT session_id FROM wellbeing_sessions WHERE user_id=? AND package_name=? AND end_ms=?
            ORDER BY start_ms DESC LIMIT 1) WHERE singleton=1""",n.user,n.active,n.wall)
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
