import '../app_limits/locked_app.dart';
import '../../shared/widgets/ui.dart';
import 'overview.dart';
import 'progress_view.dart';
import 'achievements.dart';
import 'charts.dart';
import 'wellbeing_repository.dart';

class VisualAnalytics extends ConsumerStatefulWidget {
  const VisualAnalytics(this.budgets, {super.key, this.footer});
  final Widget? footer;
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
    final large = MediaQuery.textScalerOf(context).scale(14) > 16;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 3,
              children: [
                for (final (i, p) in Period.values.indexed)
                  AppChip(
                    label: Text(
                      i == 1 && large
                          ? 'Yesterday'
                          : const ['Today', 'Yest', 'Week', 'Month'][i],
                    ),
                    showCheckmark: false,
                    selected: period == p,
                    onSelected: (_) => setState(() => period = p),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Body([
              Text(
                'Your patterns',
                style: Theme.of(context).textTheme.titleLarge,
              ),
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
                        value: (b.secondsUsed / b.allowance)
                            .clamp(0, 1)
                            .toDouble(),
                        minHeight: 7,
                        borderRadius: BorderRadius.circular(8),
                      ),
                  ],
                ]),
              ],
              if (widget.footer != null) ...[space, widget.footer!],
            ]),
          ),
        ],
      ),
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
                          ? DefaultTextStyle.merge(
                              style: TextStyle(
                                fontWeight: i < 3
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                              ),
                              child: item(a),
                            )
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
            AppBreakdown(r.apps, total),
          ]),
        ],
      ],
    );
  }
}

class AppBreakdown extends StatefulWidget {
  const AppBreakdown(this.apps, this.total, {super.key});
  final List<AppUse> apps;
  final int total;
  @override
  State<AppBreakdown> createState() => _AppBreakdownState();
}

class _AppBreakdownState extends State<AppBreakdown> {
  bool expanded = false;
  bool collapsing = false;
  final anchor = GlobalKey();
  @override
  void didUpdateWidget(AppBreakdown old) {
    super.didUpdateWidget(old);
    if (widget.apps.length <= 5) expanded = false;
  }

  bool targetVisible(BuildContext target) {
    final anchorBox = target.findRenderObject() as RenderBox;
    final viewport =
        Scrollable.of(target).context.findRenderObject() as RenderBox;
    return anchorBox.localToGlobal(Offset.zero, ancestor: viewport).dy >= 0;
  }

  Future<void> toggle() async {
    if (collapsing) return;
    if (expanded) {
      collapsing = true;
      final target = anchor.currentContext;
      if (target != null && !targetVisible(target)) {
        await Scrollable.ensureVisible(
          target,
          alignment: .68,

          duration: AppMotion.duration(context, AppMotion.modal),
          curve: AppMotion.settle,
        );
      }
      collapsing = false;
      if (!mounted || !expanded) return;
    }
    setState(() => expanded = !expanded);
  }

  Widget row(AppUse a, int index) {
    final fraction = widget.total == 0 ? 0.0 : a.ms / widget.total;
    final share = '${(fraction * 100).toStringAsFixed(1)}%';
    final highlighted = index < 3;
    final colors = AppColors.of(context);
    return Container(
      key: highlighted
          ? ValueKey('app-breakdown-highlight-${a.package ?? a.label}')
          : null,
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: highlighted
          ? BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(AppDimensions.compactCard),
            )
          : null,
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          key: ValueKey(a.package ?? a),
          tilePadding: EdgeInsets.zero,
          dense: true,
          showTrailingIcon: false,
          title: LayoutBuilder(
            builder: (context, constraints) {
              final style = Theme.of(context).textTheme;
              final inline =
                  constraints.maxWidth >=
                  40 + MediaQuery.textScalerOf(context).scale(14) * 11;
              final badge = DecoratedBox(
                decoration: BoxDecoration(
                  color: highlighted ? colors.surface : colors.raised,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    share,
                    style: style.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: highlighted
                          ? colors.onSecondaryContainer
                          : colors.textSecondary,
                    ),
                  ),
                ),
              );
              final name = Row(
                children: [
                  if (a.package != null) ...[
                    SizedBox.square(
                      dimension: 30,
                      child: FittedBox(
                        child: LauncherIcon(a.package!, locked: false),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      a.label,
                      style: style.labelLarge?.copyWith(
                        fontWeight: highlighted
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (inline) ...[const SizedBox(width: 6), badge],
                ],
              );
              return inline
                  ? name
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [name, const SizedBox(height: 4), badge],
                    );
            },
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${reading(a.ms)} · ${a.opens} ${a.opens == 1 ? 'open' : 'opens'}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: colors.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(
                key: ValueKey('app-breakdown-progress-${a.package ?? a.label}'),
                value: fraction,
                minHeight: highlighted ? 6 : 4,
                color: highlighted ? colors.primary : colors.accentStrong,
                backgroundColor: colors.highest,
              ),
            ],
          ),
          children: [
            Text(
              '${a.sessions} daily sessions · Longest ${reading(a.longest)} · Average ${reading(a.sessions == 0 ? 0 : a.ms ~/ a.sessions)}',
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final apps = widget.apps.toList()..sort((a, b) => b.ms.compareTo(a.ms));
    final duration = AppMotion.duration(context, AppMotion.page);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, a) in apps.take(5).indexed) row(a, index),
        if (apps.length > 5) ...[
          SizedBox(key: anchor, height: 8),
          AnimatedSize(
            alignment: Alignment.topCenter,
            duration: duration,
            curve: AppMotion.settle,
            child: expanded
                ? Column(
                    children: [
                      for (final (index, a) in apps.skip(5).indexed)
                        row(a, index + 5),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
          AppButton(
            variant: AppButtonVariant.secondary,
            compact: true,
            onPressed: toggle,
            icon: AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: duration,
              child: const Icon(Icons.keyboard_arrow_down),
            ),
            child: Text(
              expanded
                  ? 'Show less'
                  : 'Show ${apps.length - 5} more ${apps.length == 6 ? "app" : "apps"}',
            ),
          ),
        ],
      ],
    );
  }
}
