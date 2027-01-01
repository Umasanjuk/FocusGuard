import 'package:http/http.dart' as http;
import '../../core/cloud/auth_client.dart';
import '../../core/cloud/sync_service.dart';
import '../../shared/widgets/ui.dart';

String cloudMessage(CloudError e) => switch (e.status) {
  0 => 'Configure a secure cloud endpoint for this build.',
  401 => 'Please sign in again.',
  403 => switch (e.denial) {
    Denial.contacts => 'Check your account contacts.',
    Denial.eligibility =>
      'This profile is not eligible for live uploads. Age restrictions may apply.',
    Denial.identity => 'This cloud account does not match your local profile.',
    Denial.ownership => 'Sync refused. Check record ownership and permissions.',
    null => 'This account cannot perform that action.',
  },
  429 => 'Request or daily upload limit reached. Try again later.',
  409 => 'Conflict. Tap Sync Now to review the latest cloud changes.',
  413 => 'Choose a file under 10 MiB.',
  422 when e.denial == Denial.contacts =>
    'Enter a valid account email and a phone number with country code before linking.',
  422 =>
    'Check your details or file format. Use at least 12 characters for a new password.',
  _ => 'Cloud request failed. Your local focus rules are still available.',
};

class CloudPage extends ConsumerStatefulWidget {
  const CloudPage({super.key, this.restore = false});
  final bool restore;
  @override
  ConsumerState<CloudPage> createState() => _CloudState();
}

class _CloudState extends ConsumerState<CloudPage> {
  final password = TextEditingController();
  final email = TextEditingController();
  final phone = TextEditingController();
  bool missingEmail = false, missingPhone = false;
  bool get incomplete => missingEmail || missingPhone;
  final client = http.Client();
  late final auth = AuthClient(ref.read(api) as AppDatabase, client);
  late final service = SyncService(auth);
  bool busy = false, linked = false;
  String? pending;
  AppButtonStatus status(String action) => busy && pending == action
      ? AppButtonStatus.loading
      : AppButtonStatus.idle;
  String message = 'Checking this device…';
  List<Json> notes = [];
  List<RowData> restores = [];
  @override
  void initState() {
    super.initState();
    if (!cloudEnabled) return;
    run(() async {
      linked = await auth.session() != null;
      if (!linked && !widget.restore) {
        final person = (await ref.read(today.future)).profile;
        if (!mounted || person == null) return 'Local profile unavailable.';
        missingEmail = !ProfileContacts.validEmail(person.email);
        missingPhone = !ProfileContacts.validPhone(person.phone);
        email.text = person.email;
        phone.text = person.phone;
      }
      final cursor = (await (await auth.store.database).query(
        'sync_metadata',
      )).single['last_sync_cursor'];
      return linked
          ? (cursor == null
                ? 'Ready to sync'
                : 'Last server update · ${DateTime.parse(cursor as String).toLocal()}')
          : 'Your limits work offline.';
    });
  }

  @override
  void dispose() {
    password.dispose();
    email.dispose();
    phone.dispose();
    client.close();
    super.dispose();
  }

