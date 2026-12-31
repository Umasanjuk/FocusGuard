package com.focusguard.app.overlay

/** Opaque ARGB values matching Flutter AppColors. No Flutter engine required. */
internal class OverlayPalette(private val dark: Boolean) {
    private fun tone(light: Long, night: Long) = (if (dark) night else light).toInt()

    val background = tone(0xFFF8FAFC, 0xFF0B1120)
    val surface = tone(0xFFFFFFFF, 0xFF111B30)
    val raised = tone(0xFFF1F5F9, 0xFF19253B)
    val highest = tone(0xFFE2E8F0, 0xFF29354B)
    val primary = tone(0xFF4F46E5, 0xFF818CF8)
    val onPrimary = tone(0xFFFFFFFF, 0xFF0B1120)
    val primaryPressed = tone(0xFF4338CA, 0xFF99A5FF)
    val secondaryContainer = tone(0xFFE0E7FF, 0xFF252F55)
    val onSecondaryContainer = tone(0xFF3730A3, 0xFFE0E7FF)
    val secondaryPressed = tone(0xFFCBD5FF, 0xFF323F6B)
    val textPrimary = tone(0xFF0F172A, 0xFFF1F5F9)
    val textSecondary = tone(0xFF52627A, 0xFFB6C4D8)
    val focusRing = tone(0xFF4F46E5, 0xFFA5B4FC)
    val accentIcon = tone(0xFF0D9488, 0xFF5EEAD4)
    val accentStrong = tone(0xFF0F766E, 0xFF2DD4BF)
    val onAccent = tone(0xFFFFFFFF, 0xFF0B1120)
    val warning = tone(0xFFB45309, 0xFFFBBF24)
    val errorStrong = tone(0xFFB91C1C, 0xFFFECACA)
    val destructive = tone(0xFFFEE2E2, 0xFF451E2A)
    val onDestructive = tone(0xFF991B1B, 0xFFFECACA)
    val destructivePressed = tone(0xFFFED1D1, 0xFF582636)
    val onDisabled = tone(0xFF475569, 0xFFB6C4D8)
}

internal object OverlayDimensions {
    const val CONTROL_RADIUS = 16
    const val TARGET = 48
    const val BUTTON = 54

    fun gutter(widthDp: Int) = when {
        widthDp <= 320 -> 16
        widthDp <= 360 -> 20
        else -> 24
    }
}
