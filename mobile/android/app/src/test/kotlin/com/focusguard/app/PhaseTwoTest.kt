package com.focusguard.app

import com.focusguard.app.study.StudyReadGate
import com.focusguard.app.study.StudyEffects
import com.focusguard.app.overlay.detachWindow
import com.focusguard.app.wellbeing.*
import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class PhaseTwoTest {
    @Test fun overflowProtectsBoundariesAndInflightHints() {
        val hints=HintBuffer()
        hints.offer(Observation(0,"",off=true))
        repeat(511) { hints.offer(Observation(it+1L,"app")) }
        val first=hints.snapshot()
        hints.offer(Observation(512,"browser",true))
        assertTrue(hints.snapshot().events.first().off)
        hints.ack(first)
        val second=hints.snapshot()
        assertTrue(second.overflow)
        assertEquals(true,second.events.single().shield)
        hints.ack(second)
        assertFalse(hints.snapshot().overflow)
    }
    @Test fun boundariesOutrankNewWindow() {
        val hints=HintBuffer()
        repeat(512) { hints.offer(Observation(it.toLong(),"",off=true)) }
        hints.offer(Observation(513,"app"))
        assertTrue(hints.snapshot().events.all { it.off })
        assertTrue(hints.snapshot().overflow)
    }
    @Test fun detachedEvenAfterRemovalThrows() {
        assertTrue(detachWindow({ error("already gone") },{false}))
        assertFalse(detachWindow({ error("busy") },{true}))
        assertFalse(detachWindow({},{true}))
    }
    @Test fun notificationRoutesNeverOpenSettings() {
        assertEquals("setup",notificationRoute(SETUP_ACTION))
        assertEquals("exit",notificationRoute(StudyEffects.EXIT))
        assertEquals("focus",notificationRoute(StudyEffects.RETURN))
        assertNull(notificationRoute("android.settings.ACCESSIBILITY_SETTINGS"))
    }
    @Test fun timeoutOrFailedCommitRetries() {
        assertFalse(maintenanceSucceeded(false,true))
        assertFalse(maintenanceSucceeded(true,false))
        assertTrue(maintenanceSucceeded(true,true))
    }
    @Test fun failedStudyReadPreservesEffectsUntilConfirmedEnd() {
        val gate=StudyReadGate()
        val delays=mutableListOf<Long>()
        var applied=0
        fun failedRead()=gate.resolve(Result.failure(IllegalStateException()),{ delays.add(it) },
            { "unknown" }, { applied++; "changed" })
        repeat(6) { assertEquals("unknown",failedRead()) }
        assertEquals(0,applied)
        assertEquals(listOf(500L,1500L,4000L),delays)
        gate.resolve(Result.success(null),{ fail("unexpected retry") },{ fail("unexpected failure") }) {
            assertNull(it)
            applied++
            Unit
        }
        assertEquals(1,applied)
        failedRead()
        assertEquals(500L,delays.last())
    }
    @Test fun sizeAndExif() {
        assertThrows(IllegalArgumentException::class.java) { PhotoLimits.size(33554433) }
        assertThrows(IllegalArgumentException::class.java) { PhotoLimits.size(0) }
        assertThrows(IllegalArgumentException::class.java) { PhotoLimits.sample(-1,-1) }
        assertEquals(4,PhotoLimits.sample(4000,3000))
        assertEquals(90,PhotoLimits.rotation(6))
        assertEquals(-90,PhotoLimits.rotation(8))
        assertEquals(180,PhotoLimits.rotation(3))
    }
    @Test fun cameraRestartAndExpiry() {
        val tmp=Files.createTempDirectory("focus-photo").toFile()
        try {
            val dir=CaptureCache(tmp).directory.apply { mkdirs() }
            File(dir,"source.img").createNewFile()
            val file=File(dir,"capture1.jpg").apply { createNewFile() }
            assertEquals(file,CaptureCache(tmp).clean())
            assertEquals(1,dir.listFiles()!!.size)
            assertNull(CaptureCache(tmp).clean(file.lastModified()+86400001L))
            assertFalse(file.exists())
        } finally { tmp.deleteRecursively() }
    }
    @Test fun interruptedEraseResumes() {
        val tmp=Files.createTempDirectory("focus-erase").toFile()
        try {
            val marker=File(tmp,"pending")
            for(fail in 0..3) {
                val data=mutableSetOf(0,1,2,3)
                assertThrows(IllegalStateException::class.java) {
                    Erasure(marker).run { repeat(4) { check(it!=fail); data.remove(it) } }
                }
                assertTrue(Erasure(marker).pending)
                Erasure(marker).run { repeat(4) { data.remove(it) } }
                assertFalse(Erasure(marker).pending)
                assertTrue(data.isEmpty())
            }
        } finally { tmp.deleteRecursively() }
    }
}
