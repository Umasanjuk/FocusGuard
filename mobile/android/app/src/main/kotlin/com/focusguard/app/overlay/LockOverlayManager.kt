package com.focusguard.app.overlay

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.view.*
import android.view.animation.AccelerateDecelerateInterpolator
import android.widget.*
import com.focusguard.app.data.Challenge
import com.focusguard.app.data.State
import com.focusguard.app.domain.Policy.Gate
import com.focusguard.app.R
import java.lang.ref.WeakReference
import java.time.LocalTime

/** A detached view may remain strongly reachable while Android drains callbacks. */
internal class OverlayVisibility<T : Any>(private val isAttached: (T) -> Boolean) {
    private var current = WeakReference<T>(null)
    fun track(view: WeakReference<T>) { current = view }
    fun visible() = current.get()?.let(isAttached) == true
}

internal fun detachWindow(remove:()->Unit, attached:()->Boolean):Boolean {
    try { remove() } catch (_:RuntimeException) { /* Check actual attachment below. */ }
    return !attached()
}

// The first three fields identify the shielded session in attach().
internal fun studyRenderKey(session: String, pkg: String, dark: Boolean, fontScale: Float) =
    listOf("study", session, pkg, dark, fontScale)

/** Owns only the app overlay window. Android system controls remain available. */
class LockOverlayManager(private val ctx: Context) {
    companion object {
        // Main-thread only. Do not retain the service or its window.
        private val attached = OverlayVisibility<ScrollView> { it.isAttachedToWindow }
        fun hasOverlay() = attached.visible()
    }
    private var iconPath: String? = null
    private val manager = requireNotNull(ctx.getSystemService(WindowManager::class.java))
    private var root: ScrollView? = null
    private var pulse: ObjectAnimator? = null
    private var rendered: List<Any?>? = null
    private var countdown: TextView? = null
    val visible get() = root?.isAttachedToWindow == true
    var failure: String? = null
        private set

    private fun dp(n: Int) = (ctx.resources.displayMetrics.density * n).toInt()

    private fun shield(pkg:String,visible:Boolean) {
        val app=ctx.applicationContext as? com.focusguard.app.FocusApplication ?: return
        val hint=com.focusguard.app.wellbeing.Observation(System.currentTimeMillis(),pkg,visible)
        app.worker.post { app.wellbeing.observe(hint) }
    }

    private var removalGeneration=0L
    fun hide() {
        val view=root ?: return
        val ticket=++removalGeneration
        fun remove(attempt:Int) {
            if (ticket!=removalGeneration || view!==root) return
            if (!detachWindow({ manager.removeViewImmediate(view) }, { view.isAttachedToWindow || view.parent!=null })) {
                failure="Overlay still attached"
                if(attempt<3) android.os.Handler(ctx.mainLooper).postDelayed({ remove(attempt+1) },100L shl attempt)
            } else detached(view)
        }
        remove(0)
    }

    private fun detached(view:ScrollView) {
        if(root!==view) return
        root=null
        shield("",false)
        iconPath=null
        rendered=null
        countdown=null
        pulse?.cancel()
        pulse=null
    }

    private fun halo(panel: LinearLayout, colors: OverlayPalette) {
        val halo = FrameLayout(ctx)
        for ((size, opacity) in listOf(104 to 24, 80 to 48, 54 to 85, 24 to 255)) {
            val disk = View(ctx).apply {
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(colors.primary)
                    alpha = opacity
                }
            }
            halo.addView(disk, FrameLayout.LayoutParams(dp(size), dp(size), Gravity.CENTER))
        }
        halo.addView(ImageView(ctx).apply {
            setImageResource(R.drawable.ic_overlay_lock)
            setColorFilter(colors.onPrimary)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, FrameLayout.LayoutParams(dp(16), dp(16), Gravity.CENTER))
        panel.addView(halo, LinearLayout.LayoutParams(dp(108), dp(108)).apply {
            topMargin = dp(20)
            bottomMargin = dp(20)
        })
        if (ValueAnimator.areAnimatorsEnabled()) {
            pulse = ObjectAnimator.ofFloat(halo, View.SCALE_X, 0.76f, 1f).apply {
                addUpdateListener { halo.scaleY = it.animatedValue as Float }
                duration = 4000L
                repeatCount = ValueAnimator.INFINITE
                repeatMode = ValueAnimator.REVERSE
                interpolator = AccelerateDecelerateInterpolator()
            }
        }
    }

