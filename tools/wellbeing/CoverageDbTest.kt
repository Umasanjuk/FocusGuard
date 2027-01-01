package com.focusguard.app.wellbeing

import android.database.sqlite.SQLiteDatabase
import java.io.File
import java.sql.DriverManager
import java.time.*
import java.util.UUID
import org.junit.Assert.*
import org.junit.Test

/** Run from mobile with tools/wellbeing/run.ps1. The APK never includes the host adapter. */
class CoverageDbTest {
    private val user=UUID.randomUUID().toString()
    private val ny=ZoneId.of("America/New_York")
    private fun start(date:String)=LocalDate.parse(date).atStartOfDay(ny).toInstant().toEpochMilli()
    private val hour=3600000L

    private fun database(test:SQLiteDatabase.()->Unit) {
        DriverManager.getConnection("jdbc:sqlite::memory:").use { c ->
            val db=SQLiteDatabase(c)
            val sql=StringBuilder()
            for(line in File("assets/data/schema.sql").readLines().map { it.trim() }) {
                if(line.isEmpty() || line.startsWith("--")) continue
                sql.appendLine(line)
                if(if(sql.startsWith("CREATE TRIGGER")) line=="END;" else line.endsWith(";")) {
                    db.execSQL(sql.toString(),emptyArray())
                    sql.clear()
                }
            }
            check(sql.isEmpty())
            c.autoCommit=false
            db.execSQL("INSERT INTO user_profile(id,full_name,email,phone_number,age,protection_mode) VALUES(?,?,?,?,25,'COGNITIVE_FRICTION')",
                arrayOf(user,"sealed","sealed","sealed"))
            db.test()
            c.commit()
        }
    }
    private fun SQLiteDatabase.flush(from:Long,to:Long,issue:String?=null,zone:ZoneId=ny,usage:Boolean=false) {
        fun cp(at:Long,z:ZoneId)=Checkpoint(user,at,at,1,"","",z.id,at,true)
        val b=Batch(cp(from,ny),cp(to,zone),minOf(from,to),emptyList(),mapOf("test" to "Test"),issue,true)
        val store=WellbeingStore(this)
        store.prepare(b)
        if(usage) store.write(b,listOf(Slice("test",from,to)))
        store.finish(b)
    }
    private fun SQLiteDatabase.value(column:String)=rawQuery(
        "SELECT $column FROM wellbeing_days ORDER BY usage_date LIMIT 1",null).use {
            check(it.moveToFirst()); it.getString(0)
        }
    private fun duration(date:String,hours:Long)=database {
        val a=start(date)
        flush(a,a+hours*hour)
        assertEquals("COMPLETE",value("coverage"))
        assertEquals(hours*hour,value("covered_ms").toLong())
        assertEquals(hours*hour,value("day_end_ms-day_start_ms").toLong())
    }
    @Test fun spring()=duration("2026-03-08",23)
    @Test fun fall()=duration("2026-11-01",25)
    @Test fun ordinary()=duration("2026-03-02",24)
    @Test fun noonAndOverlap()=database {
        val a=start("2026-03-02")
        flush(a+12*hour,a+13*hour)
        assertEquals("PARTIAL",value("coverage"))
        assertEquals(hour,value("covered_ms").toLong())
        flush(a+13*hour,a+15*hour,"SERVICE_GAP")
        flush(a+14*hour,a+16*hour,"SERVICE_GAP")
        flush(a+16*hour,a+18*hour)
        assertEquals(3*hour,value("covered_ms").toLong())
    }
    @Test fun rewind()=database {
        val a=start("2026-03-02")
        flush(a,a+3*hour)
        flush(a+3*hour,a+hour,"CLOCK_CHANGE")
        assertEquals("PARTIAL",value("coverage"))
        assertEquals(hour,value("covered_ms").toLong())
    }
    @Test fun zoneAcrossMidnight()=database {
        val a=start("2026-03-02")
        flush(a,a+22*hour)
        flush(a+22*hour,a+23*hour,"CLOCK_CHANGE",ZoneId.of("Asia/Kolkata"))
        assertEquals("2",value("count(*)"))
        assertEquals("PARTIAL",value("min(coverage)"))
        assertEquals("PARTIAL",value("max(coverage)"))
    }
    @Test fun quarterHourRecoveryCannotManufactureCoverage() = database {
        val a = start("2026-03-02")
        flush(a,a+14844)
        repeat(4) { index ->
            val from = a+14844+index*900000L
            flush(from,from+900000,"SERVICE_GAP",usage=true)
        }
        assertEquals("14844",value("covered_ms"))
        assertEquals("3600000",value("total_ms"))
        assertEquals("PARTIAL",value("coverage"))
        assertEquals("0",value("count(discipline_result)"))
        assertEquals("0",value("(SELECT count(*) FROM wellbeing_rewards)"))
    }

    @Test fun overnightWithoutBindingRemainsPartial() = database {
        val a = start("2026-03-02")
        flush(a,a+hour)
        flush(a+hour,a+7*hour,"SERVICE_GAP")
        assertEquals(hour,value("covered_ms").toLong())
        assertEquals("0",value("total_ms"))
        assertEquals("PARTIAL",value("coverage"))
    }

    @Test fun lateReplayOnlyFillsHolesAndNeverHealsCoverage() = database {
        val a = LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val zone = ZoneId.systemDefault()
        flush(a,a+10000,zone=zone,usage=true)
        flush(a+10000,a+hour,"SERVICE_GAP",zone)
        val store = WellbeingStore(this)
        val cp = Checkpoint(user,a+hour,a+hour,1,"","",zone.id,a,true)
        val batch = Batch(cp,cp,a+hour,emptyList(),mapOf("test" to "Test"),null,true)
        repeat(3) {
            store.write(batch,listOf(Slice("test",a,a+10000),Slice("test",a+20000,a+40000)))
        }
        assertEquals("30000",value("total_ms"))
        assertEquals("10000",value("covered_ms"))
        val summary = store.monitoringSummary(a+hour)
        assertEquals(10000L,summary["liveMs"])
        assertEquals(20000L,summary["recoveredMs"])
        assertEquals(0L,summary["importedMs"])
        assertEquals(100.0/360,summary["coveragePercent"] as Double,0.000001)
        assertEquals("0",value("(SELECT count(*) FROM wellbeing_rewards)"))
    }
    @Test fun repeatBatch()=database {
        val a=start("2026-03-02")
        repeat(2) { flush(a,a+5000,usage=true) }
        assertEquals("5000",value("total_ms"))
        assertEquals("1",value("(SELECT sum(open_count) FROM wellbeing_daily_apps)"))
    }
}
