import 'removal.dart';
import '../../shared/widgets/ui.dart';
import 'windows.dart';
import 'locked_app.dart';

class BudgetCard extends StatelessWidget {
  const BudgetCard(this.b, this.quiz, {super.key, this.onTap});
  final Budget b;
  final bool quiz;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final total = b.allowance;
    final left = (total - b.secondsUsed).clamp(0, total);
    final locked = isLocked(b);
    final status = switch (b.gate) {
      'PROTECTED' => 'Protected on this device',
      'STUDY' => 'Study lock',
      'WAIT' => 'Cooldown · ${(b.waitMs + 999) ~/ 1000} s',
      'EXHAUSTED' => 'Locked until midnight',
      'CHALLENGE' || 'CALM' => 'Limit reached',
      _ => !b.enabled ? 'Off' : '${duration(left)} left',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: locked ? () => lockedActions(context, b) : null,
        child: Sheet([
          Row(
            children: [
              LauncherIcon(b.app.packageId, locked: locked),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  b.app.label,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (onTap != null && b.gate != "PROTECTED")
                AppIconButton(
                  onPressed: onTap,
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Edit ${b.app.label}',
                ),
            ],
          ),
          smallSpace,
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('${duration(b.secondsUsed)} used'),
              StatusPill(status),
            ],
          ),
          if (b.enabled) ...[
            space,
            LinearProgressIndicator(
              color: locked
                  ? AppColors.of(context).warning
                  : AppColors.of(context).primary,
              value: (b.secondsUsed / total).clamp(0.0, 1.0),
              borderRadius: BorderRadius.circular(8),
              minHeight: 8,
            ),
            smallSpace,
            Text(
              '${b.minutes} min budget${b.extraSeconds > 0 ? ' + ${b.extraSeconds ~/ 60} min' : ''}',
            ),
          ],
          if (quiz && b.enabled)
            ExpansionTile(
              title: const Text('How limits work'),
              children: [
                Text(
                  '${b.lives} of 3 lives remaining. Each correct answer earns ${b.extension} min. A miss costs one of three lives and starts a 30-second cooldown. At zero lives the app stays locked until midnight.',
                ),
                const Text(
                  'Remove tomorrow keeps protection on today. Urgent removal needs confirmation. Scheduled windows apply even with time left.',
                ),
              ],
            ),
          if (b.removing)
            const Text('Removed tomorrow')
          else if (b.nextMinutes != null)
            Text(
              b.nextEnabled == true
                  ? 'Tomorrow · ${b.nextMinutes} min${quiz ? ' · +${b.nextExtension} min' : ''}'
                  : 'Turns off tomorrow',
            ),
          if (b.partial) const Text('Partial usage history'),
          if (locked)
            AppButton(
              variant: AppButtonVariant.secondary,
              onPressed: () => lockedActions(context, b),
              icon: const Icon(Icons.lock_outline),
              child: const Text("Locked · View options"),
            ),
        ], padding: 14),
      ),
    );
  }
}

class Limits extends StatelessWidget {
  const Limits(this.s, {super.key});
  final Overview s;
  @override
  Widget build(BuildContext context) => Body([
    const Heading('Plan your time', 'App limits'),
    for (final b in s.budgets)
      BudgetCard(b, s.quizMode, onTap: () => editBudget(context, b.app, b)),
    AppButton(
      variant: AppButtonVariant.primary,
      onPressed: () => context.push('/picker'),
      icon: const Icon(Icons.add),
      child: const Text('Choose an app'),
    ),
    smallSpace,
    AppButton(
      variant: AppButtonVariant.outlined,
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const RemovalPicker()),
      ),
      icon: const Icon(Icons.remove),
      child: const Text('Remove an app'),
    ),
    const SizedBox(height: 32),
    Text('Scheduled windows', style: Theme.of(context).textTheme.titleLarge),
    smallSpace,
    if (!s.quizMode)
      const ExpansionTile(
        title: Text('How limits work'),
        children: [
          Text(
            'Scheduled windows pause selected apps even with time left. Review removal options under Remove an app.',
          ),
        ],
      ),
    space,
    for (final w in s.windows) ...[
      Sheet([
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Wrap(
            spacing: 6,
            children: [Text(w.title), StatusPill(w.enabled ? 'On' : 'Off')],
          ),
          subtitle: Text(
            '${clock(w.startMinute)} – ${clock(w.endMinute)}\n${w.days.map((i) => days[i - 1]).join(' · ')}',
          ),
          isThreeLine: true,
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => context.push('/window', extra: w),
        ),
      ]),
      space,
    ],
    AppButton(
      variant: AppButtonVariant.secondary,
      onPressed: s.budgets.isEmpty ? null : () => context.push('/window'),
      icon: const Icon(Icons.schedule),
      child: const Text('Add a scheduled window'),
    ),
    if (s.budgets.isEmpty) const Text('Choose an app first.'),
  ]);
}

