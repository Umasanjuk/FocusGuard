import 'achievements.dart';
import 'dart:async';
import '../../shared/widgets/ui.dart';
import 'wellbeing_repository.dart';
import 'progress.dart';

String motivation(Report r) {
  if (r.partial) return 'Partial tracking — comparison paused';
  final now = DateTime.now();
  final yesterday =
      r.progress.days[dateKey(DateTime(now.year, now.month, now.day - 1))];
  if (yesterday?['discipline_result'] == 1) {
    return 'You met yesterday’s goal. Keep that rhythm going.';
  }
  if (yesterday?['discipline_result'] == 0) {
    return 'Yesterday ran a little long. A fresh start is enough.';
  }
  if (r.progress.visits.current >= 3) {
    return 'You’ve checked in for ${r.progress.visits.current} days. Small steps add up.';
  }
  if (r.apps.isNotEmpty &&
      r.apps.first.ms > 3600000 &&
      r.apps.first.ms * 2 > r.total) {
    return 'Much of your time went to ${r.apps.first.label}. Try a short pause.';
  }
  if ((r.difference ?? 0) > 0) {
    return 'A little more time back for yourself today.';
  }
  if ((r.difference ?? 0) < 0) {
    return 'A busier day on screen. Take a breath when you can.';
  }
  return 'Building your baseline';
}

class CheckIn extends ConsumerStatefulWidget {
  const CheckIn(this.progress, this.refresh, {super.key});
  final Progress progress;
  final VoidCallback refresh;
  @override
  ConsumerState<CheckIn> createState() => _CheckInState();
}

class _CheckInState extends ConsumerState<CheckIn> with WidgetsBindingObserver {
  Timer? timer;
  bool busy = false;
  bool get checked =>
      widget.progress.days[dateKey(DateTime.now())]?['consistency_result'] == 1;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    arm();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    arm();
  }

  void arm() {
    timer?.cancel();
    if (!checked &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      timer = Timer(const Duration(seconds: 3), () => record(false));
    }
  }

  Future<void> record(bool explicit) async {
    if (!mounted ||
        checked ||
        busy ||
        ModalRoute.of(context)?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    if (!explicit &&
        (box == null ||
            !box.hasSize ||
            box.localToGlobal(Offset.zero).dy >=
                MediaQuery.sizeOf(context).height ||
            box.localToGlobal(Offset.zero).dy + box.size.height <= 0)) {
      return;
    }
    final app = ref.read(api);
    if (app is! AppDatabase) return;
    busy = true;
    try {
      final repo = WellbeingRepository(await app.database);
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      await repo.checkIn(DateTime.now());
      if (mounted) widget.refresh();
    } catch (_) {
      if (mounted && explicit) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save check-in. Try again.')),
        );
      }
    } finally {
      busy = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: AppButton(
      variant: AppButtonVariant.text,
      onPressed: checked ? null : () => record(true),
      icon: Icon(checked ? Icons.check_circle : Icons.today),
      child: Text(checked ? 'Checked in today' : 'Check in today'),
    ),
  );
}

class Heatmap extends StatefulWidget {
  const Heatmap(this.progress, {super.key});
  final Progress progress;
  @override
  State<Heatmap> createState() => _HeatmapState();
}

