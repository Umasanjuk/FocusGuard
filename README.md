# FocusGuard for Android

Open **focus-guard-monorepo** in VS Code. The Flutter project lives in **mobile**. This is a separate installation from the original FocusGate project. It uses a new app ID and does not import earlier profiles.

## Windows setup

1. Install Git, JDK 21, Flutter 3.50.4 (Dart 3.14) and the VS Code Flutter extension. Add Flutter's bin directory to PATH and reopen the terminal.
2. For Android builds, use Android Studio's SDK Manager to install platform 37, build tools 36.0.0, platform tools and command-line tools. Review any required licenses yourself. The Gradle wrapper supplies Gradle 9.3.1 with AGP 9.1.1 and external Kotlin 2.4.10. Java and Kotlin target JVM 17.
3. In PowerShell, start in this folder. The first command checks the SQLite contract directly with standard Python. Flutter resolves Dart packages and generates Android's local.properties on the first Android build.

```powershell
py -3.11 tools/test_schema.py -v
Set-Location mobile
flutter doctor -v
flutter pub get
flutter analyze
flutter test
```

4. For a device run, connect an Android 8+ test phone with USB debugging enabled, authorize the computer and select the device in VS Code. Press F5 or run the commands below. Restart the app after Kotlin or Android resource changes.

```powershell
flutter devices
flutter run
flutter build apk --debug
Set-Location android
.\gradlew.bat :app:testDebugUnitTest
```

The debug APK goes to `mobile/build/app/outputs/flutter-apk/app-debug.apk`. Use test contact details. No server, payment account, API key or Docker setup is needed. See [device checks](docs/DEVICE_TESTS.md) before distribution.

## Where the behavior lives

| Area | Implementation |
| --- | --- |
| Flutter | Riverpod snapshots, GoRouter navigation and feature screens under mobile/lib/features |
| Data | mobile/lib/core/database creates and versions focusguard.db via sqflite and imports the offline catalog in the creation transaction |
| Android | mobile/android/app/src/main/kotlin/com/focusguard/app contains the MethodChannel endpoint, service, overlay and transaction code |
| Schema | [docs/schema.sql](docs/schema.sql) and the identical bundled mobile/assets/data/schema.sql. The tests reject drift. Change both with a versioned migration for any published database. |
| Quiz | 600 built-ins plus synced, owner-scoped study questions. The first two extensions use levels 1 and 2. Subsequent ones use level 3. Selection randomizes among the least displayed eligible questions. |

The first limit starts when the app is selected. Edits to existing limits start the next local day to preserve today's commitment. Study windows can pause an app even when its daily budget is off. The dashboard counts selected apps only. A pending offer belongs to one app and day. Grading rechecks eligibility inside the writer transaction. SQLite validates the award and updates the ledger and daily state together. Daily rows are keyed by local calendar date. No midnight alarm or background Flutter isolate is required.

Name, email and phone are protected individually by Android Keystore AES-GCM. Other records, including age, package identifiers, answers and timing, are ordinary SQLite data inside the app sandbox. Backups are disabled. Erasing storage deletes the entire local profile and key. Android permission grants are managed separately. Contact fields are stored locally without verification.

Accessibility observes window package changes without reading screen content. Android manages that service. UsageTrackingService runs on its storage worker and imports completed UsageStats events on reconnection, with a 48-hour lookback. Interrupted histories can be partial. Screen-off and displayed overlay time are excluded during live tracking. The app cannot guarantee enforcement after permission revocation, force-stop, OEM termination, clock manipulation or suppression of overlays.

Before release, complete real-device testing, release signing, accessibility and battery permission review, privacy review for contact data and minors, and a retention policy. This repository includes no production credentials or distribution approval.

## Optional account and cloud sync

The [backend guide](backend/README.md) covers migrations, environment variables and study generation. Expose the API behind trusted HTTPS. From mobile, provide the origin only, without the API path.

```powershell
flutter run --dart-define=FOCUSGUARD_API=https://your-host.example
```

Without this setting the offline app works and cloud requests are disabled. Open Profile → Account & cloud sync to link the existing encrypted local profile with a password of 12 or more characters. On another phone choose Restore a cloud account **before** onboarding. An existing local identity cannot be replaced through sign-in. Account linking and restoration run a sync. Use Sync Now after editing rules, studying or adding a note. Sync is manual and retries pending records after an interruption. A 409 preserves offline changes. Inspect the conflict before retrying. Conflicting chronological unlock histories may require reconciliation.

SQLite v2 upgrades the original database in sqflite's version transaction. It keeps Android boot counters local. Private questions and rule tombstones travel with the server cursor. The app saves the session as AES-GCM ciphertext in private preferences using a separate Android Keystore key. Signing out removes the saved session. Local records including downloaded questions remain until local erasure. Local erasure does not delete a remote account or revoke cloud sessions.
