package com.focusguard.app

import com.focusguard.app.overlay.OverlayDimensions
import com.focusguard.app.overlay.OverlayPalette
import java.io.File
import kotlin.math.pow
import org.junit.Assert.*
import org.junit.Test

class OverlayPaletteTest {
    @Test fun nativeColorsMatchFlutterInBothThemes() {
        val source = generateSequence(File(requireNotNull(System.getProperty("user.dir")))) { it.parentFile }
            .map { File(it, "lib/core/theme/app_colors.dart") }.first { it.isFile }.readText()
        val tones = Regex("""Color get (\w+) => _tone\(0xff(\w{6}), 0xff(\w{6})\)""")
            .findAll(source).associate { it.groupValues[1] to it.groupValues.drop(2) }
        for ((index, dark) in listOf(false, true).withIndex()) {
            val palette = OverlayPalette(dark)
            val roles = mapOf(
                "background" to palette.background,
                "surface" to palette.surface,
                "raised" to palette.raised,
                "highest" to palette.highest,
                "primary" to palette.primary,
                "onPrimary" to palette.onPrimary,
                "primaryPressed" to palette.primaryPressed,
                "secondaryContainer" to palette.secondaryContainer,
                "onSecondaryContainer" to palette.onSecondaryContainer,
                "secondaryPressed" to palette.secondaryPressed,
                "textPrimary" to palette.textPrimary,
                "textSecondary" to palette.textSecondary,
                "focusRing" to palette.focusRing,
                "accentIcon" to palette.accentIcon,
                "accentStrong" to palette.accentStrong,
                "onAccent" to palette.onAccent,
                "warning" to palette.warning,
                "errorStrong" to palette.errorStrong,
                "destructive" to palette.destructive,
                "onDestructive" to palette.onDestructive,
                "destructivePressed" to palette.destructivePressed,
                "onDisabled" to palette.onDisabled,
            )
            for ((name, actual) in roles) {
                val expected = ("ff" + tones.getValue(name)[index]).toLong(16).toInt()
                assertEquals("$name dark=$dark", expected, actual)
            }
        }
    }

    private fun luminance(color: Int): Double {
        fun channel(shift: Int): Double {
            val c = ((color ushr shift) and 255) / 255.0
            return if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private fun contrast(ink: Int, fill: Int): Double {
        val a = luminance(ink)
        val b = luminance(fill)
        return (maxOf(a,b) + 0.05) / (minOf(a,b) + 0.05)
    }

    @Test fun normalPressedDisabledAndSemanticTextMeetAA() {
        for (dark in listOf(false,true)) with(OverlayPalette(dark)) {
            val pairs = listOf(
                textPrimary to background, textSecondary to background, textSecondary to surface,
                primary to background, primary to surface, primary to raised,
                warning to raised, errorStrong to background, accentStrong to raised,
                onPrimary to primary, onPrimary to primaryPressed,
                onSecondaryContainer to secondaryContainer, onSecondaryContainer to secondaryPressed,
                onDestructive to destructive, onDestructive to destructivePressed,
                onDisabled to highest, onAccent to accentStrong
            )
            val minimum = pairs.minOf { contrast(it.first, it.second) }
            println("Text minimum dark=$dark ratio=$minimum")
            assertTrue("Text dark=$dark ratio=$minimum", minimum >= 4.5)
        }
    }

    @Test fun vectorLockHaloAndOutlineMeetGraphicalContrast() {
        for (dark in listOf(false,true)) with(OverlayPalette(dark)) {
            val minimum = minOf(contrast(accentIcon, surface), contrast(onPrimary, primary),
                contrast(focusRing, background), contrast(focusRing, raised))
            println("Graphical minimum dark=$dark ratio=$minimum")
            assertTrue("Graphic dark=$dark ratio=$minimum", minimum >= 3.0)
        }
    }

    @Test fun controlAndGutterBreakpointsMatchStep4D() {
        assertEquals(listOf(16, 16, 20, 20, 24),
            listOf(280,320,321,360,361).map(OverlayDimensions::gutter))
        assertEquals(16, OverlayDimensions.CONTROL_RADIUS)
        assertEquals(48, OverlayDimensions.TARGET)
        assertEquals(54, OverlayDimensions.BUTTON)
    }
}
