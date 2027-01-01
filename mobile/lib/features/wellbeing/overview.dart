import '../profile/personal.dart';
import 'progress_view.dart';
import 'achievements.dart';
import 'goal_editor.dart';
import 'dart:async';
import '../../shared/widgets/ui.dart';
import 'wellbeing_repository.dart';
import 'screen_time_data_source.dart';
import 'charts.dart';

final reports = FutureProvider.autoDispose.family<Report?, Period>((
  ref,
  period,
) async {
  final app = ref.watch(api);
  if (app is! AppDatabase) return null;
  final source = sourceFor(app);
  if (!source.localReports) return null;
  final timer = Timer(const Duration(minutes: 1), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  final db = await app.database;
  final valid = await source.refresh();
  return WellbeingRepository(db).load(period, DateTime.now(), available: valid);
});

class TodayOverview extends ConsumerWidget {
  const TodayOverview(this.state, {super.key, this.insights});
  final Overview state;
  final VoidCallback? insights;
  Future<void> edit(
    BuildContext context,
    WidgetRef ref,
    Report r, [
    String? action,
  ]) async {
    try {
      final repo = WellbeingRepository(
        await (ref.read(api) as AppDatabase).database,
      );
      if (!context.mounted) return;
      if (action == 'Accept' || action == 'Keep current') {
        await repo.saveGoal(
          r.progress.offer!['suggested_minutes'] as int,
          DateTime.now(),
          exclusions: r.progress.exclusions,
          offer: r.progress.offer,
          keep: action == 'Keep current',
        );
        if (action == 'Accept') AppHaptics.confirm();
      } else {
        await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => GoalEditor(
              r,
              repo,
              modify: action == 'Modify',
              showReminders: action == 'Reminders',
            ),
          ),
        );
      }
      if (context.mounted) ref.invalidate(reports);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to update your goal. Please refresh.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final local = ref.watch(personal).valueOrNull;
    final name = local?.name(state.profile!) ?? state.profile?.fullName;
    final data = ref.watch(reports(Period.today));
    final r = data.valueOrNull;
    if (r == null) {
      return Text(
        data.isLoading ? 'Reading screen time…' : 'Screen time unavailable',
      );
    }
    final goal = r.goal == null ? null : r.goal! * 60000;
    final used = r.counted ?? r.total;
    final delta = r.difference;
    final blocked = state.budgets
        .where((b) => b.gate != null && !['OPEN', 'PROTECTED'].contains(b.gate))
        .length;
    final progress = goal == null ? 0.0 : used / goal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CelebrationQueue(r.progress, name: name),
        InkWell(
          onTap: () => edit(context, ref, r),
          child: Sheet([
            Row(
              children: [
                Expanded(
                  child: Text(
                    "Today's overview",
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const Icon(Icons.edit_outlined, size: 18),
              ],
            ),
            UsageRing(
              [progress],
              reading(used),
              'Daily goal, ${reading(used)} counted',
              diameter: 166,
            ),
            Text(
              goal == null
                  ? 'Set a daily goal'
                  : '${reading(goal)} goal · ${reading((goal - used).abs())} ${used > goal ? "over" : "left"}',
              textAlign: TextAlign.center,
            ),
            if (r.tomorrow != null)
              Text('Tomorrow · ${reading(r.tomorrow! * 60000)}'),
            if (r.partial)
              Text(
                state.usage
                    ? 'Partial tracking · recorded time only'
                    : 'Usage Access unavailable · last recorded time',
                style: TextStyle(color: AppColors.of(context).warning),
              ),
          ], padding: 14),
        ),
        smallSpace,
        InkWell(
          onTap: insights,
          child: Sheet([
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Screen time · ${reading(r.total)}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
            smallSpace,
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 12,
                child: r.total == 0
                    ? ColoredBox(color: AppColors.of(context).highest)
                    : Row(
                        children: [
                          for (final (i, app) in r.distribution.indexed)
                            if (app.ms > 0)
                              Expanded(
                                flex: app.ms,
                                child: Tooltip(
                                  message: '${app.label} · ${reading(app.ms)}',
                                  child: ColoredBox(
                                    color: palette(context)[i],
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                              ),
                        ],
                      ),
              ),
            ),
            smallSpace,
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                StatusPill(
                  delta == null
                      ? 'No matching coverage yesterday'
                      : delta == 0
                      ? 'Same as yesterday by ${r.through}'
                      : '${reading(delta.abs())} ${delta > 0 ? "less" : "more"} than yesterday by ${r.through}',
                ),
                if (blocked > 0) StatusPill('$blocked blocked'),
              ],
            ),
          ], padding: 14),
        ),
        smallSpace,
        Heatmap(r.progress),
        CheckIn(r.progress, () => ref.invalidate(reports)),
        Text(
          name == null || r.partial
              ? motivation(r)
              : '$name · ${motivation(r)}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        if (r.progress.offer case final offer?) ...[
          smallSpace,
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.of(context).raised,
              borderRadius: BorderRadius.circular(AppDimensions.compactCard),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Suggested goal · ${offer['suggested_minutes']} min based on a ${offer['baseline_minutes']} min median',
                ),
                Wrap(
                  children: [
                    for (final action in ['Accept', 'Modify', 'Keep current'])
                      AppButton(
                        variant: action == 'Accept'
                            ? AppButtonVariant.secondary
                            : AppButtonVariant.text,
                        onPressed: () => edit(context, ref, r, action),
                        child: Text(action),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
        ExpansionTile(
          title: const Text('What counts?'),
          children: [
            const Text(
              'FocusGuard, Home and system overlays are excluded. Your goal also respects your exclusions.',
            ),
            if (r.apps.isNotEmpty)
              Text(
                'Most used · ${r.apps.first.label} · ${reading(r.apps.first.ms)}',
              ),
          ],
        ),
      ],
    );
  }
}
