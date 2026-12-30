import 'package:http/http.dart' as http;
import '../../core/cloud/auth_client.dart';
import '../../core/cloud/sync_service.dart';
import '../../shared/widgets/ui.dart';

class CloudPage extends ConsumerStatefulWidget {
  const CloudPage({super.key, this.restore = false});
  final bool restore;
  @override
  ConsumerState<CloudPage> createState() => _CloudState();
}

class _CloudState extends ConsumerState<CloudPage> {
  final password = TextEditingController();
  final email = TextEditingController();
  final client = http.Client();
  late final auth = AuthClient(ref.read(api) as AppDatabase, client);
  late final service = SyncService(auth);
  bool busy = false, linked = false;
  String message = 'Checking this device…';
  List<Json> notes = [];
  List<RowData> restores = [];
  @override
  void initState() {
    super.initState();
    run(() async {
      linked = await auth.session() != null;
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
    client.close();
    super.dispose();
  }

  Future<void> run(Future<String> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
    });
    try {
      message = await task();
    } on CloudError catch (e) {
      message = switch (e.status) {
        0 => 'Configure a secure cloud endpoint for this build.',
        401 => 'Please sign in again.',
        403 => 'This cloud account does not match your local profile.',
        409 => 'Conflict. Tap Sync Now to review the latest cloud changes.',
        413 => 'Choose a file under 10 MiB.',
        422 =>
          'Check your details or file format. Use at least 12 characters for a new password.',
        _ =>
          'Cloud request failed. Your local focus rules are still available.',
      };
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
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Keep local'),
          ),
          FilledButton(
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
    await auth.link(
      password.text,
      login: login,
      email: widget.restore ? email.text.trim() : null,
    );
    linked = true;
    if (!mounted) return 'Connected';
    password.clear();
    ref.invalidate(today);
    final result = await sync();
    if (mounted && widget.restore) Navigator.pop(context);
    return result;
  });
  @override
  Widget build(BuildContext context) => Scaffold(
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
          if (widget.restore)
            TextField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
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
            FilledButton(
              onPressed: busy ? null : () => connect(false),
              child: const Text('Link this profile'),
            ),
          OutlinedButton(
            onPressed: busy ? null : () => connect(true),
            child: const Text('Sign in'),
          ),
        ] else ...[
          FilledButton.icon(
            onPressed: busy ? null : () => run(sync),
            icon: const Icon(Icons.sync),
            label: const Text('Sync Now'),
          ),
          for (final row in restores)
            ListTile(
              title: Text(row['app_label'] as String),
              subtitle: Text(
                row['server_updated_at'] == null
                    ? 'Revision unavailable. Sync again.'
                    : 'Only on this device',
              ),
              trailing: TextButton(
                onPressed: busy || row['server_updated_at'] == null
                    ? null
                    : () => confirmRestore(row),
                child: const Text('Restore to cloud'),
              ),
            ),
          space,
          Sheet([
            Text('Study notes', style: Theme.of(context).textTheme.titleLarge),
            space,
            const Text(
              'Upload a PDF, PNG, JPEG or WebP up to 10 MiB. Notes may be sent to the configured AI provider. Sync again to collect your questions.',
            ),
            space,
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final file = await auth.store.bridge.pickNote();
                      if (file == null) return 'No file selected';
                      await auth.call('study-notes/upload', file: file);
                      notes = (await auth.call('study-notes') as List<dynamic>)
                          .cast<Json>();
                      return 'Upload accepted';
                    }),
              icon: const Icon(Icons.upload_file),
              label: const Text('Upload study notes'),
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
          TextButton(
            onPressed: busy
                ? null
                : () => run(() async {
                    await auth.store.bridge.saveSession(null);
                    linked = false;
                    notes = [];
                    return 'Signed out. Local data remains on this device.';
                  }),
            child: const Text('Sign out'),
          ),
        ],
      ],
    ),
  );
}
