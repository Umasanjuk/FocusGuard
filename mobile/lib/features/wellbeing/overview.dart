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
  Future<void> edit(BuildContext context, WidgetRef ref, Report r) async {
    final form = GlobalKey<FormState>();
    int? value = r.tomorrow ?? r.goal;
    final target = await showDialog<int>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Daily goal'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(r.goal == null ? 'Starts today' : 'Changes start tomorrow'),
              space,
              TextFormField(
                initialValue: value?.toString(),
                decoration: const InputDecoration(labelText: 'Minutes'),
                keyboardType: TextInputType.number,
                validator: (s) {
                  value = int.tryParse(s?.trim() ?? '');
                  return value == null || value! < 1 || value! > 1440
                      ? 'Enter 1–1440 minutes'
                      : null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(dialog, value);
            },
            child: const Text('Save goal'),
          ),
        ],
      ),
    );
    if (target == null || !context.mounted) return;
    try {
      final db = await (ref.read(api) as AppDatabase).database;
      await WellbeingRepository(db).saveGoal(target, DateTime.now());
      if (context.mounted) ref.invalidate(reports);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save your goal. Please try again.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(reports(Period.today));
    final r = data.valueOrNull;
    if (r == null) {
      return Text(
        data.isLoading ? 'Reading screen time…' : 'Screen time unavailable',
      );
    }
    final goal = r.goal == null ? null : r.goal! * 60000;
    final used = r.total;
    final delta = r.difference;
    final blocked = state.budgets
        .where((b) => b.gate != null && !['OPEN', 'PROTECTED'].contains(b.gate))
        .length;
    final progress = goal == null ? 0.0 : used / goal;
    return Sheet([
      Text("Today's overview", style: Theme.of(context).textTheme.titleLarge),
      space,
      if (r.partial)
        Text(
          state.usage
              ? 'Partial tracking · recorded time only'
              : 'Usage Access unavailable · last recorded time',
        ),
      smallSpace,
      UsageRing(
        [progress],
        reading(used),
        'Total screen time ${reading(used)}${goal == null ? '' : ', ${(100 * progress).round()} percent of daily goal'}',
        diameter: 132,
      ),
      smallSpace,
      const Center(child: Text('Total screen time')),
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
      TextButton(
        onPressed: () => edit(context, ref, r),
        child: Text(goal == null ? 'Set a daily goal' : 'Edit daily goal'),
      ),
      const Divider(),
      Text(
        'Most used · ${r.apps.isEmpty ? 'No use recorded' : '${r.apps.first.label} · ${reading(r.apps.first.ms)}'}',
      ),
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
    ]);
  }
}
