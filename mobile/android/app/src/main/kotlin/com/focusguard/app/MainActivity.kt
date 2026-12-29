package com.focusguard.app

import android.Manifest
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

class MainActivity : FlutterActivity() {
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

    private var picker: MethodChannel.Result? = null

    @Deprecated("FlutterActivity forwards activity results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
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
                when (call.method) {
                    "zone" -> java.time.ZoneId.systemDefault().id
                    "session" -> app.getSharedPreferences("cloud", MODE_PRIVATE)
                        .getString("session", null)?.let { ContactVault.session(it, false) }
                    "saveSession" -> {
                        val value = (call.arguments as? String)?.let { ContactVault.session(it, true) }
                        check(app.getSharedPreferences("cloud", MODE_PRIVATE).edit().putString("session", value).commit())
                        null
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
                        requireNotNull(getSystemService(NotificationManager::class.java)).cancelAll()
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
            "battery" -> {
                val list = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                if (requireNotNull(getSystemService(PowerManager::class.java)).isIgnoringBatteryOptimizations(packageName))
                    startActivity(list)
                else runCatching {
                    startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, self))
                }.getOrElse { startActivity(list) }
            }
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
