package com.focusguard.app.services

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.os.SystemClock
import com.focusguard.app.domain.WindowSequence
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.os.Build
import android.util.Log
import com.focusguard.app.domain.Tracking
import com.focusguard.app.domain.RetryBudget
import android.view.accessibility.AccessibilityEvent
import android.widget.Toast
import com.focusguard.app.FocusApplication
import com.focusguard.app.ClockSample
import com.focusguard.app.data.Challenge
import com.focusguard.app.data.State
import com.focusguard.app.domain.Policy.Gate
import com.focusguard.app.overlay.LockOverlayManager
import com.focusguard.app.wellbeing.Observation
import com.focusguard.app.receivers.MidnightResetReceiver

/** Window events provide package transitions only. No reads of nodes, text or gestures. */
class AppMonitorAccessibilityService : AccessibilityService() {
    companion object {
        @Volatile var connected = false
            private set
    }

    private val host get() = application as FocusApplication
    private val overlay by lazy { LockOverlayManager(this) }
    private val tracker = UsageTrackingService()
    private var shielded = false
    private val windowsInOrder = WindowSequence()
    @Volatile private var generation = 0L
    // Worker-only session state.
    @Volatile private var active = ""
    private val studyEntry = com.focusguard.app.study.StudyEntry()
    private var liveStart = 0L
    private var daily = false
    private var owner = 0L
    private val invalidate: () -> Unit = {
        if (connected) reconcile(generation, true)
    }
    private var lastGate: Gate? = null
    private var challenge: Challenge? = null
    private var feedback: String? = null
    private var nextBreak = 0L
    private var bedtimeShown = false
    private val tick = Runnable { evaluate(generation) }
    private val retries = mutableMapOf<String, RetryBudget>()
    private var pendingSwitch: (() -> Unit)? = null
    private var keyboard = ""
    private var verifyPending = false
    private val verify = Runnable {
        verifyPending = false
        reconcile(generation, false)
    }
    private val watchdog = object : Runnable {
        override fun run() {
            if (!connected) return
            reconcile(generation, false)
            host.ui.postDelayed(this, Tracking.RECONCILE)
        }
    }
    private val receiver = MidnightResetReceiver { action ->
        if (action in setOf(Intent.ACTION_SCREEN_OFF, Intent.ACTION_SHUTDOWN,
                Intent.ACTION_SCREEN_ON, Intent.ACTION_USER_PRESENT)) {
            record("Screen", action.substringAfterLast('.'))
        }
        when (action) {
            Intent.ACTION_SCREEN_OFF, Intent.ACTION_SHUTDOWN -> switchTo("", true)
            Intent.ACTION_USER_PRESENT, Intent.ACTION_SCREEN_ON -> if (Device.unlocked(this)) {
                host.worker.post { host.wellbeing.request() }
                host.worker.post {
                    runCatching { host.store.boundary(System.currentTimeMillis(), true) }
                        .onFailure { report("unlock", it) }
                }
                reconcile(generation, true)
            }
            else -> {
                val token = generation
                host.worker.post { runCatching { host.enforcement.changed(host.store) }; evaluate(token) }
            }
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        if (host.invalidation.listener === invalidate) return
        windowsInOrder.reset(0)
        connected = true
        host.protection.connect()
        host.worker.post { host.wellbeing.monitoring(true) }
        owner = host.protection.generation
        host.invalidation.listener = invalidate
        record("Service","Bound")
        host.worker.post {
            host.protection.exits()
            host.protection.schedule()
        }
        keyboard = Device.keyboard(this)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, receiver.filter, RECEIVER_NOT_EXPORTED)
        else registerReceiver(receiver, receiver.filter)
        reconcile(generation, true)
        host.ui.postDelayed(watchdog, Tracking.RECONCILE)
    }

    private fun record(kind: String, reason: String, pkg: String = "") {
        val id = owner
        val at = System.currentTimeMillis()
        host.worker.post { host.diagnostics.event(kind,reason,pkg,id,at) }
    }

