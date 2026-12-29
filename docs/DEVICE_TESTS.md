# Android acceptance checks

Use a nonessential app on a test device. Test Android 8 and a recent Android version, both themes, large type, landscape, slow animations and reduced motion.

- Confirm a profile at 29. Relaunch and verify the profile displays locked age and cognitive mode. Deny permissions and check that the dashboard reports missing access. Enable usage, accessibility and overlay individually. Review the optional battery prompt.
- Select two apps with one-minute limits and different five- and ten-minute rewards. Check that Settings, Home and the dialer remain accessible. Switch apps, turn off the display and return. Compare actual foreground time with the dashboard.
- At the limit, stay on the overlay for a minute. Verify time stops. Request a question, press Home and return. Verify the same question returns. Double tap a correct answer and verify one grant. Spend the extra time and confirm escalating difficulty.
- Answer incorrectly. Reopen the app during cooldown and verify the original 30-second deadline. Check the third failure locks just that app. Restart the phone and verify the lock survives until the next local date.
- Test through midnight with the overlay active and with power off. Check fresh lives, zero grants, historical totals, scheduled edits and overnight windows. Confirm yesterday's question cannot be submitted.
- Use a separate installation at age 30. Verify the gentle lock has no quiz or extension controls. Check 20-minute eye reminders, a configured overnight bedtime and denied notifications.
- Revoke overlay permission while using a target. Check recovery, system navigation and emergency access. Test data erasure on a disposable profile, then confirm reopening shows onboarding and an empty history.

## Phase 2 device checks still required

1. Upgrade a disposable v1 installation in place. Confirm the original age, mode, contact values, limits and history before enabling networking.
2. Use a test HTTPS origin. Link an offline profile, compare its UUID with the cloud account and verify that the session survives a process restart. Check that Android backup excludes both the database and preferences.
3. On a clean second device choose Restore a cloud account. Sync edits in both directions. Verify an overnight schedule deletion, a running cooldown and a locked day after reboot.
4. Upload a PDF and an image with Android's document picker. Confirm the processing and ready states, collect the questions with Sync Now and verify that a second account cannot see them.
5. Earn an extension with a downloaded question offline and reconnect. Confirm exactly one grant after two syncs. Simulate a dropped connection and an expired token. Check local enforcement continues during both.
6. Confirm sign-out removes the session and local erasure removes the vault keys. Use only test accounts for destructive checks.
