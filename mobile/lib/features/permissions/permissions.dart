import 'tutorials/tutorial_sheet.dart';
import 'tutorials/tutorial_catalog.dart';
import 'usage_diagnostics.dart';
import '../../shared/widgets/ui.dart';

class Permissions extends ConsumerStatefulWidget {
  const Permissions({super.key});
  @override
  ConsumerState<Permissions> createState() => _PermissionsState();
}

class _PermissionsState extends ConsumerState<Permissions> {
  Guide? managing;
  @override
  Widget build(BuildContext context) {
    final data = ref.watch(today).valueOrNull;
    String when(int value) => value == 0
        ? 'None yet'
        : DateTime.fromMillisecondsSinceEpoch(
            value,
          ).toLocal().toString().split('.').first;
    final monitor = data?.monitor;
    final ready = {
      Guide.usage: data?.usage == true,
      Guide.access: data?.access == true,
      Guide.overlay: data?.overlay == true,
      Guide.notifications: data?.notifications == true,
      Guide.battery: data?.battery == true,
    };
    final next = ready.keys.where((g) => !ready[g]!).firstOrNull;
    final count = ready.values.where((v) => v).length;
    Widget step(Guide guide) {
      final done = ready[guide] == true;
      final current = guide == next;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Sheet([
          InkWell(
            onTap: () => showGuide(context, ref, guide),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Icon(
                    done ? Icons.check_circle : Icons.play_circle_outline,
                    color: done
                        ? AppColors.of(context).success
                        : AppColors.of(context).primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      guide.title,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (done)
                    const Text('Done')
                  else
                    const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
          if (current) ...[
            Text(guide.purpose),
            if (guide.disclosure != null) Text(guide.disclosure!),
            Wrap(
              spacing: 6,
              children: [
                AppButton(
                  compact: true,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => showGuide(context, ref, guide),
                  child: const Text('Watch guide'),
                ),
                AppButton(
                  compact: true,
                  onPressed: () => openGuideTarget(context, ref, guide),
                  child: Text(
                    guide.disclosure == null ? 'Open Settings' : 'Continue',
                  ),
                ),
              ],
            ),
          ],
          if (done) ...[
            if (managing == guide && guide.disclosure != null)
              Text(guide.disclosure!),
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                compact: true,
                variant: AppButtonVariant.text,
                onPressed: () async {
                  setState(() => managing = guide);
                  await openGuideTarget(context, ref, guide, managing: true);
                  if (mounted) setState(() => managing = null);
                },
                child: const Text('Enabled · Manage'),
              ),
            ),
          ],
        ], padding: 12),
      );
    }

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
        Text(
          '$count of ${ready.length} ready',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        smallSpace,
        LinearProgressIndicator(value: count / ready.length),
        smallSpace,
        const Text(
          'You can decline any step or turn it off in Settings. Alerts and battery changes are optional.',
        ),
        space,
        for (final guide in ready.keys) step(guide),
        ListTile(
          title: const Text('Background activity'),
          trailing: const Icon(Icons.play_circle_outline),
          onTap: () => showGuide(context, ref, Guide.autostart),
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
          const ExpansionTile(
            title: Text('About background checks'),
            children: [
              Text(
                'Background checks run at intervals of at least 15 minutes. Doze may delay them. A force stop requires you to reopen FocusGuard.',
              ),
            ],
          ),
        ]),
        space,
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
            const ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Monitoring details'),
              children: [MonitoringSummary()],
            ),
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
