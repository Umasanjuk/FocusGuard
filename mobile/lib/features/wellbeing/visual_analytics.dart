import '../../shared/widgets/ui.dart';
import 'overview.dart';
import 'progress_view.dart';
import 'achievements.dart';
import 'charts.dart';
import 'wellbeing_repository.dart';

class VisualAnalytics extends ConsumerStatefulWidget {
  const VisualAnalytics(this.budgets, {super.key});
  final List<Budget> budgets;
  @override
  ConsumerState<VisualAnalytics> createState() => _VisualState();
}

class _VisualState extends ConsumerState<VisualAnalytics> {
  Period period = Period.today;
  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(reports(period));
    final report = snapshot.valueOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final (i, p) in Period.values.indexed)
              ChoiceChip(
                label: Text(const ['Today', 'Yesterday', 'Week', 'Month'][i]),
                showCheckmark: false,
                selected: period == p,
                onSelected: (_) => setState(() => period = p),
              ),
          ],
        ),
        space,
        if (report != null)
          CheckIn(report.progress, () => ref.invalidate(reports)),
        if (report == null)
          Text(
            snapshot.isLoading
                ? 'Reading screen time…'
                : 'Screen time unavailable',
          )
        else
          ReportView(report, period, key: ValueKey(period)),
        if (report != null) GalleryLink(progress: report.progress),
        if (widget.budgets.isNotEmpty) ...[
          space,
          Sheet([
            Text(
              'Today’s selected limits',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final b in widget.budgets) ...[
              space,
              Text(b.app.label),
              Text(
                b.enabled
                    ? '${duration(b.secondsUsed)} of ${duration(b.allowance)}'
                    : 'Paused',
              ),
              if (b.enabled && b.allowance > 0)
                LinearProgressIndicator(
                  value: (b.secondsUsed / b.allowance).clamp(0, 1).toDouble(),
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(8),
                ),
            ],
          ]),
        ],
      ],
    );
  }
}

class ReportView extends StatelessWidget {
  const ReportView(this.report, this.period, {super.key});
  final Report report;
  final Period period;
  @override
  Widget build(BuildContext context) {
    final r = report;
    final groups = r.distribution;
    final total = r.total;
    final title = Theme.of(context).textTheme.titleLarge;
    final multi = period == Period.week || period == Period.month;
    String share(AppUse a) =>
        total == 0 ? '0%' : '${(a.ms * 100 / total).toStringAsFixed(1)}%';
    Widget item(AppUse a) =>
        Text('${a.label} · ${reading(a.ms)} · ${share(a)}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Sheet([
          Text(
            multi
                ? (period == Period.week ? 'Last seven days' : 'Month to date')
                : 'App distribution',
            style: title,
          ),
          if (r.partial)
            const Text('Partial data · missing time is not counted.'),
          space,
          if (total == 0)
            const Text('No screen time recorded for this period.')
          else ...[
            UsageRing(
              [for (final a in groups) a.ms / total],
              reading(total),
              'Screen time ${reading(total)}. ${groups.map((a) => "${a.label} ${share(a)}").join(", ")}',
            ),
            space,
            for (final (i, a) in groups.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Icon(Icons.circle, size: 12, color: palette(context)[i]),
                    const SizedBox(width: 10),
                    Expanded(
                      child: i < 5
                          ? item(a)
                          : ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: item(a),
                              children: [
                                for (final other in r.apps.skip(5)) item(other),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
          ],
        ]),
        space,
        Sheet([
          Text(multi ? 'Average by hour' : 'Hourly activity', style: title),
          if (multi) Text('${r.validDays} complete days'),
          smallSpace,
          if (r.hours.every((h) => h == null))
            const Text('Waiting for covered hours.')
          else
            ActivityPlot(r.hours),
          if (multi) ...[
            space,
            Text('Daily trend', style: title),
            smallSpace,
            if (r.trend.every((v) => v == null))
              const Text('No comparable days yet.')
            else
              ActivityPlot(r.trend, line: true),
          ],
        ]),
        if (r.apps.isNotEmpty) ...[
          space,
          Sheet([
            Text('App breakdown', style: title),
            for (final a in r.apps)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(a.label),
                subtitle: Text(
                  '${reading(a.ms)} · ${a.opens} opens · ${share(a)}',
                ),
                children: [
                  Text(
                    '${a.sessions} daily sessions · Longest ${reading(a.longest)} · Average ${reading(a.sessions == 0 ? 0 : a.ms ~/ a.sessions)}',
                  ),
                ],
              ),
          ]),
        ],
      ],
    );
  }
}
