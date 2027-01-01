import '../../../shared/widgets/ui.dart';
import '../../wellbeing/overview.dart';
import '../../wellbeing/wellbeing_repository.dart';
import 'tutorial_catalog.dart';
import 'oem_steps.dart';
import 'tutorial_player.dart';

Future<void> openGuideTarget(
  BuildContext context,
  WidgetRef ref,
  Guide guide, {
  bool managing = false,
  ValueChanged<int>? navigate,
}) async {
  if (!guide.system) {
    if (guide == Guide.daily) {
      final report = await ref
          .read(reports(Period.today).future)
          .catchError((_) => null);
      if (!context.mounted) return;
      if (report == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Daily goal unavailable. Refresh Today and retry.'),
          ),
        );
        return;
      }
      final state = ref.read(today).valueOrNull;
      if (state != null) await TodayOverview(state).edit(context, ref, report);
    } else {
      navigate?.call(guide == Guide.study ? 1 : 2);
    }
    return;
  }
  if (guide.disclosure case final text?) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(guide.title),
        content: Text(text),
        actions: [
          AppButton(
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(managing ? 'Cancel' : 'Not now'),
          ),
          AppButton(
            compact: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(
              guide == Guide.access
                  ? 'Agree and continue'
                  : 'Agree and open settings',
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  await commit(context, ref, (a) => a.openSetting(guide.name));
}

Future<void> showGuide(
  BuildContext context,
  WidgetRef ref,
  Guide guide, {
  ValueChanged<int>? navigate,
}) async {
  final device = await Oem.device();
  if (!context.mounted) return;
  final proceed = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => TutorialSheet(guide, device),
  );
  if (proceed == true && context.mounted) {
    await openGuideTarget(context, ref, guide, navigate: navigate);
  }
}

Future<void> showGuides(
  BuildContext context,
  WidgetRef ref,
  ValueChanged<int> navigate,
) async {
  final selected = await showModalBottomSheet<Guide>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Setup guides')),
            for (final g in Guide.values)
              ListTile(
                leading: const Icon(Icons.play_circle_outline),
                title: Text(g.title),
                onTap: () => Navigator.pop(sheet, g),
              ),
          ],
        ),
      ),
    ),
  );
  if (selected != null && context.mounted) {
    await showGuide(context, ref, selected, navigate: navigate);
  }
}

class TutorialSheet extends StatefulWidget {
  const TutorialSheet(this.guide, this.initial, {super.key});
  final Guide guide;
  final Oem initial;
  @override
  State<TutorialSheet> createState() => _TutorialSheetState();
}

class _TutorialSheetState extends State<TutorialSheet> {
  late Oem device = widget.initial;
  @override
  Widget build(BuildContext context) {
    final guide = widget.guide, steps = device.steps(guide);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(guide.title, style: Theme.of(context).textTheme.titleLarge),
            Text(guide.purpose),
            if (guide.system) ...[
              Wrap(
                spacing: 4,
                children: [
                  for (final d in Oem.values)
                    AppChip(
                      label: Text(d.label),
                      selected: d == device,
                      onSelected: (_) => setState(() => device = d),
                    ),
                ],
              ),
              Text(
                'Menu names vary. Search Settings if a shortcut opens App info.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            space,
            TutorialPlayer(steps, key: ValueKey(device)),
            ExpansionTile(
              title: const Text('Written steps'),
              children: [
                for (final (i, step) in steps.indexed)
                  ListTile(leading: Text('${i + 1}'), title: Text(step)),
              ],
            ),
            if (guide.disclosure != null) Text(guide.disclosure!),
            space,
            AppButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                guide.system
                    ? 'Open Settings'
                    : switch (guide) {
                        Guide.study => 'Open Focus',
                        Guide.daily => 'Edit daily goal',
                        _ => 'Open Limits',
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
