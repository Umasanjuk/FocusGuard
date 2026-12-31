# Accessibility declaration draft

**Accessibility tool** — No. The service XML sets isAccessibilityTool=false, typeWindowStateChanged, canRetrieveWindowContent=false and canPerformGestures=false.

**Purpose** — FocusGuard is a self-management tool. It observes foreground app identifiers and window changes for screen-time history, diagnostics and timely enforcement of user-selected limits, schedules and study periods. Usage Access supplies historical activity times separately. Polling alone can miss short entries and delay a pause. The app displays its own overlay. Protected system apps remain available.

**Data and controls** — Local app activity and diagnostics. No screen content, passwords, autonomous taps, settings automation, force-stop automation or interference with uninstall. The user sets rules, can decline, and can revoke access. Describe app activity and identifiers in the API declaration even when local-only. Do not select disability-tool exemptions.

**Listing copy** — “FocusGuard uses Android Accessibility to detect app changes and display pauses for limits and Study Mode you choose. App activity supports local screen-time reports. You may decline or switch the service off in Settings.”

Record the installed release build following [the demo script](05-accessibility-demo-script.md). Add [REVIEW VIDEO URL] and verify reviewer access without login. Confirm the management, alert and Study shortcuts all lead to the separate disclosure and affirmative action. Review [Google’s declaration rules](https://support.google.com/googleplay/android-developer/answer/10964491).
