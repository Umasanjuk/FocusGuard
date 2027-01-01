import '../permissions/tutorials/tutorial_sheet.dart';
import '../profile/portrait.dart';
import '../wellbeing/wellbeing_repository.dart';
import '../../core/cloud/auth_client.dart' show cloudEnabled;
import '../profile/personal.dart';
import '../profile/profile_view.dart';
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
    if (target == 'setup') {
      context.push('/setup');
      return;
    }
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
                AppButton(
                  variant: AppButtonVariant.text,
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
      bottomNavigationBar: AppNavigationBar(
        index: tab,
        onSelect: (index) => setState(() => tab = index),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(studyData);
          ref.invalidate(reports);
          ref.invalidate(today);
          await ref.read(today.future);
        },
        child: AnimatedSwitcher(
          duration: motion(context, AppMotion.page),
          child: KeyedSubtree(
            key: ValueKey(tab),
            child: [
              Dashboard(
                s,
                () => setState(() => tab = 2),
                navigate: (i) => setState(() => tab = i),
              ),
              const FocusPage(),
              Limits(s),
              Insights(s),
              ProfilePage(s, navigate: (i) => setState(() => tab = i)),
            ][tab],
          ),
        ),
      ),
    );
  }
}

class Dashboard extends ConsumerWidget {
  final ValueChanged<int>? navigate;
  const Dashboard(this.s, this.openLimits, {super.key, this.navigate});
  final Overview s;
  final VoidCallback openLimits;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final local = ref.watch(personal).valueOrNull;
    final first =
        local?.name(s.profile!) ??
        s.profile!.fullName.trim().split(RegExp(r'\s+')).first;
    final progress = ref.watch(reports(Period.today)).valueOrNull?.progress;
    final now = DateTime.now();
    DateTime? next;
    String? nextName;
    for (final w in s.windows.where((w) => w.enabled)) {
      for (var i = 0; i <= 7; i++) {
        final d = DateTime(now.year, now.month, now.day + i, 0, w.startMinute);
        if (w.days.contains(d.weekday) &&
            d.isAfter(now) &&
            (next == null || d.isBefore(next))) {
          next = d;
          nextName = w.title;
        }
      }
    }
    return Body([
      Row(
        children: [
          SizedBox.square(dimension: 48, child: Portrait(first, local?.photo)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Hello, $first.',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          GalleryLink(progress: progress, compact: true),
        ],
      ),
      if (progress != null)
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            StatusPill('Consistency · ${progress.visits.current}'),
            StatusPill('Discipline · ${progress.goals.current}'),
          ],
        ),
      space,
      TodayOverview(s, insights: () => navigate?.call(3)),
      smallSpace,
      Sheet([
        ProtectionStatus(s.health),
        if (next != null)
          Text(
            'Next · $nextName · ${MaterialLocalizations.of(context).formatShortDate(next)} ${clock(next.hour * 60 + next.minute)}',
          ),
        if (!s.notifications)
          const Text(
            'Protection alerts unavailable. Enable notifications in Protection setup.',
          ),
      ], padding: 14),
      smallSpace,
      if (s.budgets.isEmpty)
        AppButton(
          variant: AppButtonVariant.text,
          onPressed: () => context.push('/picker'),
          child: const Text('Choose an app'),
        )
      else
        ExpansionTile(
          title: Text(
            s.budgets.length == 1
                ? s.budgets.first.app.label
                : 'Daily limits · ${s.budgets.length}',
          ),
          children: [
            for (final b in s.budgets) BudgetCard(b, s.quizMode),
            AppButton(
              variant: AppButtonVariant.text,
              onPressed: () => context.push('/picker'),
              child: const Text('Add an app'),
            ),
            AppButton(
              variant: AppButtonVariant.secondary,
              onPressed: openLimits,
              child: const Text('Manage limits'),
            ),
          ],
        ),
      AppButton(
        onPressed: () => navigate?.call(1),
        icon: const Icon(Icons.play_arrow_rounded),
        child: const Text('Start focus session'),
      ),
      smallSpace,
    ]);
  }
}

class Insights extends StatelessWidget {
  const Insights(this.s, {super.key});
  final Overview s;
  @override
  Widget build(BuildContext context) {
    return VisualAnalytics(s.budgets, footer: const StudyInsights());
  }
}

class ProfilePage extends ConsumerWidget {
  final ValueChanged<int>? navigate;
  const ProfilePage(this.s, {super.key, this.navigate});
  final Overview s;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = s.profile!;
    final info = ref.watch(personal);
    final local = info.valueOrNull;
    final w = s.wellness;
    Future<void> wellness(Wellness update) =>
        commit(context, ref, (a) => a.setWellness(update));
    final report = ref.watch(reports(Period.today)).valueOrNull;
    return Body([
      if (local == null) Heading('Private profile', p.fullName),
      if (local != null) ProfileDetails(p, local),
      if (info.hasError)
        AppButton(
          variant: AppButtonVariant.outlined,
          onPressed: () => ref.invalidate(personal),
          child: const Text('Retry loading personal information'),
        ),
      const GalleryLink(),
      ListTile(
        leading: const Icon(Icons.shield_outlined),
        title: const Text('Protection Health'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/setup'),
      ),
      for (final entry in const {
        'Daily goal & exclusions': Icons.track_changes,
        'Reminders': Icons.notifications_outlined,
      }.entries)
        ListTile(
          leading: Icon(entry.value),
          title: Text(entry.key),
          onTap: report == null
              ? null
              : () => TodayOverview(s).edit(context, ref, report, entry.key),
        ),
      ListTile(
        leading: const Icon(Icons.school_outlined),
        title: const Text('Setup guides'),
        onTap: () => showGuides(context, ref, (i) => navigate?.call(i)),
      ),
      if (cloudEnabled)
        ListTile(
          leading: const Icon(Icons.cloud_outlined),
          title: const Text('Account & cloud sync'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const CloudPage()),
            );
            if (context.mounted) ref.invalidate(personal);
          },
        ),
      ExpansionTile(
        title: const Text('Privacy & data'),
        children: [
          Text('Account email · ${p.email.isEmpty ? "Not provided" : p.email}'),
          Text('Account phone · ${p.phone.isEmpty ? "Not provided" : p.phone}'),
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
        ],
      ),
      space,
      if (!s.quizMode) ...[
        Sheet([
          AppToggle(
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
            AppButton(
              variant: AppButtonVariant.text,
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
      if (cloudEnabled)
        const Text(
          'Sync shares your profile, rules, usage and answers with your linked account. Erasing local data leaves cloud records intact.',
        ),
      space,
      AppButton(
        variant: AppButtonVariant.destructive,
        onPressed: () async {
          if (await confirm(
                context,
                'Erase all local data?',
                'Your profile, limits, schedules, answers and usage history will be permanently removed. Android permissions are managed separately.',
                'Erase everything',
                destructive: true,
              ) &&
              context.mounted) {
            await commit(context, ref, (a) => a.erase());
          }
        },
        child: const Text('Erase my data'),
      ),
    ]);
  }
}
