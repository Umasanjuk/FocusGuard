package com.focusguard.app

import android.Manifest
import android.content.ActivityNotFoundException
import com.focusguard.app.study.StudyEffects
import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import com.focusguard.app.data.ContactVault
import com.focusguard.app.enforcement.EnforcementCoordinator
import com.focusguard.app.services.Device
import com.focusguard.app.services.UsageTrackingService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal const val SETUP_ACTION="com.focusguard.app.PROTECTION_SETUP"
internal fun notificationRoute(action:String?):String? = when(action) {
    SETUP_ACTION -> "setup"
    StudyEffects.EXIT -> "exit"
    StudyEffects.RETURN, "android.app.action.AUTOMATIC_ZEN_RULE" -> "focus"
    else -> null
}

class MainActivity : FlutterActivity() {
    private companion object {
        val firstActivity = java.util.concurrent.atomic.AtomicBoolean(true)
    }

    private var introEligible = false

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        introEligible = firstActivity.getAndSet(false) && savedInstanceState == null &&
            intent.action == Intent.ACTION_MAIN && intent.hasCategory(Intent.CATEGORY_LAUNCHER) &&
            !com.focusguard.app.overlay.LockOverlayManager.hasOverlay()
        super.onCreate(savedInstanceState)
    }

    private val host get() = application as FocusApplication
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.focusguard.app/native.v1").also { it.setMethodCallHandler(::handle) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private var phoneResult: MethodChannel.Result? = null
    private fun route(intent:Intent?)=notificationRoute(intent?.action)

    override fun onNewIntent(intent: Intent) {
        introEligible = false
        super.onNewIntent(intent)
        setIntent(intent)
        if (route(intent) != null) channel?.invokeMethod("studyRoute", null)
    }

    private val photos by lazy { ProfilePhotos(this) }
    private var picker: MethodChannel.Result? = null

    @Deprecated("FlutterActivity forwards activity results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == ProfilePhotos.REQUEST) return photos.complete(resultCode, data)
        if (requestCode == 4232) {
            val callback = phoneResult ?: return
            phoneResult = null
            val picked = data?.data
            if (resultCode != RESULT_OK || picked == null) return callback.success(false)
            host.worker.post {
                val saved = runCatching { host.study.contacts.save(picked) }
                host.ui.post {
                    if (saved.isSuccess) callback.success(true)
                    else callback.error("contact", "Cannot save this phone number", null)
                }
            }
            return
        }
        if (requestCode != 4231) return
        val result = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) return result.success(null)
        Thread {
            val file = runCatching {
                require(uri.scheme == "content")
                val type = requireNotNull(contentResolver.getType(uri))
                val name = contentResolver.query(uri, arrayOf("_display_name"), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Notes"
                val bytes = requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                    val out = java.io.ByteArrayOutputStream()
                    val block = ByteArray(65536)
                    while (true) {
                        val n = input.read(block)
                        if (n < 0) break
                        require(out.size() + n <= 10485760)
                        out.write(block, 0, n)
                    }
                    out.toByteArray()
                }
                mapOf("name" to name, "mime" to type, "bytes" to bytes)
            }
            runOnUiThread {
                file.fold({ result.success(it) }, { result.error("file", "Cannot read note or file exceeds 10 MiB", null) })
            }
        }.start()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "manufacturer") return result.success(Build.MANUFACTURER)
        if (call.method == "consumeBrandIntro") {
            val play = introEligible && !com.focusguard.app.overlay.LockOverlayManager.hasOverlay()
            introEligible = false
            return result.success(play)
        }
        if (call.method == "recoverPhoto") return photos.recover(result)
        if (call.method == "profilePhoto") return photos.pick(call.arguments == true, result)
        if (call.method == "celebrationClear") {
            return result.success(hasWindowFocus() && Device.unlocked(this) &&
                !com.focusguard.app.overlay.LockOverlayManager.hasOverlay())
        }
        if (call.method == "wellbeingParity") {
            host.wellbeing.request { host.wellbeing.parity { text -> host.ui.post { result.success(text) } } }
            return
        }
        if (call.method == "refreshWellbeing") {
            host.worker.post { host.wellbeing.request { ok -> host.ui.post { result.success(ok) } } }
            return
        }
        if (call.method == "consumeStudyRoute") {
            val pending = route(intent)
            if (pending != null) intent.action = null
            return result.success(pending)
        }
        if (call.method == "chooseParent") {
            if (phoneResult != null || picker != null || call.arguments != true)
                return result.error("contact","Confirm the encrypted local shortcut first",null)
            phoneResult = result
            runCatching {
                startActivityForResult(Intent(Intent.ACTION_PICK).setType(
                    android.provider.ContactsContract.CommonDataKinds.Phone.CONTENT_TYPE),4232)
            }.onFailure {
                phoneResult = null
                result.error("contact","No phone picker available",null)
            }
            return
        }
        if (call.method == "dialParent") {
            host.worker.post {
                val dial = runCatching { host.study.contacts.dialIntent() }.getOrNull()
                host.ui.post {
                    if (dial != null && runCatching { startActivity(dial) }.isSuccess) result.success(null)
                    else result.error("dial","Dialer unavailable. Pick the number again.",null)
                }
            }
            return
        }
        if (call.method == "pickNote") {
            if (picker != null) return result.error("busy","Picker already open",null)
            picker = result
            runCatching {
                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type = "*/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/pdf","image/png","image/jpeg","image/webp"))
                }, 4231)
            }.onFailure { picker = null; result.error("picker","No file picker",null) }
            return
        }
        if (call.method == "appInfo") {
            result.success(Device.openAppInfo(this, call.arguments as String))
            return
        }
        if (call.method == "openSetting") {
            runCatching { openSetting(call.arguments as String) }.fold(
                { result.success(null) },
                { result.error("settings", "Could not open this Android setting.", null) })
            return
        }
        val app = host
        app.worker.post {
            val reply = runCatching {
                if(call.method!="erase") app.resumeErasure()
                when (call.method) {
                    "resumeErasure" -> null
                    "hasPendingCapture" -> CaptureCache(app.cacheDir).pending()!=null
                    "displayProfile" -> LocalProfile.access(app, call)
                    "zone" -> java.time.ZoneId.systemDefault().id
                    "session" -> app.getSharedPreferences("cloud", MODE_PRIVATE)
                        .getString("session", null)?.let { ContactVault.session(it, false) }
                    "saveSession" -> {
                        val value = (call.arguments as? String)?.let { ContactVault.session(it, true) }
                        check(app.getSharedPreferences("cloud", MODE_PRIVATE).edit().putString("session", value).commit())
                        null
                    }
                    "studyEffects" -> {
                        val args = call.arguments as? Map<*,*>
                        if (args?.get("clear") == true) app.study.contacts.clear()
                        if (args?.get("enabled") is Boolean)
                            app.study.zen.configure(args["enabled"] == true, args["repeat"] == true)
                        app.study.refresh(args?.get("invalidate") == true)
                    }
                    "studyClock" -> {
                        val id = call.arguments as? String
                        val revision = if (id == null) -1L else app.store.studyRuntime.revision(id)
                        com.focusguard.app.study.AndroidStudyClock(app).sample() + ("revision" to revision)
                    }
                    "refresh" -> refresh()
                    "rulesChanged" -> {
                        EnforcementCoordinator.invalidateAfterRules(app.invalidation) {
                            try {
                                UsageTrackingService.recover(app,app.store,full=true)
                                app.enforcement.changed(app.store)
                            } catch (e: Exception) {
                                app.diagnostics.event("Failure","Rules " + e.javaClass.simpleName)
                                app.protection.gap("Rule refresh failed")
                                throw e
                            }
                        }
                        null
                    }
                    "protectionHealth" -> when {
                        !app.protection.enabled || !app.protection.bound || !app.protection.healthy -> "Interrupted"
                        !Device.usage(app) || !Device.canShow(app) -> "Limited"
                        else -> "Active"
                    }
                    "reviewed", "ongoing" -> {
                        app.protection.configure(call.method,call.arguments == true)
                        null
                    }
                    "monitoringSummary" -> app.wellbeing.summary()
                    "usageReport" -> report(call.arguments as String)
                    "iconPath" -> app.icons.path(call.arguments as String)
                    "challenge" -> app.enforcement.challenge(app.store,
                        requireNotNull(call.argument<String>("package")),
                        call.argument<String>("offer"), call.argument<Int>("slot") ?: 0)
                    "apps" -> Device.apps(app)
                    "checkTarget" -> {
                        val pkg = call.arguments as String
                        require(Device.safe(app, pkg) && (app.store.tracks(pkg) ||
                            packageManager.getLaunchIntentForPackage(pkg) != null))
                        null
                    }
                    "erase" -> {
                        app.erase()
                        null
                    }
                    "seal", "reveal" -> ContactVault.transform(
                        (call.arguments as List<*>).map { it as String }, call.method == "seal")
                    else -> throw UnsupportedOperationException()
                }
            }
            app.ui.post {
                if (channel != null) reply.fold(
                    { result.success(it) },
                    { if (it is UnsupportedOperationException) result.notImplemented()
                      else result.error("focusguard", "Could not complete the local operation.", null) })
            }
        }
    }

    private fun report(pkg: String): String = buildString {
        val store = host.store
        val now = store.now()
        val day = store.day(now)
        val start = store.local(now.wall).toLocalDate().atStartOfDay(java.time.ZoneId.systemDefault())
            .toInstant().toEpochMilli()
        appendLine("$pkg · $day")
        appendLine(store.breakdown(pkg,day))
        if (Device.usage(host)) {
            val source = com.focusguard.app.services.UsageEventSource(host)
            val events = source.read(start,now.wall)
            var total = 0L
            val timeline = com.focusguard.app.domain.Timeline { app, span ->
                if (app == pkg) total += span.end - span.start
            }
            events.forEach(timeline::accept)
            timeline.confirm(now,Device.unlocked(host),timeline.open?.pkg,now)
            appendLine(source.buckets(pkg,start,now.wall))
            appendLine("Since midnight · $total ms from Android events")
            appendLine("Parsed events · ${events.count { it.pkg == pkg }} for app / ${events.size} overall")
        } else appendLine("Android history unavailable · enable Usage access")
        val snapshot = store.snapshot()
        appendLine("Tracking · ${snapshot.pkg ?: "Idle"} · bound ${host.protection.bound} · enabled ${host.protection.enabled}")
        val age = host.protection.age
        appendLine("Heartbeat age · " + if (age < 0) "Unavailable" else "$age ms")
        if (snapshot.reconciled > 0) appendLine("Reconciled · ${java.util.Date(snapshot.reconciled)}")
        append(host.diagnostics.report(pkg,day))
    }

    private fun refresh(): Map<String, Any> {
        val store = host.store
        val monitor = host.protection
        val connected = monitor.bound && monitor.enabled
        if (store.targets().isNotEmpty()) {
            monitor.schedule()
            monitor.inspect()
        }
        runCatching { UsageTrackingService.recover(this, store, full = true) }
            .onFailure {
                val code = "refresh: ${it.javaClass.simpleName}"
                android.util.Log.w("FocusGuard", code)
                runCatching { store.failure(code) }
                monitor.gap(code)
            }
        val t = store.now()
        val day = store.day(t)
        val states = host.enforcement.refresh(store)
        return mapOf(
            "gates" to states.mapValues { it.value.status },
            "waits" to states.mapValues { it.value.waitMs },
            "vivo" to Device.vivo(), "diagnostics" to (store.diagnostics() + mapOf(
                "interrupted" to (!monitor.healthy && (connected || store.snapshot().stamp.wall > 0)),
                "reviewed" to monitor.reviewed, "ongoing" to monitor.ongoing)) ,
            "day" to day, "scheduled" to store.scheduled(store.local(t.wall)).toList(),
            "access" to connected, "usage" to Device.usage(this), "overlay" to Device.canShow(this),
            "battery" to requireNotNull(getSystemService(PowerManager::class.java)).isIgnoringBatteryOptimizations(packageName),
            "notifications" to requireNotNull(getSystemService(NotificationManager::class.java)).areNotificationsEnabled(),
        )
    }

    private fun openSetting(step: String) {
        val self = Uri.parse("package:$packageName")
        when (step) {
            "usage" -> startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
            "access" -> startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            "overlay" -> startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, self))
            "details" -> startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, self))
            "autostart" -> {
                val opened = Device.vivo() && listOf(
                    "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                    "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"
                ).any { (pkg, activity) ->
                    runCatching { startActivity(Intent().setClassName(pkg, activity)) }.isSuccess
                }
                if (!opened) startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, self))
            }
            "battery" -> openSetting("details")
            "policy" -> startActivity(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS))
            "promotion" -> if (Build.VERSION.SDK_INT >= 36) {
                try {
                    startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE,packageName))
                } catch (_: ActivityNotFoundException) { openSetting("notifications") }
            } else openSetting("notifications")
            "notifications" -> {
                if (Build.VERSION.SDK_INT >= 33 && !getPreferences(0).getBoolean("asked", false)) {
                    getPreferences(0).edit().putBoolean("asked", true).apply()
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 701)
                } else startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
            }
            else -> throw IllegalArgumentException()
        }
    }
}
