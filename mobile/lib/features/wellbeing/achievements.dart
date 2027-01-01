import 'dart:async';
import '../../shared/widgets/ui.dart';
import 'progress.dart';

class MilestoneProgress extends StatelessWidget {
  const MilestoneProgress(this.streak, {super.key});
  final Streak streak;
  @override
  Widget build(BuildContext context) {
    final next = milestones.keys.where((m) => m > streak.current).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          next == null
              ? 'Digital Legend · 365+ days'
              : '${streak.current} / $next days · ${milestones[next]!.$1}',
        ),
        smallSpace,
        LinearProgressIndicator(
          value: next == null ? 1 : streak.current / next,
          borderRadius: BorderRadius.circular(8),
          minHeight: 5,
        ),
      ],
    );
  }
}

class Medal extends StatelessWidget {
  const Medal(
    this.gold,
    this.days, {
    this.earned = true,
    this.size = 50,
    super.key,
  });
  final bool gold, earned;
  final int days;
  final double size;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final premium = days == 365;
    final tint = gold ? AppColors.goldMedal : AppColors.sageMedal;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: earned ? tint : scheme.surfaceContainerHighest,
        border: Border.all(
          width: premium ? 3 : 1,
          color: earned
              ? (premium ? AppColors.medalEdge : tint)
              : scheme.outlineVariant,
        ),
        gradient: earned && premium
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.legend, tint, tint],
              )
            : null,
      ),
      child: Icon(
        !earned
            ? Icons.lock_outline
            : premium
            ? Icons.workspace_premium
            : gold
            ? Icons.shield
            : Icons.local_florist,
        size: size * .54,
        color: earned ? AppColors.medalInk : scheme.onSurfaceVariant,
      ),
    );
  }
}

class GalleryLink extends ConsumerWidget {
  const GalleryLink({this.progress, super.key, this.compact = false});
  final bool compact;
  final Progress? progress;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.workspace_premium_outlined),
      title: const Text('Achievements'),
      subtitle: progress == null ? null : Text('${progress!.xp} Wellbeing XP'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        var data = progress;
        if (data == null) {
          final app = ref.read(api);
          if (app is! AppDatabase) return;
          try {
            final db = await app.database;
            data = await db.transaction((t) async {
              final user = (await t.query(
                'user_profile',
                columns: ['id'],
              )).single['id'];
              return evaluate(t, user, DateTime.now());
            });
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Achievements unavailable. Try again.'),
                ),
              );
            }
            return;
          }
        }
        if (context.mounted) {
          Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => Gallery(data!)),
          );
        }
      },
    );
    return compact
        ? AppIconButton(
            tooltip: 'Achievements',
            icon: link.leading!,
            onPressed: link.onTap,
          )
        : link;
  }
}

