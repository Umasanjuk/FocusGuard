import '../../shared/widgets/ui.dart';
import 'wellbeing_repository.dart';
import 'progress.dart';

class GoalEditor extends StatefulWidget {
  const GoalEditor(
    this.report,
    this.repo, {
    this.modify = false,
    this.showReminders = false,
    super.key,
  });
  final Report report;
  final WellbeingRepository repo;
  final bool modify, showReminders;
  @override
  State<GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<GoalEditor> {
  final remindersKey = GlobalKey();
  @override
  void initState() {
    super.initState();
    if (widget.showReminders) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = remindersKey.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignment: .15);
      });
    }
  }

  late final p = widget.report.progress;
  late final excluded = {...p.exclusions};
  late var minutes =
      (widget.modify
              ? p.offer!['suggested_minutes']
              : widget.report.tomorrow ?? widget.report.goal)
          ?.toString() ??
      '';
  late var floor = p.prefs['suggested_floor_minutes']?.toString() ?? '90';
  late bool adaptive = p.prefs['adaptive_enabled'] == 1,
      reminders = p.prefs['reminders_enabled'] == 1;
  late int cap = p.prefs['reminder_cap'] as int? ?? 1;
  late int start = p.prefs['quiet_start_minute'] as int? ?? 1260,
      end = p.prefs['quiet_end_minute'] as int? ?? 480;
  String? error;
  bool saving = false;
  Future<void> save() async {
    final target = int.tryParse(minutes), minimum = int.tryParse(floor);
    if (target == null ||
        target < 1 ||
        target > 1440 ||
        minimum == null ||
        minimum < 60 ||
        minimum > 480) {
      setState(
        () => error = 'Enter a goal of 1–1440 and a floor of 60–480 minutes.',
      );
      return;
    }
    setState(() => saving = true);
    try {
      await widget.repo.saveGoal(
        target,
        DateTime.now(),
        exclusions: excluded,
        offer: p.offer,
        preferences: {
          'suggested_floor_minutes': minimum,
          'adaptive_enabled': adaptive ? 1 : 0,
          'reminders_enabled': reminders ? 1 : 0,
          'reminder_cap': cap,
          'quiet_start_minute': start,
          'quiet_end_minute': end,
        },
      );
      if (mounted) {
        AppHaptics.confirm();
        Navigator.pop(context, true);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = 'Unable to save. Refresh and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Daily goal')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Changes to your target and exclusions start tomorrow. Discipline requires a goal within 125% of typical usage (90 min minimum ceiling, 8 h maximum).',
          ),
          TextFormField(
            initialValue: minutes,
            decoration: const InputDecoration(labelText: 'Daily minutes'),
            keyboardType: TextInputType.number,
            onChanged: (v) => minutes = v,
          ),
          for (final (label, apps) in [
            ('Essential apps', essentialApps),
            ('Verified study phases', studyApps),
          ])
            ExpansionTile(
              title: Text(label),
              subtitle: Text('${excluded.intersection(apps).length} excluded'),
              children: [
                for (final app in apps)
                  CheckboxListTile(
                    title: Text(
                      const {
                            'com.android.dialer': 'Phone',
                            'com.google.android.dialer': 'Phone by Google',
                            'com.android.incallui': 'Call screen',
                            'com.android.contacts': 'Contacts',
                            'com.android.mms': 'Messages',
                            'com.google.android.apps.messaging':
                                'Google Messages',
                            'com.google.android.apps.maps': 'Maps',
                            'com.google.android.apps.docs.editors.docs':
                                'Google Docs',
                            'com.google.android.apps.classroom': 'Classroom',
                            'com.microsoft.office.onenote': 'OneNote',
                            'org.kiwix.kiwixmobile': 'Kiwix',
                            'org.wikipedia': 'Wikipedia',
                            'com.ichi2.anki': 'AnkiDroid',
                            'com.duolingo': 'Duolingo',
                            'com.google.android.apps.books': 'Play Books',
                            'org.khanacademy.android': 'Khan Academy',
                          }[app] ??
                          app,
                    ),
                    value: excluded.contains(app),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        excluded.add(app);
                      } else {
                        excluded.remove(app);
                      }
                    }),
                  ),
              ],
            ),
          const Text(
            'Only listed study companions used during verified, completed focus periods qualify. Breaks count normally.',
          ),
          AppToggle(
            title: const Text('Weekly suggestions'),
            value: adaptive,
            onChanged: (v) => setState(() => adaptive = v),
          ),
          if (adaptive)
            TextFormField(
              initialValue: floor,
              decoration: const InputDecoration(labelText: 'Minimum minutes'),
              keyboardType: TextInputType.number,
              onChanged: (v) => floor = v,
            ),
          AppToggle(
            key: remindersKey,
            title: const Text('Gentle reminders'),
            value: reminders,
            onChanged: (v) => setState(() => reminders = v),
          ),
          if (reminders) ...[
            const Text(
              'Requires notifications. Silent during Study Mode and Do Not Disturb.',
            ),
            AppToggle(
              title: const Text('Allow two per day'),
              value: cap == 2,
              onChanged: (v) => setState(() => cap = v ? 2 : 1),
            ),
            for (final isStart in [true, false])
              AppButton(
                variant: AppButtonVariant.text,
                onPressed: () async {
                  final n = isStart ? start : end;
                  final time = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(hour: n ~/ 60, minute: n % 60),
                  );
                  if (mounted && time != null) {
                    setState(() {
                      final m = time.hour * 60 + time.minute;
                      if (isStart) {
                        start = m;
                      } else {
                        end = m;
                      }
                    });
                  }
                },
                child: Text(
                  'Quiet hours ${isStart ? "from" : "until"} ${clock(isStart ? start : end)}',
                ),
              ),
          ],
          if (error != null) Text(error!),
          AppButton(
            variant: AppButtonVariant.primary,
            status: saving ? AppButtonStatus.loading : AppButtonStatus.idle,
            onPressed: saving ? null : save,
            child: const Text('Save goal'),
          ),
        ],
      ),
    ),
  );
}
