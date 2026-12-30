import 'usage_diagnostics.dart';
import '../../shared/widgets/ui.dart';

class Permissions extends ConsumerWidget {
  const Permissions({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(today).valueOrNull;
    String when(int value) => value == 0
        ? 'None yet'
        : DateTime.fromMillisecondsSinceEpoch(
            value,
          ).toLocal().toString().split('.').first;
    final monitor = data?.monitor;
    Widget step(
      String key,
      String title,
      String detail,
      bool ready, {
      bool optional = false,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Sheet([
        Row(
          children: [
            Icon(
              ready ? Icons.check_circle : Icons.circle_outlined,
              color: ready
                  ? AppColors.of(context).success
                  : AppColors.of(context).muted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ],
        ),
        smallSpace,
        Text(detail),
        smallSpace,
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            variant: AppButtonVariant.text,
            onPressed: () async {
              if (!ready &&
                  (key == 'usage' || key == 'access' || key == 'battery')) {
                final ok = await confirm(
                  context,
                  title,
                  detail,
                  'Agree and open settings',
                );
                if (!ok || !context.mounted) return;
              }
              await commit(context, ref, (a) => a.openSetting(key));
            },
            child: Text(
              ready
                  ? 'Enabled · Manage'
                  : optional
                  ? 'Optional · Open settings'
                  : 'Open settings',
            ),
          ),
        ),
      ]),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Protection setup'),
        actions: [
          AppIconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Check access',
            onPressed: () => ref.invalidate(today),
          ),
        ],
      ),
      body: Body([
        const Heading('Your device', 'Set up protection'),
        const Text(
          'Return here after each step. You can decline any permission or turn it off in Android Settings.',
        ),
        space,
        step(
          'usage',
          'Usage access',
          'Choose FocusGuard in Usage access. It reads app activity times to recover missing sessions and saves only selected app usage locally.',
          data?.usage == true,
        ),
        step(
          'access',
          'Accessibility service',
          'Enable FocusGuard app limits under installed services. It uses app identifiers and window changes to time selected apps and display your rules. No screen text is read. Window diagnostics stay on this device. Linked accounts can sync selected app usage. If you decline, live blocking stays off.',
          data?.access == true,
        ),
        step(
          'overlay',
          'Display over other apps',
          'Allow FocusGuard to display a pause over selected apps. Some protected screens may suppress overlays.',
          data?.overlay == true,
        ),
        step(
          'notifications',
          'Protection alerts',
          data?.notifications == true
              ? 'Receive monitoring interruption alerts and optional wellness reminders.'
              : 'Notifications are off. FocusGuard cannot warn you if protection pauses.',
          data?.notifications == true,
          optional: true,
        ),
        Sheet([
          AppToggle(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ongoing protection notification'),
            value: monitor?.ongoing == true,
            onChanged: data?.notifications == true
                ? (v) => commit(
                    context,
                    ref,
                    (_) => protectionBridge.preference('ongoing', v),
                  )
                : null,
          ),
          const Text(
            'Background checks run at intervals of at least 15 minutes. Doze may delay them. A force stop requires you to reopen FocusGuard.',
          ),
        ]),
        space,
        step(
          'battery',
          'Battery settings',
          'If Android interrupts monitoring, you can allow FocusGuard to run without battery optimization. This may increase power use.',
          data?.battery == true,
          optional: true,
        ),
        if (data?.vivo == true) ...[
          Sheet([
            Text(
              'Vivo · OriginOS 6 and Funtouch OS',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            smallSpace,
            const Text(
              'Manual review · Menu names vary. FocusGuard cannot verify these settings.',
            ),
            space,
            const Text(
              "App battery usage → Unrestricted, or Battery → Background power consumption management → Don't restrict background power usage.",
            ),
            AppButton(
              variant: AppButtonVariant.text,
              onPressed: () =>
                  commit(context, ref, (a) => a.openSetting('details')),
              child: const Text('Open app settings'),
            ),
            const Text(
              'Allow Autostart. If the shortcut opens App info, search Settings or iManager for Autostart.',
            ),
            AppButton(
              variant: AppButtonVariant.secondary,
              onPressed: () =>
                  commit(context, ref, (a) => a.openSetting('autostart')),
              child: const Text('Review Autostart'),
            ),
            const Text(
              'Lock or pin FocusGuard in Recent Apps. Review background cleanup in Ultra Game Mode and the iManager trustlist if available.',
            ),
          ]),
          space,
        ],
        Sheet([
          Text(
            'Keep FocusGuard open · Required review',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          smallSpace,
          const Text(
            'Open Recent Apps and tap the FocusGuard card menu. Choose Lock, Padlock or Keep open, then return here. Clearing all apps may interrupt monitoring.',
          ),
          smallSpace,
          const Text(
            'Vivo / iQOO (OriginOS or Funtouch OS), Xiaomi, Oppo, OnePlus and Realme may show a padlock. Samsung may offer Keep open under the app icon.',
          ),
          smallSpace,
          const Text(
            'If unavailable, review background battery settings instead. Android does not let FocusGuard verify this setting.',
          ),
          AppButton(
            variant: AppButtonVariant.text,
            onPressed: monitor == null || monitor.reviewed
                ? null
                : () => commit(
                    context,
                    ref,
                    (_) => protectionBridge.preference('reviewed', true),
                  ),
            child: Text(
              monitor?.reviewed == true
                  ? 'Reviewed by you'
                  : 'I reviewed these options',
            ),
          ),
        ]),
        space,
        if (monitor != null) ...[
          Sheet([
            Text(
              'Monitoring · ${data!.health}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            smallSpace,
            Text(
              'Active app · ${monitor.activePackage.isEmpty ? "Idle" : monitor.activePackage}',
            ),
            Text('Last heartbeat · ${when(monitor.heartbeat)}'),
            Text('Last reconciliation · ${when(monitor.reconciled)}'),
            Text(
              'Last error · ${monitor.lastError.isEmpty ? "None" : monitor.lastError}',
            ),
            if (monitor.errorTime > 0) Text(when(monitor.errorTime)),
            AppButton(
              variant: AppButtonVariant.text,
              onPressed: () => ref.invalidate(today),
              child: const Text('Refresh status'),
            ),
            AppButton(
              variant: AppButtonVariant.secondary,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const UsageDiagnostics(),
                ),
              ),
              child: const Text('Usage Diagnostics'),
            ),
          ]),
          space,
        ],
        AppButton(
          variant: AppButtonVariant.primary,
          onPressed: monitor?.reviewed == true ? () => context.go('/') : null,
          child: const Text('Continue to Today'),
        ),
      ]),
    );
  }
}
