package com.focusguard.app.overlay

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.*
import android.view.animation.AccelerateDecelerateInterpolator
import android.widget.*
import com.focusguard.app.data.Challenge
import com.focusguard.app.data.State
import com.focusguard.app.domain.Policy.Gate
import java.time.LocalTime

/** Owns only the app overlay window. Android system controls remain available. */
class LockOverlayManager(private val ctx: Context) {
    companion object {
        // Main-thread only. Do not retain the service or its window.
        private var attached = java.lang.ref.WeakReference<ScrollView>(null)
        fun hasOverlay() = attached.get()?.isAttachedToWindow == true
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

    fun hide() {
        if (root!=null) shield("",false)
        root?.let { runCatching { manager.removeViewImmediate(it) } }
        root = null
        iconPath = null
        rendered = null
        countdown = null
        pulse?.cancel()
        pulse = null
    }

    private fun halo(panel: LinearLayout, accent: Int) {
        val halo = FrameLayout(ctx)
        for ((size, opacity) in listOf(104 to 24, 80 to 48, 54 to 85, 24 to 255)) {
            val disk = View(ctx).apply {
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(accent)
                    alpha = opacity
                }
            }
            halo.addView(disk, FrameLayout.LayoutParams(dp(size), dp(size), Gravity.CENTER))
        }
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
        }
        if (visible && rendered == key) {
            countdown?.text = wait
            return true
        }
        countdown = null
        pulse?.cancel()
        pulse = null
        val bg = Color.parseColor(if (dark) "#152222" else "#FAF8F0")
        val ink = Color.parseColor(if (dark) "#F7F3E9" else "#162E2C")
        val accent = Color.parseColor(if (dark) "#C1DEC9" else "#245D4D")
        val muted = Color.parseColor(if (dark) "#B6C8C0" else "#455E57")
        val panel = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(28), dp(48), dp(28), dp(40))
        }
        fun text(copy: String, size: Int, shade: Int = ink, title: Boolean = false) =
            TextView(ctx).apply {
                text = copy
                gravity = Gravity.CENTER
                textSize = size.toFloat()
                setTextColor(shade)
                setPadding(0, dp(8), 0, dp(8))
                if (title) typeface = Typeface.SERIF
            }.also { panel.addView(it) }

        fun button(copy: String, filled: Boolean = false, press: () -> Unit) {
            val control = Button(ctx).apply {
                text = copy
                isAllCaps = false
                textSize = 18f
                minHeight = dp(56)
                setTextColor(if (filled) bg else ink)
                background = GradientDrawable().apply {
                    cornerRadius = dp(22).toFloat()
                    setColor(if (filled) accent else bg)
                    setStroke(dp(1), accent)
                }
                setPadding(dp(16), dp(12), dp(16), dp(12))
                setOnClickListener {
                    isEnabled = false
                    press()
                    postDelayed({ isEnabled = true }, 500)
                }
            }
            panel.addView(control, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(12) })
        }

        val image = ImageView(ctx).apply {
            val bitmap = iconPath?.let { android.graphics.BitmapFactory.decodeFile(it) }
            if (bitmap != null) setImageBitmap(bitmap) else setImageResource(android.R.drawable.sym_def_app_icon)
            colorFilter = android.graphics.ColorMatrixColorFilter(android.graphics.ColorMatrix().apply { setSaturation(0f) })
            contentDescription = "Locked · ${snapshot.label}"
        }
        panel.addView(image, LinearLayout.LayoutParams(dp(56),dp(56)))
        text("🔒  Locked", 15, muted)
        text("FOCUSGUARD     /     ${snapshot.label}", 15, accent).letterSpacing = 0.08f
        if (quiz != null) {
            val category = when (quiz.category) {
                "STUDY_NOTES" -> "Study notes"
                "GK" -> "General knowledge"
                "APTITUDE" -> "Quantitative aptitude"
                else -> "Logical reasoning"
            }
            text("$category   ·   ${state.lives} of 3 lives", 16, muted)
            text(quiz.prompt, 27, ink, true)
            quiz.options.forEachIndexed { i, option ->
                button("${"ABCD"[i]}    $option") { action(quiz.id, i+1) }
            }
        } else {
            halo(panel, accent)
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
            text(title, 35, ink, true)
            text(copy, if (state.gate == Gate.CALM) 22 else 19, muted)
            when (state.gate) {
                Gate.WAIT -> countdown = text(wait, 20, accent)
                Gate.CALM -> text("Every 20 minutes, look 20 feet away for 20 seconds.", 21, accent)
                Gate.CHALLENGE -> text("A correct answer adds ${snapshot.extension} minutes.", 17, accent)
                else -> Unit
            }
            explanation?.let { text(it, 16, accent) }
        }
        button("Return home", true) {
            runCatching {
                ctx.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }.onFailure { hide() }
        }
        if (quiz == null && state.gate == Gate.CHALLENGE)
            button("Request Extension") { action("", 0) }

        button("Open App Info", press = appInfo)

        return attach(panel, bg, key)
    }

    fun showStudy(pkg: String, session: String, subject: String, back: () -> Unit, exit: () -> Unit): Boolean {
        val key = listOf("study",session,pkg)
        if (visible && rendered == key) return true
        hide()
        failure = null
        val panel = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(28), dp(36), dp(28), dp(36))
        }
        val ivory = Color.parseColor("#FAF8F0")
        val sage = Color.parseColor("#C1DEC9")
        halo(panel, sage)
        fun label(copy: String, size: Int) {
            panel.addView(TextView(ctx).apply {
                text = copy
                textSize = size.toFloat()
                gravity = Gravity.CENTER
                setTextColor(ivory)
                setPadding(0, dp(10), 0, dp(10))
            })
        }
        label("FOCUSGUARD    /    STUDY",14)
        label(subject,32)
        label("This app is outside your Study Apps. Take a breath and return to your session.",18)
        fun control(copy: String) = Button(ctx).apply {
            isAllCaps = false
            text = copy
            textSize = 18f
            minHeight = dp(56)
            setTextColor(Color.parseColor("#162E2C"))
            background = GradientDrawable().apply { setColor(sage); cornerRadius = dp(20).toFloat() }
            panel.addView(this, LinearLayout.LayoutParams(-1,-2).apply { topMargin = dp(14) })
        }
        control("Return to Study").setOnClickListener { back() }
        val hold = control("Hold 3 seconds to exit")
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
        hold.setOnClickListener { back() } // Accessible tap opens Flutter's exit confirmation path.
        return attach(panel,Color.parseColor("#152222"),key)
    }

    private fun attach(panel: LinearLayout, bg: Int, key: List<Any?>): Boolean {
        val view = root ?: ScrollView(ctx).apply {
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
                attached = java.lang.ref.WeakReference(view)
                shield(key[if(key.first()=="study") 2 else 0] as String,true)
            }
            rendered = key
            pulse?.start()
            panel.alpha = 0.7f
            panel.animate().alpha(1f).setDuration(220).start()
            true
        }.getOrElse { failure = "WindowManager " + it.javaClass.simpleName; hide(); false }
    }
}