    private fun report(stage: String, error: Throwable) {
        val code = "$stage: ${error.javaClass.simpleName}"
        Log.w("FocusGuard", code)
        record("Failure",code)
        host.protection.gap(code)
        runCatching { host.store.failure(code) }
    }

    private fun retry(token: Long, stage: String, error: Throwable, task: () -> Unit) {
        report(stage, error)
        if (token != generation || !connected) return
        retries.getOrPut(stage) { RetryBudget() }.schedule({ delay, action ->
            host.worker.postDelayed({ if (token == generation && connected) action() }, delay)
        }, task)
    }

    private fun reconcile(token: Long, full: Boolean) {
        host.worker.post {
            if (token != generation || !connected) return@post
            runCatching {
                pendingSwitch?.let { it(); return@post }
                val store = host.store
                // Exclude verified shield time before replay. For ordinary use let the
                // Android pause/switch timestamp close the interval before the live flush.
                if (shielded && active.isNotEmpty() && Device.unlocked(this)) tracker.flush(store, store.now())
                val revision = windowsInOrder.revision
                val evidence = UsageTrackingService.recover(this, store, active, full)
                retries.remove("recovery")
                host.enforcement.changed(store)
                val started = if (daily) store.snapshot().start else liveStart
                // A UsageEvents snapshot may still end at the previous launcher resume.
                // It cannot displace a newer live observation without evidence of a handoff.
                val candidate = evidence.foreground?.takeIf {
                    active.isEmpty() || it == active || evidence.resumedAt >= started ||
                        (evidence.exited == active && evidence.exitAt >= started)
                }
                val next = when {
                    !Device.unlocked(this) -> ""
                    candidate != null && (store.tracks(candidate) ||
                        host.enforcement.studyBlock(store,candidate) != null) && Device.safe(this,candidate) -> candidate
                    (evidence.exited == active && evidence.exitAt >= started) || candidate != null -> ""
                    else -> active
                }
                if (next != active) {
                    val previous = active
                    val recovered = previous.takeIf { it.isNotEmpty() && !shielded && evidence.exitAt >= started }
                    host.ui.post applyEvidence@{
                        if (token != generation || !connected) return@applyEvidence
                        // A newer app window can arrive while Android is answering the query.
                        if (revision != windowsInOrder.revision) {
                            verifySoon()
                            return@applyEvidence
                        }
                        record("Exit","Authoritative · usage events → ${candidate ?: "idle"}",previous)
                        switchTo(next, recovered = recovered)
                    }
                } else if (active.isNotEmpty()) evaluate(token)
                else {
                    store.atomic { store.session("", store.now(), Device.unlocked(this), false) }
                    if (token == generation && connected) host.protection.pulse(false,owner)
                    retries.remove("heartbeat")
                }
            }.onFailure { retry(token, "recovery", it) { reconcile(token, full) } }
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (!connected || event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString() ?: return
        if (pkg == packageName && overlay.visible &&
            event.className?.toString()?.endsWith("MainActivity") != true) return
        val transient = Tracking.transient(pkg, keyboard) || nonApplication(event)
        val current = active
        val decision = windowsInOrder.offer(pkg, event.eventTime, transient, current,
            current.isNotEmpty() && !transient && Device.usage(this))
        dispatch(decision)
        if (!transient) observe(Observation(System.currentTimeMillis(),pkg))
    }

    private fun observe(event:Observation) {
        host.worker.post { host.wellbeing.observe(event) }
    }

    private fun nonApplication(event: AccessibilityEvent): Boolean {
        // Only use window metadata when Android already provides it. Never request node access.
        val flags = serviceInfo?.flags ?: 0
        if (flags and AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS != 0) {
            val type = windows.firstOrNull { it.id == event.windowId }?.type
            if (type != null) return type != AccessibilityWindowInfo.TYPE_APPLICATION
        }
        val name = event.className?.toString().orEmpty()
        return name.startsWith("android.inputmethodservice.") ||
            name.startsWith("com.android.systemui.") ||
            name.endsWith(".NavigationBarView") || name.endsWith(".NotificationShadeWindowView")
    }

    private fun verifySoon() {
        if (verifyPending) return
        verifyPending = true
        // A burst of system windows must never postpone the deadline.
        host.ui.postDelayed(verify, Tracking.VERIFY)
    }

    private fun dispatch(decision: WindowSequence.Decision) {
        val pkg = decision.pkg
        when (decision.action) {
            WindowSequence.Action.IGNORE -> return
            WindowSequence.Action.START -> switchTo(pkg)
            WindowSequence.Action.RECHECK -> {
                val token = generation
                if (!overlay.visible) host.worker.post { evaluate(token) }
            }
            WindowSequence.Action.VERIFY -> {
                if (verifyPending) return
                record("Transition","Provisional window · $pkg · token $generation",active)
                verifySoon()
                if (active.isNotEmpty() && !Tracking.transient(pkg, keyboard)) reconcile(generation,false)
            }
        }
    }

    private fun switchTo(pkg: String, boundary: Boolean = false, recovered: String? = null) {
        if (boundary) observe(Observation(System.currentTimeMillis(),"",off=true))
        if (boundary) record("Exit","Authoritative · screen off or shutdown",active)
        else if (pkg.isNotEmpty()) record("Transition","Window · token ${generation + 1}",pkg)
        if (pkg.isEmpty()) windowsInOrder.reset(SystemClock.uptimeMillis())
        if (connected) windowsInOrder.begin()
        val token = ++generation
        overlay.hide()
        host.worker.removeCallbacks(tick)
        val captured = host.clockSample()
        host.worker.post {
            // End the prior measurement only after the handoff survived UI validation.
            if (recovered != null) tracker.finishRecovered(recovered)
            retries.clear()
            pendingSwitch = { change(token, pkg, boundary, captured) }
            pendingSwitch?.invoke()
        }
    }

    private fun change(token: Long, pkg: String, boundary: Boolean, captured: ClockSample) {
        runCatching {
            val store = host.store
            val t = store.now().copy(wall = captured.wall, elapsed = captured.elapsed)
            val awake = !boundary && Device.unlocked(this)
            val target = pkg.takeIf {
                connected && it.isNotBlank() && awake &&
                    (store.tracks(it) || host.enforcement.studyBlock(store,it) != null) && Device.safe(this, it)
            }.orEmpty()
            val measured = target.isNotEmpty() && store.tracks(target)
            tracker.switch(store, if (measured) target else "", t, awake, boundary, captured.uptime)
            daily = measured
            liveStart = if (target.isEmpty()) 0L else t.wall
            if (target.isEmpty()) studyEntry.observe(null, null) {}
            pendingSwitch = null
            shielded = false
            active = target
            lastGate = null
            challenge = null
            feedback = null
            nextBreak = t.elapsed + BREAK_INTERVAL
            bedtimeShown = false
            evaluate(token)
            // evaluate posts the lock before any later window can advance the generation.
            host.ui.post {
                if (token == generation && connected) {
                    windowsInOrder.complete(active, Device.usage(this)).forEach(::dispatch)
                }
            }
        }.onFailure { retry(token, "switch", it) { change(token, pkg, boundary, captured) } }
    }

    private fun evaluate(token: Long) {
        if (token != generation || active.isEmpty()) return
        host.worker.removeCallbacks(tick)
        runCatching {
            val store = host.store
            val t = store.now()
            val study = host.enforcement.studyBlock(store,active)
            if (token != generation) return
            val tracked = store.tracks(active)
            if (!connected || !Device.unlocked(this) || !Device.safe(this, active) || (!tracked && study == null)) {
                host.ui.post { if (token == generation) switchTo("", !Device.unlocked(this)) }
                return
            }
            if (daily != tracked) {
                tracker.switch(store, if (tracked) active else "",t,true,false,SystemClock.uptimeMillis())
                daily = tracked
                shielded = false
            }
            tracker.flush(store, t)
            if (study != null) {
                val pkg = active
                studyEntry.observe(study.id,pkg) {
                    store.atomic { store.studyRuntime.change(study.id,store.now(),false) }
                }
                challenge = null
                host.ui.post {
                    if (token != generation || !connected || !Device.unlocked(this)) return@post
                    fun openStudy(confirm:Boolean) {
                        if (token == generation) runCatching {
                            startActivity(com.focusguard.app.study.StudyEffects.studyIntent(this,confirm))
                        }.onFailure { toast("Open FocusGuard to return to study") }
                    }
                    val attached = Device.canShow(this) && overlay.showStudy(pkg,study.id,study.subject,
                        { openStudy(false) }, { openStudy(true) }) {
                        host.worker.post exit@{
                            if (token != generation) return@exit
                            runCatching {
                                store.atomic { store.studyRuntime.change(study.id,store.now(),true) }
                                host.study.refresh(true)
                                evaluate(token)
                            }.onFailure { report("study exit",it) }
                        }
                    }
                    host.worker.post shield@{
                        if (token != generation) return@shield
                        if (attached) host.protection.pulse(true,owner)
                        else host.protection.gap("Study overlay unavailable",overlay=true)
                        if (attached != shielded) runCatching {
                            if (daily) tracker.flush(store,store.now(),attached)
                            shielded = attached
                        }.onFailure { report("study shield",it) }
                    }
                }
                retries.remove("heartbeat")
                host.worker.postDelayed(tick,minOf(Tracking.HEARTBEAT,study.untilBoundary.coerceAtLeast(50)))
                return
            }
            studyEntry.observe(null,null) {}
            val state = store.atomic { store.state(active, t) }
            retries.remove("heartbeat")
            val verdict = state.verdict
            if (lastGate != verdict.gate) {
                host.enforcement.changed(store)
                lastGate = verdict.gate
            }
            if (challenge?.day != store.day(t) || verdict.gate != Gate.CHALLENGE) challenge = null
            if (verdict.gate != Gate.WAIT && verdict.gate != Gate.EXHAUSTED) feedback = null
            val lock = verdict.gate != Gate.OPEN && Device.canShow(this)
            val pkg = active
            val icon = if (lock && !shielded) host.icons.path(pkg) else null
            val quiz = challenge
            val message = feedback
            host.ui.post {
                if (token != generation) return@post
                val visible = if (lock && connected && Device.unlocked(this)) {
                    overlay.show(pkg, icon, state, quiz, message, {
                        if (token == generation) {
                            overlay.hide()
                            if (overlay.visible) toast("Could not close the overlay. Try again.")
                            else if (Device.openAppInfo(this, pkg)) switchTo("")
                            else {
                                toast("App info is unavailable")
                                host.worker.post { evaluate(token) }
                            }
                        }
                    }) { offer, slot ->
                        host.worker.post { respond(token, offer, slot) }
                    }
                } else {
                    overlay.hide()
                    overlay.visible
                }
                if (lock && overlay.failure != null) record("Overlay",requireNotNull(overlay.failure),pkg)
                val expected = verdict.gate != Gate.OPEN
                host.ui.postDelayed({
                    if (token != generation || !connected || !Device.unlocked(this)) return@postDelayed
                    val problem = com.focusguard.app.domain.ProtectionHealth.overlayError(
                        expected, overlay.visible, if (!lock) "Overlay permission unavailable" else overlay.failure)
                    host.worker.post verifyWindow@{
                        if (token != generation || !connected) return@verifyWindow
                        if (problem != null) {
                            record("Overlay",problem,pkg)
                            host.protection.gap(problem,overlay=true)
                            runCatching { store.failure(problem) }
                        } else {
                            runCatching { store.recovered() }
                                .onSuccess { host.protection.pulse(true,owner) }
                                .onFailure { report("health",it) }
                        }
                    }
                }, if (expected) 250L else 0L)
                host.worker.post {
                    if (token == generation && active.isNotEmpty() && visible != shielded) {
                        runCatching {
                            tracker.flush(store, store.now(), visible)
                            shielded = visible
                            retries.remove("shield")
                        }
                            .onFailure { retry(token, "shield", it) { evaluate(token) } }
                    }
                }
            }
            if (state.gentle && verdict.gate == Gate.OPEN) reminders(state, t.elapsed)
            val local = store.local(t.wall)
            val toMinute = 60000L - local.second * 1000L - local.nano / 1000000
            var delay = minOf(Tracking.HEARTBEAT, toMinute)
            if (verdict.gate == Gate.WAIT) delay = minOf(delay, verdict.waitMs, 1000L)
            if (verdict.gate == Gate.OPEN && verdict.remainingMs > 0)
                delay = minOf(delay, verdict.remainingMs)
            if (token == generation) host.worker.postDelayed(tick, delay.coerceAtLeast(50L))
        }.onFailure { retry(token, "heartbeat", it) { evaluate(token) } }
    }

    private fun respond(token: Long, offer: String, slot: Int) {
        if (token != generation || active.isEmpty() || !connected || !Device.unlocked(this)) return
        runCatching {
            val store = host.store
            if (!daily || host.enforcement.studyBlock(store,active) != null) return
            tracker.flush(store, store.now())
            if (slot == 0) {
                challenge = store.request(active)
            } else if (challenge?.id == offer) {
                val minutes = store.answer(active, offer, slot)
                host.enforcement.changed(store)
                feedback = if (minutes == 0) challenge?.explanation else null
                challenge = null
                if (minutes != null && minutes > 0) toast("Added $minutes minutes")
            }
        }.onFailure { report("answer", it); toast("Unable to save your progress. Please try again.") }
        evaluate(token)
    }

    private fun toast(copy: String) = host.ui.post {
        Toast.makeText(this, copy, Toast.LENGTH_SHORT).show()
    }

    private fun reminders(state: State, elapsed: Long) {
        val manager = requireNotNull(getSystemService(NotificationManager::class.java))
        if (!manager.areNotificationsEnabled()) return
        fun send(copy: String, id: Int) {
            manager.createNotificationChannel(NotificationChannel(
                "rest", "Wellness reminders", NotificationManager.IMPORTANCE_DEFAULT))
            val note = Notification.Builder(this, "rest")
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("FocusGuard").setContentText(copy)
                .setStyle(Notification.BigTextStyle().bigText(copy))
                .setAutoCancel(true).build()
            runCatching { manager.notify(id, note) }
        }
        if (state.remind && elapsed >= nextBreak) {
            nextBreak = elapsed + BREAK_INTERVAL
            send("Look at something 20 feet away for 20 seconds.", 20)
        }
        if (state.bedtime && !bedtimeShown) send("Time to wind down. Let the day settle.", 21)
        bedtimeShown = state.bedtime
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        record("Service","Task removed")
        reconcile(generation,true)
        super.onTaskRemoved(rootIntent)
    }

    override fun onInterrupt() {
        record("Service","Feedback interrupted")
        reconcile(generation,true)
    }

    private fun detach(reason: String) {
        record("Service",reason)
        if (host.invalidation.listener !== invalidate) return
        host.worker.post { host.wellbeing.monitoring(false) }
        host.invalidation.listener = null
        connected = false
        host.protection.disconnect()
        host.ui.removeCallbacks(watchdog)
        host.ui.removeCallbacks(verify)
        verifyPending = false
        runCatching { unregisterReceiver(receiver) }
        switchTo("")
        val id = owner
        host.worker.post {
            if (host.protection.generation == id && !connected) {
                runCatching { host.store.failure(reason) }
                host.protection.gap(reason)
            }
        }
    }

    override fun onUnbind(intent: Intent?): Boolean {
        detach("Unbound")
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        detach("Destroyed")
        super.onDestroy()
    }
}

private const val BREAK_INTERVAL = 20 * 60 * 1000L
