import '../../shared/widgets/ui.dart';
import '../../shared/widgets/hold_action.dart';
import 'locked_app.dart';

Future<bool> confirmRemoval(
  BuildContext context,
  Set<String> packages,
  String label,
) async {
  return await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => _Removal(packages, label),
      ) ??
      false;
}

class _Removal extends ConsumerStatefulWidget {
  const _Removal(this.packages, this.label);
  final Set<String> packages;
  final String label;
  @override
  ConsumerState<_Removal> createState() => _RemovalState();
}

class _RemovalState extends ConsumerState<_Removal> {
  bool busy = false, urgent = false;
  String reason = 'Unspecified';
  Future<void> submit(bool now) async {
    if (busy) return;
    setState(() {
      urgent = now;
      busy = true;
    });
    final ok = await commit(
      context,
      ref,
      (api) =>
          api.removeRestrictions(widget.packages, now: now, reason: reason),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Remove ${widget.label}?',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          space,
          const Text(
            'This removes the daily restriction and scheduled window links. Usage and answers stay in your history.',
          ),
          space,
          AppButton(
            variant: AppButtonVariant.primary,
            status: busy && !urgent
                ? AppButtonStatus.loading
                : AppButtonStatus.idle,
            onPressed: busy ? null : () => submit(false),
            child: const Text('Remove tomorrow'),
          ),
          const Text(
            'Keep today’s protection until local midnight.',
            textAlign: TextAlign.center,
          ),
          space,
          ExpansionTile(
            title: const Text('Optional reason · device only'),
            children: [
              Wrap(
                spacing: 6,
                children: [
                  for (final tag in [
                    'Urgent',
                    'Work/Study',
                    'No longer needed',
                  ])
                    AppChip(
                      label: Text(tag),
                      selected: reason == tag,
                      onSelected: (on) =>
                          setState(() => reason = on ? tag : 'Unspecified'),
                    ),
                ],
              ),
            ],
          ),
          smallSpace,
          HoldAction(
            'Remove now (urgent / needed)',
            busy ? null : () => submit(true),
          ),
        ],
      ),
    ),
  );
}

class RemoveButton extends StatelessWidget {
  const RemoveButton(this.budget, {super.key});
  final Budget budget;
  @override
  Widget build(BuildContext context) => AppButton(
    variant: AppButtonVariant.destructive,
    icon: const Icon(Icons.remove_circle_outline),
    child: const Text('Remove restriction'),
    onPressed: () async {
      if (await confirmRemoval(context, {
            budget.app.packageId,
          }, budget.app.label) &&
          context.mounted) {
        Navigator.pop(context);
      }
    },
  );
}

class RemovalPicker extends ConsumerStatefulWidget {
  const RemovalPicker({super.key});
  @override
  ConsumerState<RemovalPicker> createState() => _RemovalPickerState();
}

class _RemovalPickerState extends ConsumerState<RemovalPicker> {
  final selected = <String>{};
  String query = '';
  @override
  Widget build(BuildContext context) {
    final data = ref.watch(today).valueOrNull;
    final apps = data?.budgets ?? <Budget>[];
    final matches = apps
        .where(
          (b) =>
              b.app.label.toLowerCase().contains(query) ||
              b.app.packageId.contains(query),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Remove an app')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: TextField(
                onChanged: (v) => setState(() => query = v.toLowerCase()),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search apps',
                ),
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(
                        apps.isEmpty
                            ? 'No app restrictions to remove.'
                            : 'No matching apps.',
                      ),
                    )
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, i) {
                        final b = matches[i], pkg = b.app.packageId;
                        final locked = isLocked(b);
                        return CheckboxListTile(
                          secondary: LauncherIcon(pkg, locked: locked),
                          title: Text(b.app.label),
                          subtitle: Text(
                            '${duration(b.secondsUsed)} used · ${locked
                                ? "Locked"
                                : b.enabled
                                ? "Available"
                                : "Off"}${data?.quizMode == true ? " · ${b.lives} of 3 lives" : ""}',
                          ),
                          value: selected.contains(pkg),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              selected.add(pkg);
                            } else {
                              selected.remove(pkg);
                            }
                          }),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: AppButton(
                variant: AppButtonVariant.primary,
                onPressed: selected.isEmpty
                    ? null
                    : () async {
                        if (await confirmRemoval(
                              context,
                              Set.of(selected),
                              selected.length == 1
                                  ? 'this restriction'
                                  : '${selected.length} restrictions',
                            ) &&
                            context.mounted) {
                          Navigator.pop(context);
                        }
                      },
                child: Text('Review removal (${selected.length})'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