class Gallery extends StatelessWidget {
  const Gallery(this.data, {super.key});
  final Progress data;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Achievements')),
    body: Body([
      Sheet([
        Text(
          '${data.xp} Wellbeing XP',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Text('${data.awards.length} of 14 badges earned'),
        const Text('Cosmetic only. Study XP and app limits stay separate.'),
      ]),
      for (final gold in [false, true]) ...[
        space,
        Sheet([
          Text(
            gold ? 'Discipline' : 'Consistency',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          smallSpace,
          MilestoneProgress(gold ? data.goals : data.visits),
          for (final entry in milestones.entries) ...[
            const Divider(height: 28),
            Builder(
              builder: (_) {
                final award = data.awards
                    .where((a) => a.gold == gold && a.days == entry.key)
                    .firstOrNull;
                return Row(
                  children: [
                    Medal(gold, entry.key, earned: award != null),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.value.$1,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '${entry.key} days · ${entry.value.$2 * (gold ? 2 : 1)} XP',
                          ),
                          Text(
                            award == null ? 'Locked' : 'Earned ${award.date}',
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ]),
      ],
    ]),
  );
}

class Celebration extends StatelessWidget {
  const Celebration(this.award, {super.key, this.name, this.history});
  final Progress? history;
  final String? name;
  final Award award;
  @override
  Widget build(BuildContext context) {
    final end = DateTime.parse(award.date);
    final week = [
      for (int i = -6; i <= 0; i++)
        history?.days[dateKey(
          DateTime(end.year, end.month, end.day + i),
        )]?[award.gold ? 'discipline_result' : 'consistency_result'],
    ];
    final tint = award.gold ? AppColors.goldMedal : AppColors.sageMedal;
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: tint.withValues(alpha: .4),
            blurRadius: 30,
            spreadRadius: 5,
          ),
        ],
      ),
      child: Medal(award.gold, award.days, size: 84),
    );
    return AlertDialog(
      scrollable: true,
      title: Text(award.title, textAlign: TextAlign.center),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (name != null)
            Text('Well done, $name!', textAlign: TextAlign.center),
          if (MediaQuery.disableAnimationsOf(context))
            badge
          else
            TweenAnimationBuilder<double>(
              tween: Tween(begin: .65, end: 1),
              duration: const Duration(milliseconds: AppMotion.reveal),
              curve: Curves.easeOutBack,
              builder: (_, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: badge,
            ),
          space,
          Text(
            '${award.days}',
            style: Theme.of(context).textTheme.displayLarge,
            textAlign: TextAlign.center,
          ),
          Text('${award.track} · days'),
          smallSpace,
          Semantics(
            label:
                '${week.where((v) => v == 1).length} qualifying days recorded in the week ending ${award.date}',
            child: Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.all(2),
                      height: 8,
                      decoration: BoxDecoration(
                        color: week[i] == 1
                            ? tint
                            : AppColors.of(context).highest,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          smallSpace,
          Text(
            award.gold
                ? 'Your steady choices add up.'
                : 'You kept making time to focus.',
            textAlign: TextAlign.center,
          ),
          space,
          Text(
            '+${award.points} Wellbeing XP',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        AppButton(
          variant: AppButtonVariant.primary,
          compact: true,
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

// Only mounted on Today. SQLite remains the queue if the tab disappears,
// the device locks, or the process exits before Continue.
class CelebrationQueue extends ConsumerStatefulWidget {
  const CelebrationQueue(this.progress, {super.key, this.name});
  final String? name;
  final Progress progress;
  @override
  ConsumerState<CelebrationQueue> createState() => _CelebrationQueueState();
}

class _CelebrationQueueState extends ConsumerState<CelebrationQueue>
    with WidgetsBindingObserver {
  Timer? delay;
  bool showing = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    schedule();
  }

  @override
  void didUpdateWidget(CelebrationQueue old) {
    super.didUpdateWidget(old);
    schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    schedule();
  }

  @override
  void dispose() {
    delay?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void schedule() {
    if (showing ||
        delay?.isActive == true ||
        !widget.progress.awards.any((a) => a.pending)) {
      return;
    }
    delay = Timer(const Duration(seconds: 2), present);
  }

  bool get calm =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      ModalRoute.of(context)?.isCurrent == true;
  Future<void> present() async {
    if (!calm || showing) return;
    final app = ref.read(api);
    if (app is! AppDatabase) return;
    showing = true;
    try {
      final db = await app.database;
      for (final a in widget.progress.awards.where((a) => a.pending)) {
        if (!calm ||
            !await readyToCelebrate(db, a, app.bridge.celebrationClear) ||
            !mounted ||
            !calm) {
          continue;
        }
        final accepted = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) =>
              Celebration(a, name: widget.name, history: widget.progress),
        );
        if (accepted != true) break;
        await acknowledge(db, a, DateTime.now().millisecondsSinceEpoch);
        if (!mounted) break;
      }
    } catch (e) {
      debugPrint('Celebration deferred (${e.runtimeType})');
    } finally {
      showing = false;
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
