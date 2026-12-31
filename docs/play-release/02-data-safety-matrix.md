# Data safety review · Android 1.0.0+1

Draft for the offline build. Confirm on the final signed binary, including libraries, before submitting. No FOCUSGUARD_API define, no FocusGuard server traffic, advertising, analytics SDK or live model requests in this configuration. INTERNET is present for the optional client. An empty endpoint disables the client.

[Play Data safety guidance](https://support.google.com/googleplay/android-developer/answer/10787469) distinguishes on-device processing from transmission. Proposed answer for FocusGuard developer collection and sharing is **none** subject to the final traffic and intent review below. Do not describe all local storage as encrypted.

| Data processed | Reason and storage | Off-device review |
|---|---|---|
| Name, email, phone, age | Required local onboarding. Keystore-encrypted contact values in SQLite. Age and protection mode are immutable and readable locally. | No upload |
| Display fields, portrait | Optional private profile, encrypted record. Temporary camera file or picker content | User selects an external camera or picker. Check grants and provider behavior |
| App identifiers, labels, window transitions, usage, rules, answers, diagnostics | Limits, recovery, charts, streaks and troubleshooting. Private databases, logs and icon cache | No developer telemetry |
| Study subjects, allowlist, XP and reminders | Local sessions, DND and optional notifications | OS notifications can appear on lock screen |
| Emergency phone | Selected by user, encrypted local dial target | User-initiated transfer to chosen system dialer. Review user-action exception and describe in policy |

On a clean test profile exercise all flows, deny and revoke access, inspect outbound connections and review the final merged permissions, third-party components and intent destinations. Record evidence by version. Recheck Play definitions for any other active tracks under this package.

## Future cloud appendix

Reassess identifiers, contact details, age, credentials, limits, selected usage, attempts, study summaries, uploads, generated questions, server access logs and provider processing. Define purpose, optionality, transfer security, recipients, retention, deletion and legal basis before enabling. Keep detailed wellbeing history, emergency targets and local portraits off sync. Complete B03, B04 and B06 first.
