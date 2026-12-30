import 'dart:math';
import '../../shared/widgets/ui.dart';
import '../../shared/widgets/hold_action.dart';
import 'study_controller.dart';
import 'study_engine.dart';
import 'scenes.dart';
import 'interruption_setup.dart';
import 'focus_interruption_controller.dart';

class FocusPage extends ConsumerStatefulWidget {
  const FocusPage({super.key});
  @override
  ConsumerState<FocusPage> createState() => _FocusPageState();
}

class _FocusPageState extends ConsumerState<FocusPage> {
  String? _activeSession;
  final rng = Random.secure();
  final subject = TextEditingController(text: 'Physics');
  final duration = TextEditingController(text: '25');
  String preset = 'Pomodoro', scene = scenes.first;
  int cycles = 4, rest = 5, recall = 0;
  bool custom = false;
  final apps = <String, String>{};
  @override
  void dispose() {
    subject.dispose();
    duration.dispose();
    super.dispose();
  }

  Future<void> selectApps() async {
    final selected = Map.of(apps);
    final choices = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .85,
        child: StatefulBuilder(
          builder: (context, update) => Consumer(
            builder: (context, ref, _) => SafeArea(
              child: Column(
                children: [
                  ListTile(
                    title: const Text('Study Apps'),
                    subtitle: Text(
                      '${selected.length} of 5 · Saved on this device',
                    ),
                  ),
                  Expanded(
                    child: ref
                        .watch(installed)
                        .when(
                          loading: () =>
                              const Center(child: CircularProgressIndicator()),
                          error: (_, _) => AppButton(
                            variant: AppButtonVariant.text,
                            onPressed: () => ref.invalidate(installed),
                            child: const Text('Retry'),
                          ),
                          data: (all) => ListView.builder(
                            itemCount: all.length,
                            itemBuilder: (_, i) {
                              final a = all[i],
                                  on = selected.containsKey(a.packageId);
                              return CheckboxListTile(
                                title: Text(a.label),
                                value: on,
                                onChanged: !on && selected.length == 5
                                    ? null
                                    : (value) => update(() {
                                        if (on) {
                                          selected.remove(a.packageId);
                                        } else {
                                          selected[a.packageId] = a.label;
                                        }
                                      }),
                              );
                            },
                          ),
                        ),
                  ),
                  AppButton(
                    variant: AppButtonVariant.primary,
                    onPressed: () => Navigator.pop(context, selected),
                    child: const Text('Save selection'),
                  ),
                  space,
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (mounted && choices != null) {
      setState(() {
        apps
          ..clear()
          ..addAll(choices);
      });
    }
  }

  Future<void> begin(StudyController controller) async {
    final minutes = int.tryParse(duration.text) ?? 0;
    if (minutes < 5 ||
        minutes > 180 ||
        subject.text.trim().isEmpty ||
        subject.text.trim().runes.length > 64) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a subject and 5–180 minutes.')),
      );
      return;
    }
    final snapshot = ref.read(today).asData?.value;
    final conflicts = studyConflicts(snapshot, apps.keys.toSet());
    final ready = controller.status.blocking == 'Ready';
    final proceed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Begin focus?'),
        content: SingleChildScrollView(
          child: Text(
            [
              ready
                  ? 'During focus periods, FocusGuard blocks other apps except Study Apps and protected system tools.'
                  : 'Study Blocking is unavailable. The timer can run without reliable blocking.',
              'Daily limits and scheduled windows still apply to Study Apps.',
              if (conflicts.isNotEmpty)
                'These apps have existing restrictions and may be unavailable — ${conflicts.join(", ")}.',
            ].join('\n\n'),
          ),
        ),
        actions: [
          AppButton(
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          AppButton(
            variant: AppButtonVariant.primary,
            compact: true,
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Start'),
          ),
        ],
      ),
    );
    if (!mounted || proceed != true) return;
    AppHaptics.confirm();
    await controller.begin(
      StudyPlan(
        subject: subject.text.trim(),
        preset: preset,
        scene: scene,
        seed: rng.nextInt(1 << 30),
        minutes: minutes,
        cycles: cycles,
        breakMinutes: cycles > 1 ? rest : 0,
        recall: recall,
        apps: apps.keys.toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(focusController);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.display;
        if (s != null &&
            s.id == _activeSession &&
            s.status == StudyStatus.completed &&
            s.verified) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                ModalRoute.of(context)?.isCurrent == true &&
                WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed) {
              AppHaptics.complete();
            }
          });
        }
        _activeSession = s?.active == true ? s?.id : null;
        final theme = Theme.of(context);
        final mode = s?.plan.scene ?? scene;
        final state = s == null
            ? SceneState.running
            : switch (s.status) {
                StudyStatus.warning => SceneState.warning,
                StudyStatus.completed => SceneState.completed,
                StudyStatus.abandoned => SceneState.failed,
                _ => SceneState.running,
              };
        return Body([
          Heading('${c.xp} Focus XP', 'Focus Mode'),
          if (c.celebration.isNotEmpty)
            Chip(
              avatar: const Icon(Icons.auto_awesome),
              label: Text(
                'Unlocked · ${packs.where((pack) => pack.modes.any(c.celebration.contains)).map((p) => p.name).join(", ")}',
              ),
            ),
          InterruptionPanel(c),
          if (s != null) Text('Distraction attempts · ${s.strikes}'),
          space,
          LivingScene(
            FocusSceneController(
              mode,
              s?.plan.seed ?? 42,
              s?.progress ?? .52,
              state,
              strikes: s?.strikes ?? 0,
            ),
            animate: s?.active == true,
          ),
          smallSpace,
          Text(
            mode,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          space,
          if (c.error != null) ...[
            Text(c.error!),
            AppButton(
              variant: AppButtonVariant.outlined,
              onPressed: () => c.run(c.restore),
              child: const Text('Retry checkpoint'),
            ),
          ],
          if (s == null) ...[
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                AppButton(
                  variant: AppButtonVariant.secondary,
                  onPressed: () async {
                    final picked = await showModalBottomSheet<String>(
                      context: context,
                      useSafeArea: true,
                      isScrollControlled: true,
                      builder: (context) => FractionallySizedBox(
                        heightFactor: .8,
                        child: ListView(
                          padding: const EdgeInsets.all(20),
                          children: [
                            const Heading('Living scenes', 'Choose a scene'),
                            for (final pack in packs) ...[
                              Text(
                                pack.name,
                                style: theme.textTheme.titleMedium,
                              ),
                              for (final name in pack.modes)
                                if (pack.xp == 0 || c.unlocked.contains(name))
                                  ListTile(
                                    title: Text(name),
                                    trailing: Icon(
                                      name == scene
                                          ? Icons.check_circle
                                          : Icons.circle_outlined,
                                    ),
                                    onTap: () => Navigator.pop(context, name),
                                  )
                                else
                                  ListTile(
                                    title: Text(name),
                                    enabled: false,
                                    leading: const Icon(Icons.lock_outline),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Earn focus XP to unlock · ${c.xp} / ${pack.xp} XP',
                                        ),
                                        LinearProgressIndicator(
                                          value: (c.xp / pack.xp).clamp(
                                            0.0,
                                            1.0,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                            ],
                          ],
                        ),
                      ),
                    );
                    if (mounted && picked != null) {
                      setState(() => scene = picked);
                    }
                  },
                  child: const Text('Choose scene'),
                ),
                AppButton(
                  variant: AppButtonVariant.secondary,
                  onPressed: () => setState(
                    () => scene = surprise(
                      scene,
                      rng,
                      previousSession: c.lastScene,
                      unlocked: c.unlocked,
                    ),
                  ),
                  icon: const Icon(Icons.shuffle),
                  child: const Text('Surprise Me'),
                ),
              ],
            ),
            space,
            Sheet([
              Text('Session', style: theme.textTheme.titleLarge),
              smallSpace,
              Wrap(
                spacing: 7,
                children: [
                  for (final entry in const {
                    'Quick Study': (15, 1, 0),
                    'Pomodoro': (25, 4, 5),
                    'Deep Work': (50, 2, 10),
                    'Exam Prep': (90, 1, 15),
                    'Custom': (25, 1, 5),
                  }.entries)
                    AppChip(
                      label: Text(entry.key),
                      selected: preset == entry.key,
                      onSelected: (_) => setState(() {
                        preset = entry.key;
                        duration.text = entry.value.$1.toString();
                        cycles = entry.value.$2;
                        rest = entry.value.$3;
                        custom = preset == 'Custom';
                      }),
                    ),
                ],
              ),
              space,
              const Text('Minutes per focus period'),
              Wrap(
                spacing: 6,
                children: [
                  for (final value in [15, 25, 50, 90])
                    AppChip(
                      label: Text('$value'),
                      selected: !custom && duration.text == '$value',
                      onSelected: (_) => setState(() {
                        duration.text = '$value';
                        custom = false;
                      }),
                    ),
                  AppChip(
                    label: const Text('Other'),
                    selected: custom,
                    onSelected: (_) => setState(() => custom = true),
                  ),
                ],
              ),
              if (custom)
                TextField(
                  controller: duration,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Minutes · 5 to 180',
                  ),
                ),
              _Counter(
                'Cycles',
                cycles,
                1,
                8,
                (n) => setState(() => cycles = n),
              ),
              if (cycles > 1)
                _Counter(
                  'Break (min)',
                  rest,
                  0,
                  60,
                  (n) => setState(() => rest = n),
                ),
              space,
              TextField(
                controller: subject,
                maxLength: 64,
                decoration: const InputDecoration(labelText: 'Subject tag'),
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final tag in ['Physics', 'Math', 'Coding', 'Revision'])
                    AppChip.action(
                      label: Text(tag),
                      onPressed: () => subject.text = tag,
                    ),
                ],
              ),
              space,
              if (c.platform is AndroidFocusInterruptionController)
                AppButton(
                  variant: AppButtonVariant.secondary,
                  onPressed: selectApps,
                  child: Text('Study Apps · ${apps.length} of 5'),
                ),
              if (apps.isNotEmpty) Text(apps.values.join(' · ')),
              _Counter(
                'Active Recall',
                recall,
                0,
                3,
                (n) => setState(() => recall = n),
              ),
              Text(
                recall == 0
                    ? 'Off · optional after focus'
                    : '$recall questions · 5 XP per correct answer',
              ),
            ]),
            space,
            AppButton(
              variant: AppButtonVariant.primary,
              status: c.busy ? AppButtonStatus.loading : AppButtonStatus.idle,
              onPressed: c.busy || c.store == null ? null : () => begin(c),
              child: const Text('Begin focus'),
            ),
          ] else if (s.active) ...[
            Text(
              '${s.plan.subject} · ${s.resting ? "Break" : "Focus"} ${s.cycle} of ${s.plan.cycles}',
              textAlign: TextAlign.center,
            ),
            Text(
              _clock(s.remaining),
              style: theme.textTheme.displaySmall!.copyWith(
                fontSize:
                    MediaQuery.textScalerOf(context).scale(44) >
                        MediaQuery.sizeOf(context).width / 5
                    ? 32
                    : 44,
              ),
              textAlign: TextAlign.center,
            ),
            space,
            LinearProgressIndicator(value: s.progress),
            smallSpace,
            Text(
              '${s.committed ~/ 60000} of ${s.plan.total ~/ 60000} focus minutes',
              textAlign: TextAlign.center,
            ),
            space,
            HoldAction('Emergency Exit', () => c.checkpoint(exit: true)),
          ] else ...[
            Text(
              !s.verified
                  ? 'Timing unverified'
                  : s.status == StudyStatus.completed
                  ? 'Session complete'
                  : 'Session ended',
              style: theme.textTheme.headlineSmall,
            ),
            Text(
              '${s.plan.subject} · ${_clock(s.committed)} focused · +${c.earned} XP',
            ),
            if (!s.verified)
              const Text(
                'The device clock or boot changed. Only your last checkpoint was kept. No XP was awarded.',
              ),
            if (c.questions.isNotEmpty) ...[
              space,
              Text('Active Recall', style: theme.textTheme.titleLarge),
              for (final q in c.questions) ...[
                space,
                Sheet([
                  Text(
                    q['source_type'] == 'BUILTIN'
                        ? 'General-knowledge recall'
                        : 'Your study notes',
                  ),
                  smallSpace,
                  Text(
                    q['question_text'] as String,
                    style: theme.textTheme.titleMedium,
                  ),
                  if (q['selected_option'] == null)
                    for (final key in ['a', 'b', 'c', 'd'])
                      AppButton(
                        variant: AppButtonVariant.outlined,
                        onPressed: c.busy
                            ? null
                            : () =>
                                  c.answer(q['slot'] as int, key.toUpperCase()),
                        child: Text(q['option_$key'] as String),
                      )
                  else ...[
                    Text(
                      q['is_correct'] == 1
                          ? 'Correct · +5 XP'
                          : 'Review this answer',
                    ),
                    Text(q['explanation'] as String),
                  ],
                ]),
              ],
            ],
            space,
            AppButton(
              variant: AppButtonVariant.primary,
              onPressed: c.reset,
              child: const Text('New session'),
            ),
          ],
        ]);
      },
    );
  }

  String _clock(int ms) {
    final sec = (ms / 1000).ceil();
    return '${(sec ~/ 60).toString().padLeft(2, "0")}:${(sec % 60).toString().padLeft(2, "0")}';
  }
}

class _Counter extends StatelessWidget {
  const _Counter(this.label, this.n, this.min, this.max, this.change);
  final String label;
  final int n, min, max;
  final ValueChanged<int> change;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      AppIconButton(
        tooltip: 'Decrease $label',
        onPressed: n > min ? () => change(n - 1) : null,
        icon: const Icon(Icons.remove),
      ),
      Text('$n'),
      AppIconButton(
        tooltip: 'Increase $label',
        onPressed: n < max ? () => change(n + 1) : null,
        icon: const Icon(Icons.add),
      ),
    ],
  );
}

List<String> studyConflicts(Overview? snapshot, Set<String> selected) {
  if (snapshot == null) return [];
  final scheduled = {
    for (final w in snapshot.windows)
      if (w.enabled) ...w.packages,
  };
  return [
    for (final b in snapshot.budgets)
      if (selected.contains(b.app.packageId) &&
          (b.enabled ||
              b.scheduled ||
              scheduled.contains(b.app.packageId) ||
              b.lives == 0))
        b.app.label,
  ];
}