class _HeatmapState extends State<Heatmap> {
  bool goals = false, expanded = false;
  DateTime month = DateTime.now();
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), first = DateTime(month.year, month.month);
    final streak = goals ? widget.progress.goals : widget.progress.visits;
    final colors = Theme.of(context).colorScheme;
    final locale = MaterialLocalizations.of(context);
    Widget cell(DateTime day) {
      final row = widget.progress.days[dateKey(day)];
      final today = dateKey(day) == dateKey(now);
      if (day.isAfter(now)) return const SizedBox.shrink();
      final result = row?[goals ? 'discipline_result' : 'consistency_result'];
      final status = result == 1
          ? 'Achieved'
          : result == 0
          ? 'Missed'
          : today
          ? 'In progress'
          : row == null
          ? 'Unknown'
          : 'Partial or ineligible';
      final label =
          '${locale.formatFullDate(day)} · ${today ? "Today · " : ""}$status';
      void show() {
        if (!expanded) {
          setState(() => expanded = true);
        }
        showModalBottomSheet<void>(
          context: context,
          useSafeArea: true,
          builder: (_) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.titleMedium),
                if (row != null) ...[
                  Text('Tracking · ${row['coverage']}'),
                  Text('Total · ${(row['total_ms'] as int) ~/ 60000} min'),
                  Text(
                    'Counted · ${(row['goal_counted_ms'] as int) ~/ 60000} min',
                  ),
                  Text('Goal · ${row['target_minutes'] ?? "None"}'),
                  Text(
                    row['checked_at_ms'] != null
                        ? 'Checked in'
                        : row['qualified_focus_ms'] != null
                        ? 'Verified focus'
                        : 'No check-in recorded',
                  ),
                ],
              ],
            ),
          ),
        );
      }

      return Semantics(
        label: label,
        button: true,
        onTap: show,
        excludeSemantics: true,
        child: InkWell(
          onTap: show,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: today
                  ? Border.all(color: colors.primary, width: 2)
                  : null,
              borderRadius: BorderRadius.circular(AppDimensions.cell),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FittedBox(
                  child: Text(
                    '${day.day}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                Icon(
                  result == 1
                      ? Icons.check_circle
                      : result == 0
                      ? Icons.close
                      : today
                      ? Icons.today
                      : Icons.remove_circle_outline,
                  color: result == 1
                      ? colors.primary
                      : result == 0
                      ? AppColors.of(context).warning
                      : colors.outline,
                  size: 16,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Sheet([
      Row(
        children: [
          Expanded(
            child: Text(
              'Streak calendar',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          AppIconButton(
            tooltip: expanded ? 'Show recent week' : 'Show full month',
            onPressed: () => setState(() {
              expanded = !expanded;
              month = now;
            }),
            icon: Icon(
              expanded ? Icons.unfold_less : Icons.calendar_month_outlined,
            ),
          ),
        ],
      ),
      Wrap(
        spacing: 6,
        children: [
          for (final option in [false, true])
            AppChip(
              label: Text(option ? 'Discipline' : 'Consistency'),
              selected: goals == option,
              onSelected: (_) => setState(() => goals = option),
            ),
        ],
      ),
      if (!expanded)
        Row(
          children: [
            for (int i = -6; i <= 0; i++)
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: cell(DateTime(now.year, now.month, now.day + i)),
                ),
              ),
          ],
        )
      else ...[
        Row(
          children: [
            AppIconButton(
              tooltip: 'Previous month',
              onPressed: () =>
                  setState(() => month = DateTime(first.year, first.month - 1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                locale.formatMonthYear(first),
                textAlign: TextAlign.center,
              ),
            ),
            AppIconButton(
              tooltip: 'Next month',
              onPressed: first.month == now.month && first.year == now.year
                  ? null
                  : () => setState(
                      () => month = DateTime(first.year, first.month + 1),
                    ),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Table(
          children: [
            TableRow(
              children: [
                for (final day in ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                  Center(child: Text(day)),
              ],
            ),
            for (
              var offset = 2 - first.weekday;
              offset <= DateTime(first.year, first.month + 1, 0).day;
              offset += 7
            )
              TableRow(
                children: [
                  for (var i = offset; i < offset + 7; i++)
                    SizedBox(
                      height: 54,
                      child:
                          i < 1 ||
                              DateTime(first.year, first.month, i).month !=
                                  first.month
                          ? null
                          : cell(DateTime(first.year, first.month, i)),
                    ),
                ],
              ),
          ],
        ),
      ],
      smallSpace,
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, count) in [
            ('Current Streak', streak.current),
            ('Best Streak', streak.best),
            ('Total Days', streak.total),
          ])
            Expanded(
              child: Column(
                children: [
                  Text(
                    '$count',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelMedium,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
        ],
      ),
      space,
      MilestoneProgress(streak),
      smallSpace,
      if (expanded)
        const Text(
          'Streaks cross months and years. Total Days counts qualifying days in retained history.',
        ),
      if (expanded) ...[
        const Text('✓ Achieved   × Missed   − Partial or unknown   □ Today'),
        Text(
          goals
              ? 'Fully tracked days within your eligible goal count after midnight. Partial days pause your streak.'
              : 'Check in or complete five minutes of verified focus.',
        ),
      ],
      if (expanded) GalleryLink(progress: widget.progress),
    ], padding: 14);
  }
}
