package com.focusguard.app

import com.focusguard.app.overlay.OverlayVisibility
import com.focusguard.app.overlay.studyRenderKey
import java.lang.ref.WeakReference
import org.junit.Assert.*
import org.junit.Test

class OverlayVisibilityTest {
    private class Window(var attached: Boolean)

    @Test fun onlyAnAttachedWindowSuppressesCelebrations() {
        val hook = OverlayVisibility<Window> { it.attached }
        assertFalse(hook.visible())
        val window = Window(false)
        val ref = WeakReference(window)
        hook.track(ref)
        assertFalse(hook.visible())
        window.attached = true
        assertTrue(hook.visible())
        window.attached = false
        assertFalse(hook.visible())
        window.attached = true
        assertTrue(hook.visible())
        ref.clear() // deterministic equivalent of collection
        assertFalse(hook.visible())
    }

    @Test fun detachedPreviousWindowCannotHideItsReplacement() {
        val hook = OverlayVisibility<Window> { it.attached }
        val old = Window(true)
        val next = Window(true)
        hook.track(WeakReference(old))
        hook.track(WeakReference(next))
        old.attached = false
        assertTrue(hook.visible())
        next.attached = false
        assertFalse(hook.visible())
    }

    @Test fun studyAppearanceInvalidatesCacheWithoutMovingShieldIdentity() {
        val key = studyRenderKey("s", "pkg", false, 1f)
        assertEquals(listOf("study", "s", "pkg"), key.take(3))
        assertEquals(key, studyRenderKey("s", "pkg", false, 1f))
        assertNotEquals(key, studyRenderKey("s", "pkg", true, 1f))
        assertNotEquals(key, studyRenderKey("s", "pkg", false, 1.5f))
        assertNotEquals(key, studyRenderKey("other", "pkg", false, 1f))
        assertNotEquals(key, studyRenderKey("s", "other", false, 1f))
    }
}
