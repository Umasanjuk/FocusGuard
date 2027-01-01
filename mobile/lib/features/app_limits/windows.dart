import '../../shared/widgets/ui.dart';

const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

class WindowEditor extends ConsumerStatefulWidget {
  const WindowEditor({super.key, this.rule});
  final WindowRule? rule;
  @override
  ConsumerState<WindowEditor> createState() => _WindowState();
}

class _WindowState extends ConsumerState<WindowEditor> {
  late final title = TextEditingController(
    text: widget.rule?.title ?? 'Study time',
  );
  late int start = widget.rule?.startMinute ?? 540,
      end = widget.rule?.endMinute ?? 600;
  late bool enabled = widget.rule?.enabled ?? true;
  late final selected = widget.rule?.days.toSet() ?? {1, 2, 3, 4, 5};
  late final packages = widget.rule?.packages.toSet() ?? <String>{};
  String? error;
  bool saving = false;
  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (title.text.trim().isEmpty ||
        start == end ||
        selected.isEmpty ||
        packages.isEmpty) {
      setState(
        () => error =
            'Enter a title, two different times, at least one day and an app.',
      );
      return;
    }
    setState(() => saving = true);
    final rule = WindowRule(
      id: widget.rule?.id ?? '',
      title: title.text.trim(),
      startMinute: start,
      endMinute: end,
      days: selected.toList()..sort(),
      packages: packages.toList(),
      enabled: enabled,
    );
    final ok = await commit(context, ref, (a) => a.saveWindow(rule));
    if (!mounted) return;
    if (ok) {
      context.pop();
    } else {
      setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(today).valueOrNull?.budgets ?? <Budget>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Scheduled window')),
      body: Body([
        TextField(
          controller: title,
          decoration: const InputDecoration(labelText: 'Window name'),
        ),
        space,
        Sheet([
          for (final first in [true, false])
            ListTile(
              title: Text(first ? 'Starts' : 'Ends'),
              trailing: Text(clock(first ? start : end)),
              onTap: () async {
                final value = await pickTime(context, first ? start : end);
                if (value != null && mounted) {
                  setState(() {
                    if (first) {
                      start = value;
                    } else {
                      end = value;
                    }
                  });
                }
              },
            ),
          if (end < start) const StatusPill('Ends the next day'),
          AppToggle(
            title: const Text('Enabled'),
            value: enabled,
            onChanged: (v) => setState(() => enabled = v),
          ),
        ]),
        space,
        const Text('Repeat on'),
        smallSpace,
        Wrap(
          spacing: 8,
          children: [
            for (int i = 1; i <= 7; i++)
              AppChip(
                multiple: true,
                label: Text(days[i - 1]),
                selected: selected.contains(i),
                onSelected: (v) => setState(() {
                  v ? selected.add(i) : selected.remove(i);
                }),
              ),
          ],
        ),
        space,
        Wrap(
          spacing: 8,
          children: [
            const Text('Apps to pause'),
            StatusPill('${packages.length} selected'),
          ],
        ),
        for (final b in list)
          CheckboxListTile(
            title: Text(b.app.label),
            value: packages.contains(b.app.packageId),
            onChanged: (v) => setState(() {
              v == true
                  ? packages.add(b.app.packageId)
                  : packages.remove(b.app.packageId);
            }),
          ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        space,
        AppButton(
          variant: AppButtonVariant.primary,
          status: saving ? AppButtonStatus.loading : AppButtonStatus.idle,
          onPressed: saving ? null : save,
          child: const Text('Save window'),
        ),
        if (widget.rule != null)
          AppButton(
            variant: AppButtonVariant.destructive,
            onPressed: () async {
              if (await confirm(
                    context,
                    'Delete this window?',
                    'Daily budgets will remain in place.',
                    'Delete',
                    destructive: true,
                  ) &&
                  context.mounted) {
                final ok = await commit(
                  context,
                  ref,
                  (a) => a.removeWindow(widget.rule!.id),
                );
                if (ok && context.mounted) context.pop();
              }
            },
            child: const Text('Delete window'),
          ),
      ]),
    );
  }
}
