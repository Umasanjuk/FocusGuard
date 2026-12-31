package com.focusguard.app.overlay

import android.animation.ValueAnimator
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.os.Build
import android.view.Gravity
import android.view.WindowInsets
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import com.focusguard.app.R
import kotlin.math.roundToInt

internal enum class OverlayAction { PRIMARY, SECONDARY, OUTLINED, DESTRUCTIVE }

internal class OverlayStyle(private val ctx: Context, dark: Boolean) {
    val colors = OverlayPalette(dark)
    private val width = ctx.resources.configuration.screenWidthDp
    private fun dp(value: Int) = (value * ctx.resources.displayMetrics.density).roundToInt()

    @Suppress("DEPRECATION")
    fun panel() = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        val gutter = dp(OverlayDimensions.gutter(this@OverlayStyle.width))
        val vertical = dp(24)
        setPadding(gutter, vertical, gutter, vertical)
        setOnApplyWindowInsetsListener { view, insets ->
            if (Build.VERSION.SDK_INT >= 30) {
                val safe = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                view.setPadding(gutter + safe.left, vertical + safe.top, gutter + safe.right, vertical + safe.bottom)
            } else {
                view.setPadding(gutter + insets.systemWindowInsetLeft, vertical + insets.systemWindowInsetTop,
                    gutter + insets.systemWindowInsetRight, vertical + insets.systemWindowInsetBottom)
            }
            insets
        }
        // Rebuilt panels can enter an already attached overlay during a quiz.
        post { if (isAttachedToWindow) requestApplyInsets() }
    }

    private fun shape(fill: Int, border: Int? = null) = GradientDrawable().apply {
        cornerRadius = dp(OverlayDimensions.CONTROL_RADIUS).toFloat()
        setColor(fill)
        if (border != null) setStroke(dp(1), border)
    }

    fun label(panel: LinearLayout, copy: String, size: Int, shade: Int = colors.textPrimary,
              title: Boolean = false) = TextView(ctx).apply {
        text = copy
        gravity = Gravity.CENTER
        textSize = size.toFloat()
        setTextColor(shade)
        setPadding(0, dp(6), 0, dp(6))
        typeface = when {
            title -> Typeface.create(Typeface.SERIF, Typeface.BOLD)
            size <= 14 -> Typeface.create("sans-serif-medium", Typeface.NORMAL)
            else -> Typeface.SANS_SERIF
        }
        fontFeatureSettings = "tnum"
        panel.addView(this)
    }

    fun lockedBadge(panel: LinearLayout) {
        label(panel, "Locked", 14, colors.textSecondary).apply {
            val lock = requireNotNull(ctx.getDrawable(R.drawable.ic_overlay_lock)).mutate()
            lock.setTint(colors.accentIcon)
            setCompoundDrawablesRelativeWithIntrinsicBounds(lock, null, null, null)
            compoundDrawablePadding = dp(6)
            contentDescription = text
            background = shape(colors.surface)
            setPadding(dp(12), dp(6), dp(12), dp(6))
            layoutParams = LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(8) }
        }
    }

    fun notice(panel: LinearLayout, copy: String, size: Int, shade: Int) =
        label(panel, copy, size, shade).apply {
            background = shape(colors.raised)
            setPadding(dp(12), dp(12), dp(12), dp(12))
            layoutParams = LinearLayout.LayoutParams(-1, -2).apply { setMargins(0, dp(8), 0, dp(4)) }
        }

    fun button(panel: LinearLayout, copy: String, role: OverlayAction): Button {
        val primary = role == OverlayAction.PRIMARY
        val (fill, ink, pressed) = with(colors) {
            when (role) {
                OverlayAction.PRIMARY -> Triple(this.primary, onPrimary, primaryPressed)
                OverlayAction.SECONDARY -> Triple(secondaryContainer, onSecondaryContainer, secondaryPressed)
                OverlayAction.OUTLINED -> Triple(surface, this.primary, raised)
                OverlayAction.DESTRUCTIVE -> Triple(destructive, onDestructive, destructivePressed)
            }
        }
        val disabled = intArrayOf(-android.R.attr.state_enabled)
        val border = if (role == OverlayAction.OUTLINED) colors.focusRing else null
        return OverlayButton(ctx).apply {
            text = copy
            isAllCaps = false
            isSingleLine = false
            maxLines = Int.MAX_VALUE
            ellipsize = null
            gravity = Gravity.CENTER
            textSize = if (primary) 16f else 15f
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            fontFeatureSettings = "tnum"
            val compact = !primary || this@OverlayStyle.width <= 320
            minHeight = dp(if (compact) OverlayDimensions.TARGET else OverlayDimensions.BUTTON)
            minimumHeight = minHeight
            setPadding(dp(16), dp(10), dp(16), dp(10))
            stateListAnimator = null
            backgroundTintList = null
            background = StateListDrawable().apply {
                addState(disabled, shape(colors.highest))
                addState(intArrayOf(android.R.attr.state_pressed), shape(pressed, border))
                addState(intArrayOf(android.R.attr.state_focused), shape(fill, colors.focusRing))
                addState(intArrayOf(), shape(fill, border))
            }
            setTextColor(ColorStateList(arrayOf(disabled, intArrayOf()), intArrayOf(colors.onDisabled, ink)))
            restingElevation = if (primary) dp(2).toFloat() else 0f
            elevation = restingElevation
            panel.addView(this, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(12) })
        }
    }
}

// Only the drawing canvas contracts. Android hit testing and hold bounds stay unchanged.
private class OverlayButton(ctx: Context) : Button(ctx) {
    var restingElevation = 0f

    override fun drawableStateChanged() {
        super.drawableStateChanged()
        elevation = if (isEnabled && !isPressed) restingElevation else 0f
        invalidate()
    }

    override fun draw(canvas: Canvas) {
        if (!isEnabled || !isPressed || !ValueAnimator.areAnimatorsEnabled()) {
            super.draw(canvas)
            return
        }
        val save = canvas.save()
        canvas.scale(0.98f, 0.98f, width / 2f, height / 2f)
        super.draw(canvas)
        canvas.restoreToCount(save)
    }
}
