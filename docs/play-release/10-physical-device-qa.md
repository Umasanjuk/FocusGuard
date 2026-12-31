# Physical QA record

Record build hash, signer fingerprint, tester, device, Android version, actual results and evidence. Use synthetic data. No automatic installation or erasure.

**Vivo T3 Pro 10BE8Q1B2B000ZA, User 0** holds the debug-signed com.focusguard.app. A release or Play-signed replacement with another certificate will fail with INSTALL_FAILED_UPDATE_INCOMPATIBLE. Reinstall flags do not change signing identity. Android users can share the package signature. A second user on this phone is not safe isolation. Preserve the existing install and data. Use a separate clean device or emulator for release testing.

| Target | Required checks | Evidence |
|---|---|---|
| Vivo, compatible debug build only | Cold start, light/dark surfaces, launcher masks, themed icon, 320–360 dp and enlarged text. Inspect privacy disclosure, decline, agree, revoke, paused notification and Study shortcut | [RESULT] |
| Vivo or separate Realme/stock Android | Fresh one-minute limit, five-minute video, LinkedIn recreation, gestures, screen lock, rapid relock, Recents with/without pin. Compare diagnostics with Android usage. Watch for gaps and blocked bounces | [RESULT] |
| Clean 16 KB emulator | Confirm 16384. Run shrunk release, inspect startup, SQLite v7, Keystore, channel calls, WorkManager, reboot and overlay removal. Check logs for missing classes, JNI and linker errors | [RESULT] |
| Clean physical release device | Gallery, rotated JPEG, camera cancellation and process recreation. DND disabled and active, tap-confirm and physical exit, emergency dialer without placing call, expiry and reboot | [RESULT] |
| Disposable rollover fixture | Dec 31 → Jan 1, screen off and restart. Verify date keys, limits, lives, streaks, timezone changes and no fabricated morning coverage. Use controlled clock only on test fixtures | [RESULT] |
| 24-hour comparison | Same workload with normal battery management. Log battery drain, charging, idle, delayed checks, overlay failures and service exits. Repeat with optional user-managed battery settings. No direct exemption | [RESULT] |
| Offline edition | No account, sync, upload or Gemini controls. Airplane mode and monitored network test. Use disposable profile for interrupted erasure and restart | [RESULT] |

Stop for crashes, lost data, unexpected traffic, missing consent, persistent DND, blocked emergency access, lock bypass or signature mismatch. Never attach raw personal diagnostics to the public review video.