  Future<void> run(Future<String> Function() task, {String? action}) async {
    if (busy) return;
    setState(() {
      pending = action;
      busy = true;
    });
    try {
      message = await task();
    } on CloudError catch (e) {
      message = cloudMessage(e);
      if (e.status == 401) linked = false;
    } catch (_) {
      message =
          'Could not finish. Check your connection or file and try again. Offline protection continues.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<String> sync() async {
    await service.sync();
    if (mounted) ref.invalidate(today);
    notes = (await auth.call('study-notes') as List<dynamic>).cast<Json>();
    restores = await service.restorations();
    return restores.isEmpty
        ? 'Up to date'
        : 'Re-added limits stay on this device until you restore them to the cloud.';
  }

  Future<void> confirmRestore(RowData row) async {
    final revision = row['server_updated_at'] as String?;
    if (revision == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Restore ${row['app_label']}?'),
        content: Text(
          'Cloud deletion: ${DateTime.parse(revision).toLocal()}. '
          'Sync this ${row['daily_limit_minutes']}-minute limit to your devices? '
          'Old schedules will stay removed.',
        ),
        actions: [
          AppButton(
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Keep local'),
          ),
          AppButton(
            variant: AppButtonVariant.primary,
            compact: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Restore limit'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await run(() async {
        restores = [];
        await service.restore(row);
        return sync();
      });
    }
  }

  void connect(bool login) => run(() async {
    if (!login && incomplete) {
      if (!ProfileContacts.complete(email.text.trim(), phone.text)) {
        throw const CloudError(422, Denial.contacts);
      }
      await auth.store.completeContacts(email.text, phone.text);
      missingEmail = missingPhone = false;
      if (!mounted) return 'Contacts saved';
      ref.invalidate(today);
    }
    await auth.link(
      password.text,
      login: login,
      email: login && (widget.restore || missingEmail)
          ? email.text.trim()
          : null,
    );
    linked = true;
    if (!mounted) return 'Connected';
    password.clear();
    ref.invalidate(today);
    final result = await sync();
    if (mounted && widget.restore) Navigator.pop(context);
    return result;
  }, action: login ? "login" : "link");
  @override
  Widget build(BuildContext context) => !cloudEnabled
      ? Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Offline edition')),
        )
      : Scaffold(
          appBar: AppBar(title: const Text('Account & sync')),
          body: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Heading(
                linked ? 'Cloud connected' : 'Private by default',
                linked ? 'Cloud sync' : 'Connect your account',
              ),
              if (busy) const LinearProgressIndicator(),
              space,
              Text(message),
              space,
              if (!linked) ...[
                Text(
                  widget.restore
                      ? 'Restore your existing profile and rules on this device.'
                      : 'Linking sends your profile, usage and quiz history over HTTPS. Your age and protection mode stay locked.',
                ),
                space,
                if (incomplete)
                  const Text(
                    'Linking saves these account contacts on this device before registration. Display-only edits stay separate.',
                  ),
                if (widget.restore || incomplete)
                  TextField(
                    enabled: !busy && (widget.restore || missingEmail),
                    controller: email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                if (incomplete)
                  TextField(
                    controller: phone,
                    enabled: !busy && missingPhone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Account phone with country code',
                    ),
                  ),
                TextField(
                  controller: password,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
                space,
                if (!widget.restore)
                  AppButton(
                    variant: AppButtonVariant.primary,
                    onPressed: busy ? null : () => connect(false),
                    status: status('link'),
                    child: Text(
                      incomplete
                          ? 'Save contacts and link'
                          : 'Link this profile',
                    ),
                  ),
                smallSpace,
                AppButton(
                  variant: widget.restore
                      ? AppButtonVariant.primary
                      : AppButtonVariant.secondary,
                  onPressed: busy ? null : () => connect(true),
                  status: status('login'),
                  child: const Text('Sign in'),
                ),
              ] else ...[
                AppButton(
                  variant: AppButtonVariant.primary,
                  onPressed: busy ? null : () => run(sync, action: "sync"),
                  icon: const Icon(Icons.sync),
                  status: status('sync'),
                  child: const Text('Sync Now'),
                ),
                for (final row in restores)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row['app_label'] as String,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        row['server_updated_at'] == null
                            ? 'Revision unavailable. Sync again.'
                            : 'Only on this device',
                      ),
                      AppButton(
                        variant: AppButtonVariant.text,
                        onPressed: busy || row['server_updated_at'] == null
                            ? null
                            : () => confirmRestore(row),
                        child: const Text('Restore to cloud'),
                      ),
                    ],
                  ),
                space,
                Sheet([
                  Text(
                    'Study notes',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  space,
                  const Text(
                    'Upload a PDF, PNG, JPEG or WebP up to 10 MiB. Notes may be sent to the configured AI provider. Sync again to collect your questions.',
                  ),
                  space,
                  AppButton(
                    variant: AppButtonVariant.secondary,
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            final file = await auth.store.bridge.pickNote();
                            if (file == null) return 'No file selected';
                            await auth.call('study-notes/upload', file: file);
                            notes =
                                (await auth.call('study-notes')
                                        as List<dynamic>)
                                    .cast<Json>();
                            return 'Upload accepted';
                          }, action: 'upload'),
                    icon: const Icon(Icons.upload_file),
                    status: status('upload'),
                    child: const Text('Upload study notes'),
                  ),
                  for (final doc in notes)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(doc['original_filename'] as String),
                      subtitle: Text(
                        doc['failure_reason'] as String? ??
                            '${doc['status']} · ${doc['generated_question_count']} questions',
                      ),
                    ),
                ]),
                AppButton(
                  variant: AppButtonVariant.text,
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          await auth.store.bridge.saveSession(null);
                          linked = false;
                          notes = [];
                          return 'Signed out. Local data remains on this device.';
                        }, action: 'logout'),
                  status: status('logout'),
                  child: const Text('Sign out'),
                ),
              ],
            ],
          ),
        );
}