Future<bool?> editBudget(
  BuildContext context,
  Choice app, [
  Budget? previous,
]) => showDialog<bool>(
  context: context,
  builder: (_) => _BudgetDialog(app, previous),
);

class _BudgetDialog extends ConsumerStatefulWidget {
  const _BudgetDialog(this.app, this.previous);
  final Choice app;
  final Budget? previous;
  @override
  ConsumerState<_BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends ConsumerState<_BudgetDialog> {
  late final minutes = TextEditingController(
    text: '${widget.previous?.nextMinutes ?? widget.previous?.minutes ?? 30}',
  );
  late bool enabled =
      widget.previous?.nextEnabled ?? widget.previous?.enabled ?? true;
  late int extension =
      widget.previous?.nextExtension ?? widget.previous?.extension ?? 5;
  String? error;
  bool saving = false;
  @override
  void dispose() {
    minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.app.label),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: minutes,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Daily minutes',
            helperText: '1 to 1,440',
            errorText: error,
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final n in [15, 30, 60])
              AppChip.action(
                label: Text('$n'),
                onPressed: () => minutes.text = '$n',
              ),
          ],
        ),
        if (ref.watch(today).valueOrNull?.quizMode == true) ...[
          space,
          const Text('Time per correct answer'),
          smallSpace,
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 5, label: Text('+5 min')),
              ButtonSegment(value: 10, label: Text('+10 min')),
            ],
            showSelectedIcon: false,
            selected: {extension},
            onSelectionChanged: saving
                ? null
                : (v) {
                    if (v.single != extension) AppHaptics.select();
                    setState(() => extension = v.single);
                  },
          ),
        ],
        if (widget.previous != null) ...[
          if (!saving) RemoveButton(widget.previous!),
          AppToggle(
            contentPadding: EdgeInsets.zero,
            title: const Text('Daily limit'),
            value: enabled,
            onChanged: (v) => setState(() => enabled = v),
          ),
          const Text(
            'Stricter settings apply now. More time or disabling a limit starts tomorrow.',
          ),
        ],
      ],
    ),
    actions: [
      AppButton(
        variant: AppButtonVariant.text,
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      AppButton(
        variant: AppButtonVariant.primary,
        compact: true,
        status: saving ? AppButtonStatus.loading : AppButtonStatus.idle,
        onPressed: saving
            ? null
            : () async {
                final value = int.tryParse(minutes.text) ?? 0;
                if (value < 1 || value > 1440) {
                  setState(() => error = 'Choose 1 to 1,440');
                  return;
                }
                setState(() => saving = true);
                final ok = await commit(
                  context,
                  ref,
                  (a) => a.budget(widget.app, value, enabled, extension),
                );
                if (!context.mounted) return;
                if (ok) {
                  Navigator.pop(context, true);
                } else {
                  setState(() => saving = false);
                }
              },
        child: const Text('Save'),
      ),
    ],
  );
}

class Picker extends ConsumerStatefulWidget {
  const Picker({super.key});
  @override
  ConsumerState<Picker> createState() => _PickerState();
}

class _PickerState extends ConsumerState<Picker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final used =
        ref
            .watch(today)
            .valueOrNull
            ?.budgets
            .map((b) => b.app.packageId)
            .toSet() ??
        {};
    return Scaffold(
      appBar: AppBar(title: const Text('Choose an app')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: TextField(
                onChanged: (v) => setState(() => query = v.toLowerCase()),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search apps',
                ),
              ),
            ),
            Expanded(
              child: ref
                  .watch(installed)
                  .when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (_, _) => Center(
                      child: AppButton(
                        variant: AppButtonVariant.text,
                        onPressed: () => ref.invalidate(installed),
                        child: const Text('Retry loading apps'),
                      ),
                    ),
                    data: (all) {
                      final list = all
                          .where(
                            (a) =>
                                (a.label.toLowerCase().contains(query) ||
                                    a.packageId.contains(query)) &&
                                !used.contains(a.packageId),
                          )
                          .toList();
                      if (list.isEmpty) {
                        return const Center(
                          child: Text('No matching apps to add.'),
                        );
                      }
                      return ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final app = list[i];
                          return ListTile(
                            title: Text(app.label),
                            subtitle: Text(app.packageId),
                            trailing: const Icon(Icons.add_circle_outline),
                            onTap: () async {
                              final saved = await editBudget(context, app);
                              if (saved == true && context.mounted) {
                                context.pop();
                              }
                            },
                          );
                        },
                      );
                    },
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
