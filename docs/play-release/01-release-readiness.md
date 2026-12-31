# Android release readiness · 1.0.0+1

**Hold publication.** Candidate package com.focusguard.app. Offline-first Android, ages 13+, SQLite v7, minimum API 26, target 36 and compile 37. Build without a cloud origin. Preserve existing local data and debug installation. No live deployment or Play upload is authorized by this checklist.

## Engineering assessment

Internal planning score **84/100**, up from the earlier 74/100 audit. This is a readiness estimate, not Play approval or a certification percentage.

| Area | Score | Remaining evidence |
|---|---:|---|
| Offline behavior and data integrity | 25/25 | Maintain regression checks for every build |
| Toolchain, branding and shrinker | 19/20 | Recheck plugin deprecations before Gradle 10 |
| Permissions and audience | 16/20 | Teen jurisdiction review, contact minimization, public policy URL and reviewer video |
| Signing and native compatibility | 13/20 | Private upload key, signed AAB and splits, Play artifact inspection and 16 KB runtime |
| Distribution and recovery | 11/15 | Test cohort, physical QA, production access and incident drill |

## Decisions and gates

1. Keep FOCUSGUARD_API empty. No server accounts, study-note upload, cloud sync or live Gemini. Keep local rules, built-in quizzes, wellbeing and Study Mode available offline. Local erasure does not delete prior remote records. Do not distribute an account-enabled build under this declaration.
2. Complete [Data safety](02-data-safety-matrix.md), publish [privacy policy](03-privacy-policy.md), implement and verify an in-app policy link, and supply [accessibility evidence](04-accessibility-declaration.md). Confirm the link and disclosures in the actual release. Fill every business placeholder.
3. Resolve the [age and contact review](07-target-audience-and-ai.md). No v8 schema change approved. B03/B04 cloud deletion and B06 provider eligibility are future cloud gates. See [deletion design](06-account-deletion.md).
4. Complete [key setup](08-signing-and-key-recovery.md), [16 KB checks](09-16kb-verification.md), [physical QA](10-physical-device-qa.md), [testing](11-closed-testing-plan.md) and [rollback planning](12-release-and-rollback.md). Recheck current Play target API, policy deadlines, version-code availability and production eligibility in the actual account before submission.
5. Release decision [OWNER / DATE / BUILD HASH / APPROVAL]. An unsigned R8 compile is useful engineering evidence only. Runtime, distribution signing and policy review remain open.

## Preparation evidence · 2026-12-31

- Flutter 3.50.4 and Dart 3.14.4. Gradle 9.5.0, AGP 9.3.1, Kotlin 2.4.20, built-in Kotlin and new DSL enabled. JDK 21, Java target 17, NDK 28.2.13676358. The sqflite_android 2.4.2+3 build script still uses Gradle 10-deprecated assignment syntax at lines 1, 2 and 39.
- Dart analysis clean. Flutter 136, JVM 84, schema 11 and host SQLite 7 passed. Source 5 and merged debug 10 requested permissions. Debug v2 signed SHA-256 05A1E96C79600CEF51E3D62FECC156ACC477EA802239CBB2563406C515F9CEEA.
- Credential-free R8 compilation and resource analysis passed. Worker, service and study receiver names were preserved. Missing upload credentials rejected. No production key or temporary signing key was generated.
- Release runtime dependency report contained no DataStore. The dependency archive scan found Flutter engine libraries for three ABIs. Those three ELF checks and x86_64 app.so passed. Windows Application Control blocked ARM and ARM64 AOT compilation. **No signed release, complete native inventory or 16 KB certification yet.** Resolve [the host prerequisite](09-16kb-verification.md) before generating credentials.
