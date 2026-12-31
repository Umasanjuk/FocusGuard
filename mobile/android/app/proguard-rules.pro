# Android instantiates manifest components by name. WorkManager also persists
# worker class names across updates and calls the two-argument constructor.
-keep,allowoptimization class com.focusguard.app.services.AppMonitorAccessibilityService { public <init>(); }
-keep,allowoptimization class com.focusguard.app.study.StudyBoundaryReceiver { public <init>(); }
-keep,allowoptimization class com.focusguard.app.** extends androidx.work.Worker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}

# Flutter discovers the generated registrant by name. MethodChannel calls use
# literal method names and typed maps. No reflected DTO fields to keep.
-keep,allowoptimization class io.flutter.plugins.GeneratedPluginRegistrant {
    public static void registerWith(io.flutter.embedding.engine.FlutterEngine);
}
# SQLite helpers, ContactVault and platform Keystore APIs are directly referenced.
# SQL names, AES aliases and JSON keys are literals independent of JVM names.