    fun show(
        pkg: String, icon: String?, snapshot: State, quiz: Challenge?, explanation: String?,
        appInfo: () -> Unit,
        action: (String, Int) -> Unit,
    ): Boolean {
        val state = snapshot.verdict
        val config = ctx.resources.configuration
        val dark = (config.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val night = snapshot.bedtime || LocalTime.now().hour.let { it >= 21 || it < 6 }
        if (icon != null) iconPath = icon
        val key = listOf(pkg, snapshot.label, state.gate, state.lives, quiz?.id,
            dark, explanation, snapshot.extension, night, config.fontScale)
        val wait = "Try again in ${(state.waitMs + 999)/1000} seconds"
        failure = null
        if (root != null && !visible) {
            failure = "Detached cached window"
            hide()
            if(root!=null) return false
        }
        removalGeneration++
        if (visible && rendered == key) {
            countdown?.text = wait
            return true
        }
        countdown = null
        pulse?.cancel()
        pulse = null
        val style = OverlayStyle(ctx, dark)
        val colors = style.colors
        val panel = style.panel()
        fun button(copy: String, role: OverlayAction = OverlayAction.SECONDARY, press: () -> Unit) {
            style.button(panel, copy, role).apply {
                setOnClickListener {
                    isEnabled = false
                    press()
                    postDelayed({ isEnabled = true }, 500)
                }
            }
        }

        val image = ImageView(ctx).apply {
            val bitmap = iconPath?.let { android.graphics.BitmapFactory.decodeFile(it) }
            if (bitmap != null) setImageBitmap(bitmap) else setImageResource(android.R.drawable.sym_def_app_icon)
            colorFilter = android.graphics.ColorMatrixColorFilter(android.graphics.ColorMatrix().apply { setSaturation(0f) })
            contentDescription = "Locked · ${snapshot.label}"
        }
        panel.addView(image, LinearLayout.LayoutParams(dp(56),dp(56)))
        style.lockedBadge(panel)
        style.label(panel, "FOCUSGUARD     /     ${snapshot.label}", 13, colors.primary).letterSpacing = 0.08f
        if (quiz != null) {
            val category = when (quiz.category) {
                "STUDY_NOTES" -> "Study notes"
                "GK" -> "General knowledge"
                "APTITUDE" -> "Quantitative aptitude"
                else -> "Logical reasoning"
            }
            style.label(panel, "$category   ·   ${state.lives} of 3 lives", 16, colors.textSecondary)
            style.label(panel, quiz.prompt, 26, title = true)
            quiz.options.forEachIndexed { i, option ->
                button("${"ABCD"[i]}    $option") { action(quiz.id, i+1) }
            }
        } else {
            halo(panel, colors)
            val (title, copy) = when (state.gate) {
                Gate.STUDY -> "Time to focus" to "Your study window is active. Return when it ends."
                Gate.CALM -> if (night)
                    "Time to wind down" to "Your limit is complete. Set the phone aside for a quiet end to the day."
                    else "Let your eyes rest" to "Your daily limit is complete. Come back tomorrow."
                Gate.EXHAUSTED -> "A fresh start tomorrow" to
                    "Your three lives are used. This app is paused until midnight."
                Gate.WAIT -> "Take a breath" to "That answer was incorrect. ${state.lives} of 3 lives left."
                else -> "A moment to pause" to
                    "Your daily limit is complete. You have ${state.lives} of 3 lives left."
            }
            style.label(panel, title, 32, title = true)
            style.label(panel, copy, if (state.gate == Gate.CALM) 21 else 17,
                if (state.gate == Gate.EXHAUSTED) colors.errorStrong else colors.textSecondary)
            when (state.gate) {
                Gate.WAIT -> countdown = style.notice(panel, wait, 20, colors.warning)
                Gate.CALM -> style.notice(panel, "Every 20 minutes, look 20 feet away for 20 seconds.", 20, colors.accentStrong)
                Gate.CHALLENGE -> style.notice(panel, "A correct answer adds ${snapshot.extension} minutes.", 16, colors.accentStrong)
                else -> Unit
            }
            explanation?.let { style.label(panel, it, 16, colors.errorStrong) }
        }
        button("Return home", OverlayAction.PRIMARY) {
            runCatching {
                ctx.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }.onFailure { hide() }
        }
        if (quiz == null && state.gate == Gate.CHALLENGE)
            button("Request Extension") { action("", 0) }

        button("Open App Info", OverlayAction.OUTLINED, press = appInfo)

        return attach(panel, colors.background, key)
    }

    fun showStudy(pkg: String, session: String, subject: String, back: () -> Unit, confirmExit: () -> Unit, exit: () -> Unit): Boolean {
        val config = ctx.resources.configuration
        val dark = (config.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val key = studyRenderKey(session, pkg, dark, config.fontScale)
        removalGeneration++
        if (visible && rendered == key) return true
        hide()
        if(root!=null) return false
        failure = null
        val style = OverlayStyle(ctx, dark)
        val colors = style.colors
        val panel = style.panel()
        halo(panel, colors)
        style.label(panel, "FOCUSGUARD    /    STUDY", 14, colors.primary).letterSpacing = 0.08f
        style.label(panel, subject, 32, title = true)
        style.label(panel, "This app is outside your Study Apps. Take a breath and return to your session.",
            18, colors.textSecondary)
        style.button(panel, "Return to Study", OverlayAction.PRIMARY).setOnClickListener { back() }
        val hold = style.button(panel, "Hold 3 seconds to exit", OverlayAction.DESTRUCTIVE)
        val confirm = Runnable {
            if (hold.isAttachedToWindow && hold.isPressed && rendered == key) exit()
        }
        hold.setOnTouchListener { v, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    v.isPressed = true
                    v.postDelayed(confirm,3000)
                }
                MotionEvent.ACTION_MOVE -> if (event.x < 0 || event.y < 0 ||
                    event.x >= v.width || event.y >= v.height) {
                    v.isPressed = false
                    v.removeCallbacks(confirm)
                }
                else -> {
                    v.isPressed = false
                    v.removeCallbacks(confirm)
                }
            }
            true
        }
        hold.setOnClickListener { confirmExit() } // Accessible tap opens Flutter's exit confirmation path.
        return attach(panel, colors.background, key)
    }

    private fun attach(panel: LinearLayout, bg: Int, key: List<Any?>): Boolean {
        val view = root ?: ScrollView(ctx).apply {
            addOnAttachStateChangeListener(object:View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v:View) = Unit
                override fun onViewDetachedFromWindow(v:View) { detached(v as ScrollView) }
            })
            isFillViewport = true
            isClickable = true
        }
        view.removeAllViews()
        view.setBackgroundColor(bg)
        view.addView(panel)
        view.scrollTo(0, 0)
        return runCatching {
            if (!visible) {
                val params = WindowManager.LayoutParams(-1, -1,
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE, PixelFormat.OPAQUE)
                manager.addView(view, params)
                root = view
                attached.track(WeakReference(view))
                shield(key[if(key.first()=="study") 2 else 0] as String,true)
            }
            rendered = key
            pulse?.start()
            if (ValueAnimator.areAnimatorsEnabled()) {
                panel.alpha = 0.7f
                panel.animate().alpha(1f).setDuration(220).start()
            } else {
                panel.alpha = 1f
            }
            true
        }.getOrElse { failure = "WindowManager " + it.javaClass.simpleName; hide(); false }
    }
}
