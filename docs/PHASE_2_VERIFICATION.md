# FocusGuard Phase 2 verification

Step 2.5, 28 December 2026. The automated suites passed on the toolchains listed below. Android packaging and physical device checks remain open.

| Gate | Result | Evidence |
| --- | --- | --- |
| PostgreSQL 16 | Passed | Disposable focusguard_test database, 0004 → 0005 → 0004 → 0005. Alembic check detected no drift. Cluster stopped after verification. |
| Built-in catalog | Passed | 600 original rows before and after the migration round-trip. Original-field SHA-256 c677aefe4e049176076b8b267f5cecbfffd110732f1e039cf8aa283230891493. |
| Backend | Passed | Ruff clean. 66 pytest cases including 63 existing tests and coverage of account-local analytics, active rules, owner-only study credit, replay and pre-sync tombstones. |
| Dart analysis | Passed | Flutter 3.50.4 with Dart 3.14.4. Material entry-point deprecation is suppressed at the imports shared with Flutter 3.38. |
| Flutter | Passed on alternate runner | 17 tests on Flutter 3.38.9 in an isolated source copy with offline package resolution. Includes existing widgets, populated SQLite upgrade, HTTP registration, refresh rotation, remappings, incremental cursor, foreign-owner rollback, offline failure, 202 pending records and idempotent ledger import. |
| SQLite | Passed | 9 independent Python checks. The bundled schema and docs/schema.sql share SHA-256 78e204374c1ba330f7944f0781ed79e6ca557b731da9c08822ed68e77e752e53. |
| Android sources | Passed | Standalone Kotlin 2.4.10 on Adoptium JDK 21.0.13.1, JVM target 17, installed Android 37 platform and local embedding jars. 9 JUnit tests including question ownership, repetition and difficulty. |

## Verification boundaries

Windows Application Control blocked the Flutter 3.50.4 test executable. No policy was changed. The wrapper downloaded and started Gradle 9.3.1 with AGP 9.1.1 and KGP 2.4.10. The Gradle attempt used Android Studio's bundled Java 25 and began preparing the missing NDK despite the SDK download flag. The daemon was stopped before installation completed. The standalone Kotlin verification used JDK 21. Gradle unit tests, APK generation and the full Flutter 3.50.4 test run remain unverified.

Cloud tests used mocked Flutter HTTP and ASGI requests against real PostgreSQL. No production account, live AI provider, Docker startup, real Android Keystore or device-to-device network test was used. See [device checks](DEVICE_TESTS.md) and the [configuration guide](../README.md). Sync runs on linking, restoration and manual request. Conflicting offline attempt histories can require reconciliation.
