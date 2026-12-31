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
  const TodayOverview(this.state, {super.key});
  final Overview state;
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
            builder: (_) => GoalEditor(r, repo, modify: action == 'Modify'),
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
        Sheet([
          Text(
            "Today's overview",
            style: Theme.of(context).textTheme.titleLarge,
          ),
          space,
          CheckIn(r.progress, () => ref.invalidate(reports)),
          CelebrationQueue(r.progress, name: name),
          space,
          Text(
            name == null || r.partial
                ? motivation(r)
                : '$name · ${motivation(r)}',
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(
              color: r.partial
                  ? AppColors.of(context).warning
                  : (delta ?? 0) > 0
                  ? AppColors.of(context).accentStrong
                  : AppColors.of(context).textSecondary,
            ),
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
          if (r.partial)
            Text(
              state.usage
                  ? 'Partial tracking · recorded time only'
                  : 'Usage Access unavailable · last recorded time',
            ),
          smallSpace,
          UsageRing(
            [progress],
            reading(r.total),
            'Total screen time ${reading(r.total)}${goal == null ? '' : ', ${(100 * progress).round()} percent of daily goal'}',
            diameter: 132,
          ),
          smallSpace,
          const Center(child: Text('Total screen time')),
          const Text('FocusGuard, Home and system overlays are excluded.'),
          if (used != r.total) Text('Counted toward goal · ${reading(used)}'),
          if (goal != null) ...[
            space,
            Text('Daily goal · ${reading(goal)}'),
            Text(
              used > goal
                  ? 'Over goal · ${reading(used - goal)}'
                  : 'Remaining · ${reading(goal - used)}',
            ),
          ],
          if (r.tomorrow != null)
            Text('Tomorrow · ${reading(r.tomorrow! * 60000)}'),
          AppButton(
            variant: AppButtonVariant.text,
            onPressed: () => edit(context, ref, r),
            child: Text(goal == null ? 'Set a daily goal' : 'Edit daily goal'),
          ),
        ]),
        space,
        Heatmap(r.progress),
        space,
        Sheet([
          Text(
            'Most used · ${r.apps.isEmpty ? 'No use recorded' : '${r.apps.first.label} · ${reading(r.apps.first.ms)}'}',
          ),
          const Text('Excludes FocusGuard and the Home screen.'),
          Text('Blocked now · $blocked selected apps'),
          smallSpace,
          Text(
            delta == null
                ? 'Comparison needs matching coverage yesterday.'
                : delta == 0
                ? 'Same as yesterday by ${r.through}'
                : '${reading(delta.abs())} ${delta > 0 ? 'less' : 'more'} than yesterday by ${r.through}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ]),
      ],
    );
  }
}
