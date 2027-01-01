import '../../core/cloud/auth_client.dart' show cloudEnabled;
import '../cloud/cloud_page.dart';
import '../../shared/widgets/ui.dart';

class Onboarding extends ConsumerStatefulWidget {
  const Onboarding({super.key});
  @override
  ConsumerState<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends ConsumerState<Onboarding> {
  final form = GlobalKey<FormState>();
  final fields = List.generate(4, (_) => TextEditingController());
  bool saving = false;
  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (!form.currentState!.validate() || saving) return;
    final values = fields.map((c) => c.text.trim()).toList();
    final p = Person(
      fullName: values[0],
      email: values[1],
      phone: ProfileContacts.phone(values[2]),
      age: int.parse(values[3]),
    );
    final protection = p.mode == ProtectionMode.cognitive
        ? 'Cognitive friction gives you three lives per app each day. A correct answer earns extra time.'
        : 'Gentle wellness pauses apps at their limits and offers rest reminders.';
    final ok = await confirm(
      context,
      'Confirm age ${p.age}?',
      '$protection\n\nYour age and mode are permanent for this profile, even after a birthday.',
      'Confirm and save',
    );
    if (!ok || !mounted) return;
    final router = GoRouter.of(context);
    setState(() => saving = true);
    final saved = await commit(context, ref, (a) => a.register(p));
    if (saved) {
      router.push('/setup');
    } else if (mounted) {
      setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Form(
      key: form,
      child: Body([
        const Align(alignment: Alignment.centerLeft, child: FocusMark()),
        const SizedBox(height: 26),
        const Heading('Welcome to FocusGuard', 'Make room for\nwhat matters.'),
        const Text(
          'Set a daily limit for the apps you reach for on autopilot. FocusGuard helps you pause when time is up.',
        ),
        smallSpace,
        const Text(
          'Email and phone are optional offline and only needed for future cloud sync.',
        ),
        space,
        for (int i = 0; i < 4; i++) ...[
          TextFormField(
            controller: fields[i],
            enabled: !saving,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: [
              const [AutofillHints.name],
              const [AutofillHints.email],
              const [AutofillHints.telephoneNumber],
              null,
            ][i],
            keyboardType: [
              TextInputType.name,
              TextInputType.emailAddress,
              TextInputType.phone,
              TextInputType.number,
            ][i],
            textInputAction: i == 3
                ? TextInputAction.done
                : TextInputAction.next,
            decoration: InputDecoration(
              labelText: [
                'Full name',
                'Email',
                'Phone with country code',
                'Age in years',
              ][i],
              hintText: i == 2 ? '+91 98765 43210' : null,
            ),
            validator: (input) {
              final v = input!.trim();
              if (i == 0 &&
                  (v.isEmpty ||
                      v.length > 120 ||
                      v == ProfileContacts.reserved)) {
                return 'Enter your full name';
              }
              if (i == 1 && v.isNotEmpty && !ProfileContacts.validEmail(v)) {
                return 'Enter a valid email';
              }
              if (i == 2 && v.isNotEmpty && !ProfileContacts.validPhone(v)) {
                return 'Include your country code, e.g. +91';
              }
              if (i == 3 &&
                  (!RegExp(r'^\d{1,3}$').hasMatch(v) ||
                      (int.tryParse(v) ?? 0) < 13 ||
                      (int.tryParse(v) ?? 0) > 120)) {
                return 'This age is outside the supported range.';
              }
              return null;
            },
          ),
          space,
        ],
        if (cloudEnabled)
          AppButton(
            variant: AppButtonVariant.text,
            onPressed: saving
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const CloudPage(restore: true),
                    ),
                  ),
            child: const Text('Restore a cloud account'),
          ),
        Text(
          !cloudEnabled
              ? 'Your profile stays on this device. Age locks after confirmation.'
              : 'Your name, email and phone are saved in your private local profile. They stay on this device unless you link a cloud account. Age locks after confirmation.',
        ),
        space,
        AppButton(
          variant: AppButtonVariant.primary,
          status: saving ? AppButtonStatus.loading : AppButtonStatus.idle,
          onPressed: saving ? null : save,
          child: Text(saving ? 'Saving…' : 'Review profile'),
        ),
      ]),
    ),
  );
}
