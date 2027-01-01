import '../../shared/widgets/ui.dart';
import 'study_controller.dart';
import 'focus_interruption_controller.dart';

class InterruptionPanel extends ConsumerWidget {
  const InterruptionPanel(this.controller, {super.key});
  final StudyController controller;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = controller.status;
    final ios = ref.watch(interruptions) is IOSFocusInterruptionController;
    return Sheet([
      Text('Study Blocking · ${s.blocking}'),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text('DND rule · ${s.dnd}'),
        children: [
          if (s.needsReview)
            const Text(
              'Silencing is unconfirmed. Review Modes or Do Not Disturb in Android Settings.',
            ),
          Text(
            'Emergency Contact · ${ios
                ? "Manual"
                : s.contact
                ? "Parents saved"
                : "Not set"}',
          ),
          Text('Notifications · ${s.notifications}'),
        ],
      ),
      if (s.needsReview) const Text('Check Do Not Disturb in Settings.'),
      if (s.contact)
        AppButton(
          variant: AppButtonVariant.success,
          icon: const Icon(Icons.phone_outlined),
          child: const Text('Call Parents'),
          onPressed: () => dialParents(context, controller),
        ),
      AppButton(
        variant: AppButtonVariant.text,
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => InterruptionSetup(controller),
          ),
        ),
        child: Text(
          ios ? 'iOS Study Focus Setup' : 'Priority Conversations Setup',
        ),
      ),
    ]);
  }
}

Future<void> dialParents(BuildContext context, StudyController controller) =>
    _attempt(context, controller.platform.dial);

Future<void> _attempt(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Action unavailable. Check system settings or select the number again.',
          ),
        ),
      );
    }
  }
}

class InterruptionSetup extends ConsumerWidget {
  const InterruptionSetup(this.controller, {super.key});
  final StudyController controller;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (controller.platform is IOSFocusInterruptionController) {
      return const IOSStudyGuide();
    }
    Future<void> settings(String key) =>
        _attempt(context, () => ref.read(api).openSetting(key));
    Future<void> choose() async {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Save a Parents shortcut?'),
          content: const Text(
            'Choose one number. FocusGuard stores an encrypted copy only on this device. Call Parents opens your dialer for you to confirm. This does not star the contact or change DND.',
          ),
          actions: [
            AppButton(
              variant: AppButtonVariant.text,
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            AppButton(
              variant: AppButtonVariant.primary,
              compact: true,
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Agree and choose'),
            ),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
      await _attempt(context, () async {
        if (await controller.platform.pick(consent: true)) {
          await controller.effects();
        }
      });
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Study setup')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final s = controller.status;
          return Body([
            const Heading(
              'Manual setup / Tested by you',
              'Priority Conversations Setup',
            ),
            const Text(
              '1. In Contacts, star the people whose calls should reach you. Repeat callers can include anyone who calls again soon.',
            ),
            space,
            const Text(
              '2. On Android 11 or later, press and hold a recent WhatsApp message notification from a parent. Choose Priority and apply, or open Settings → Notifications → Conversations and select that chat.',
            ),
            space,
            const Text(
              '3. Start a short session. Ask your parent to send a message and call. Android and WhatsApp decide which chats qualify. Other active modes can silence them. FocusGuard cannot inspect senders or verify delivery.',
            ),
            space,
            Sheet([
              Text('FocusGuard DND · ${s.dnd}'),
              if (s.needsReview)
                const Text(
                  'Android may have disabled or paused this rule. Review it in Modes or Do Not Disturb. FocusGuard will respect your changes.',
                ),
              if (s.sdk >= 29) ...[
                AppToggle(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use DND during focus periods'),
                  value: s.enabled,
                  onChanged: (v) =>
                      controller.effects(enabled: v, repeat: s.repeat),
                ),
                AppToggle(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow repeat callers'),
                  value: s.repeat,
                  onChanged: (v) =>
                      controller.effects(enabled: s.enabled, repeat: v),
                ),
                if (s.fields['policyAccess'] != true)
                  AppButton(
                    variant: AppButtonVariant.outlined,
                    onPressed: () => settings('policy'),
                    child: const Text('Open DND access'),
                  ),
                if (s.sdk == 29)
                  const Text(
                    'Starred calls are supported. Priority conversations require Android 11.',
                  ),
              ] else
                const Text(
                  'Set up Do Not Disturb manually in Android settings.',
                ),
            ]),
            space,
            Sheet([
              Text(s.contact ? 'Parents · saved locally' : 'Emergency Contact'),
              AppButton(
                variant: AppButtonVariant.outlined,
                onPressed: choose,
                child: Text(
                  s.contact ? 'Replace contact' : 'Choose phone number',
                ),
              ),
              if (s.contact)
                AppButton(
                  variant: AppButtonVariant.destructive,
                  onPressed: () => controller.effects(clear: true),
                  child: const Text('Remove shortcut'),
                ),
            ]),
            space,
            AppButton(
              variant: AppButtonVariant.outlined,
              onPressed: () => settings('notifications'),
              child: const Text('Session notifications'),
            ),
            if (s.sdk >= 36)
              AppButton(
                variant: AppButtonVariant.text,
                onPressed: () => settings('promotion'),
                child: Text(
                  s.fields['promotion'] == true
                      ? 'Live Update settings'
                      : 'Review Live Update access',
                ),
              ),
            AppButton(
              variant: AppButtonVariant.outlined,
              onPressed: () => context.push('/setup'),
              child: const Text('Usage and Accessibility setup'),
            ),
            AppButton(
              variant: AppButtonVariant.outlined,
              onPressed: () => settings('overlay'),
              child: const Text('Display over other apps'),
            ),
          ]);
        },
      ),
    );
  }
}

class IOSStudyGuide extends StatelessWidget {
  const IOSStudyGuide({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('iOS Study Focus Setup')),
    body: const Body([
      Heading('Manual setup / Tested by you', 'Study Focus'),
      Text(
        'In Settings → Focus, create Study. Under People allow your parents and choose who can call. Review repeated calls.',
      ),
      SizedBox(height: 16),
      Text(
        'Test WhatsApp with your parents. If necessary allow WhatsApp under Apps, which may let other chats through too.',
      ),
      SizedBox(height: 16),
      Text(
        'Turn Study on in Control Center or create a personal Shortcuts automation. FocusGuard cannot toggle system Focus or inspect individual WhatsApp senders.',
      ),
      SizedBox(height: 16),
      Text('App shielding and Focus filters are planned for Step 3.4.'),
    ]),
  );
}
