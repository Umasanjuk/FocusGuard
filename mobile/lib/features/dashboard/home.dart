import '../wellbeing/overview.dart';
import '../wellbeing/achievements.dart';
import '../wellbeing/visual_analytics.dart';
import '../study_mode/focus_page.dart';
import '../study_mode/study_insights.dart';
import '../study_mode/focus_interruption_controller.dart';
import '../../shared/widgets/hold_action.dart';
import '../study_mode/study_controller.dart';
import '../permissions/usage_diagnostics.dart';
import '../cloud/cloud_page.dart';
import '../../shared/widgets/ui.dart';
import '../app_limits/limits.dart';

class Home extends ConsumerStatefulWidget {
  const Home({super.key, required this.state});
  final Overview state;
  @override
  ConsumerState<Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<Home> {
  int tab = 0;
  static const channel = AndroidFocusInterruptionController.channel;
  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler((call) async {
      if (call.method == 'studyRoute') await routeStudy();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) routeStudy();
    });
  }

  Future<void> routeStudy() async {
    String? target;
    try {
      target = await channel.invokeMethod<String>('consumeStudyRoute');
    } catch (_) {
      return;
    }
    if (!mounted || target == null) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() => tab = 1);
    if (target == 'exit') {
      final c = ref.read(focusController);
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (sheet) => SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ListenableBuilder(
            listenable: c,
            builder: (_, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (c.display?.active == true)
                  HoldAction('Emergency Exit', () {
                    Navigator.pop(sheet);
                    c.checkpoint(exit: true);
                  })
                else
                  Text(c.busy ? 'Checking your session…' : 'No active session'),
                TextButton(
                  onPressed: () => Navigator.pop(sheet),
                  child: const Text('Return to Study'),
                ),
              ],
            ),
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    ref.watch(focusController);
    return Scaffold(
      bottomNavigationBar: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              for (final (index, item) in const [
                (Icons.wb_twilight_outlined, 'Today'),
                (Icons.timelapse_rounded, 'Focus'),
                (Icons.tune, 'Limits'),
                (Icons.bar_chart_rounded, 'Insights'),
                (Icons.person_outline, 'Profile'),
              ].indexed)
                Expanded(
                  child: Semantics(
                    selected: index == tab,
                    button: true,
                    child: InkWell(
                      onTap: () => setState(() => tab = index),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 3,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedContainer(
                              duration: motion(context, 180),
                              width: 54,
                              height: 32,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                color: index == tab
                                    ? Theme.of(
                                        context,
                                      ).colorScheme.secondaryContainer
                                    : Colors.transparent,
                              ),
                              child: Icon(
                                item.$1,
                                color: index == tab
                                    ? Theme.of(
                                        context,
                                      ).colorScheme.onSecondaryContainer
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                item.$2,
                                softWrap: false,
                                maxLines: 1,
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(studyData);
          ref.invalidate(reports);
          ref.invalidate(today);
          await ref.read(today.future);
        },
        child: AnimatedSwitcher(
          duration: motion(context, 240),
          child: KeyedSubtree(
            key: ValueKey(tab),
            child: [
              Dashboard(s, () => setState(() => tab = 2)),
              const FocusPage(),
              Limits(s),
              Insights(s),
              ProfilePage(s),
            ][tab],
          ),
        ),
      ),
    );
  }
}

class Dashboard extends StatelessWidget {
  const Dashboard(this.s, this.openLimits, {super.key});
  final Overview s;
  final VoidCallback openLimits;
  @override
  Widget build(BuildContext context) {
    final first = s.profile!.fullName.trim().split(RegExp(r'\s+')).first;
    return Body([
      Heading(
        'FocusGuard    /    ${MaterialLocalizations.of(context).formatShortDate(DateTime.parse(s.day))}',
        'Hello, $first.',
      ),
      TodayOverview(s),
      space,
      Sheet([
        ProtectionStatus(s.health),
        if (!s.notifications)
          const Text(
            'Protection alerts unavailable. Enable notifications in Protection setup.',
          ),
      ], padding: 14),
      const SizedBox(height: 26),
      Row(
        children: [
          Expanded(
            child: Text(
              'Daily limits',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          if (s.budgets.isNotEmpty)
            IconButton(
              tooltip: 'Add an app',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => context.push('/picker'),
            ),
        ],
      ),
      space,
      if (s.budgets.isEmpty)
        Sheet([
          const Text('Start with one app you often open without thinking.'),
          space,
          FilledButton(
            onPressed: () => context.push('/picker'),
            child: const Text('Choose an app'),
          ),
        ]),
      for (final b in s.budgets) BudgetCard(b, s.quizMode),
      if (s.budgets.isNotEmpty)
        OutlinedButton(
          onPressed: openLimits,
          child: const Text('Manage limits'),
        ),
    ]);
  }
}

class Insights extends StatelessWidget {
  const Insights(this.s, {super.key});
  final Overview s;
  @override
  Widget build(BuildContext context) {
    return Body([
      const Heading('Screen time', 'Your patterns'),
      VisualAnalytics(s.budgets),
      space,
      const StudyInsights(),
    ]);
  }
}

class ProfilePage extends ConsumerWidget {
  const ProfilePage(this.s, {super.key});
  final Overview s;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = s.profile!;
    final w = s.wellness;
    Future<void> wellness(Wellness update) =>
        commit(context, ref, (a) => a.setWellness(update));
    return Body([
      Heading('Private profile', p.fullName),
      const GalleryLink(),
      ListTile(
        leading: const Icon(Icons.shield_outlined),
        title: const Text('Protection Health'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/setup'),
      ),
      ListTile(
        leading: const Icon(Icons.cloud_outlined),
        title: const Text('Account & cloud sync'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const CloudPage()),
        ),
      ),
      Sheet([
        Text(p.email),
        Text(p.phone),
        space,
        Text(
          'Age at signup · ${p.age} · Locked',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          s.quizMode
              ? 'Cognitive friction · 3 lives per app'
              : 'Gentle wellness · Calm lock',
        ),
      ]),
      space,
      if (!s.quizMode) ...[
        Sheet([
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('20-20-20 reminders'),
            subtitle: const Text(
              'After 20 minutes, look 20 feet away for 20 seconds.',
            ),
            value: w.remind,
            onChanged: (v) => wellness(
              Wellness(
                remind: v,
                startMinute: w.startMinute,
                endMinute: w.endMinute,
              ),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bedtime wind-down'),
            subtitle: Text(
              w.startMinute == null
                  ? 'Off'
                  : '${clock(w.startMinute!)} to ${clock(w.endMinute!)}',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () async {
              final start = await pickTime(context, w.startMinute ?? 1320);
              if (start == null || !context.mounted) return;
              final end = await pickTime(context, w.endMinute ?? 420);
              if (end != null && start != end && context.mounted) {
                await wellness(
                  Wellness(
                    remind: w.remind,
                    startMinute: start,
                    endMinute: end,
                  ),
                );
              }
            },
          ),
          if (w.startMinute != null)
            TextButton(
              onPressed: () => wellness(Wellness(remind: w.remind)),
              child: const Text('Turn off bedtime'),
            ),
          if (!s.notifications)
            const Text(
              'Allow notifications in protection setup to receive reminders.',
            ),
        ]),
        space,
      ],
      OutlinedButton(
        onPressed: () => context.push('/setup'),
        child: const Text('Protection setup'),
      ),
      space,
      const Text(
        'Sync shares your profile, rules, usage and answers with your linked account. Erasing local data leaves cloud records intact.',
      ),
      space,
      TextButton(
        onPressed: () async {
          if (await confirm(
                context,
                'Erase all local data?',
                'Your profile, limits, schedules, answers and usage history will be permanently removed. Android permissions are managed separately.',
                'Erase everything',
              ) &&
              context.mounted) {
            await commit(context, ref, (a) => a.erase());
          }
        },
        child: Text(
          'Erase my data',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    ]);
  }
}
