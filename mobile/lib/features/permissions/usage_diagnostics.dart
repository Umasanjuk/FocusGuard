import 'tutorials/tutorial_catalog.dart';
import 'tutorials/tutorial_sheet.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import '../../core/platform/native_bridge.dart';
import '../../shared/widgets/ui.dart';

const protectionBridge = NativeBridge();

class UsageDiagnostics extends ConsumerStatefulWidget {
  const UsageDiagnostics({super.key});
  @override
  ConsumerState<UsageDiagnostics> createState() => _UsageDiagnosticsState();
}

class _UsageDiagnosticsState extends ConsumerState<UsageDiagnostics> {
  late Future<String?> parity = protectionBridge.parity();
  String? selected;
  String? report;
  bool busy = false, reconciling = false;
  String? problem;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final first = ref.read(today).valueOrNull?.budgets.firstOrNull;
      if (first != null) load(first.app.packageId);
    });
  }

  Future<void> load(String pkg, {bool reconcile = false}) async {
    if (busy) return;
    setState(() {
      selected = pkg;
      reconciling = reconcile;
      busy = true;
      report = null;
      problem = null;
    });
    try {
      if (reconcile) {
        await protectionBridge.rulesChanged();
        if (mounted) ref.invalidate(today);
      }
      report = await protectionBridge.report(pkg);
    } catch (_) {
      problem = 'Unable to read usage. Check Usage access and retry.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final apps = ref.watch(today).valueOrNull?.budgets ?? <Budget>[];
    final pkg = apps.any((b) => b.app.packageId == selected)
        ? selected
        : apps.firstOrNull?.app.packageId;
    return Scaffold(
      appBar: AppBar(title: const Text('Usage Diagnostics')),
      body: Body([
        const MonitoringSummary(),
        smallSpace,
        Sheet([
          Text(
            'Wellbeing Parity',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          FutureBuilder<String?>(
            future: parity,
            builder: (_, s) =>
                Text(s.data ?? (s.hasError ? 'Unavailable' : 'Checking…')),
          ),
          AppButton(
            variant: AppButtonVariant.text,
            onPressed: () => setState(() => parity = protectionBridge.parity()),
            child: const Text('Refresh parity'),
          ),
        ]),
        space,
        if (pkg == null)
          const Text('Add an app limit to inspect its usage.')
        else ...[
          DropdownButton<String>(
            value: pkg,
            isExpanded: true,
            items: [
              for (final b in apps)
                DropdownMenuItem(
                  value: b.app.packageId,
                  child: Text(b.app.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: busy
                ? null
                : (id) {
                    if (id != null) load(id);
                  },
          ),
          space,
          const Text(
            'Android buckets can start before or after midnight. Event time includes foreground time behind the lock. FocusGuard excludes recorded shield time.',
          ),
          space,
          if (busy) const LinearProgressIndicator(),
          if (problem != null) Text(problem!),
          if (report != null && pkg == selected)
            Sheet([SelectableText(report!)]),
          space,
          AppButton(
            variant: AppButtonVariant.primary,
            status: busy && !reconciling
                ? AppButtonStatus.loading
                : AppButtonStatus.idle,
            onPressed: busy ? null : () => load(pkg),
            child: const Text('Refresh breakdown'),
          ),
          AppButton(
            variant: AppButtonVariant.outlined,
            status: busy && reconciling
                ? AppButtonStatus.loading
                : AppButtonStatus.idle,
            onPressed: busy ? null : () => load(pkg, reconcile: true),
            child: const Text("Reconcile today's usage"),
          ),
          AppButton(
            variant: AppButtonVariant.text,
            icon: const Icon(Icons.copy),
            onPressed: report == null || pkg != selected
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: report!));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Report copied to clipboard'),
                        ),
                      );
                    }
                  },
            child: const Text('Copy diagnostic report'),
          ),
          const Text(
            'Reports stay on this device. Copying places package names and times on the system clipboard.',
          ),
        ],
      ]),
    );
  }
}

class ProtectionStatus extends StatefulWidget {
  const ProtectionStatus(this.initial, {super.key});
  final String initial;
  @override
  State<ProtectionStatus> createState() => _ProtectionStatusState();
}

class _ProtectionStatusState extends State<ProtectionStatus> {
  String? current;
  late final AppLifecycleListener lifecycle;
  Timer? timer;
  int request = 0;

  void poll() {
    final token = ++request;
    protectionBridge
        .health()
        .timeout(const Duration(seconds: 3))
        .then((value) {
          if (mounted && token == request) setState(() => current = value);
        })
        .catchError((Object error) {
          if (mounted && token == request) {
            setState(
              () => current = error is MissingPluginException
                  ? null
                  : 'Interrupted',
            );
          }
        });
  }

  void resume() {
    timer?.cancel();
    poll();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => poll());
  }

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: resume,
      onPause: () {
        timer?.cancel();
        request++;
      },
    );
    resume();
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final health = current ?? widget.initial;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        health == 'Active'
            ? Icons.verified_user_outlined
            : Icons.shield_outlined,
      ),
      title: Text('Protection · $health'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/setup'),
    );
  }
}

/// Reads the latest committed snapshot. Opening this card never starts a
/// recovery or refreshes the collector heartbeat.
class MonitoringSummary extends ConsumerStatefulWidget {
  const MonitoringSummary({super.key});
  @override
  ConsumerState<MonitoringSummary> createState() => _MonitoringSummaryState();
}

class _MonitoringSummaryState extends ConsumerState<MonitoringSummary> {
  late final AppLifecycleListener lifecycle;
  Timer? timer;
  Map<String, dynamic>? snapshot;
  bool loading = true;
  int version = 0;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: start, onPause: stop);
    start();
  }

  void start() {
    stop();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 20), (_) => refresh());
  }

  void stop() {
    timer?.cancel();
    version++;
  }

  Future<void> refresh() async {
    final current = ++version;
    Map<String, dynamic>? data;
    try {
      data = await protectionBridge.monitoringSummary().timeout(
        const Duration(seconds: 4),
      );
    } on Exception {
      data = null;
    }
    if (mounted && current == version) {
      setState(() {
        snapshot = data;
        loading = false;
      });
    }
  }

  @override
  void dispose() {
    stop();
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = snapshot;
    final percent = data?['coveragePercent'] as num?;
    final at = data?['at'] as int?;
    final age = data?['tickAge'] as int?;
    final measured = percent == null
        ? 'Unavailable'
        : percent > 0 && percent < .1
        ? '<0.1%'
        : '${(percent * 10).floor() / 10}%';
    String time(String key) {
      final ms = data?[key] as int?;
      if (ms == null) return 'Unavailable';
      return ms > 0 && ms < 1000
          ? '<1 s'
          : '${ms ~/ 3600000}h ${ms ~/ 60000 % 60}m ${ms ~/ 1000 % 60}s';
    }

    return Sheet([
      Row(
        children: [
          Expanded(
            child: Text(
              'Monitoring today',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          AppIconButton(
            tooltip: 'Refresh monitoring',
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      if (data == null)
        Text(
          loading ? 'Checking monitoring…' : 'Monitoring details unavailable',
        )
      else ...[
        Text('Live monitoring · ${data["live"]}'),
        if (age != null && age >= 0)
          Text(
            'Collector heartbeat · ${age ~/ 1000}s ago',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        smallSpace,
        Text(
          'Coverage so far · $measured${data["coverage"] == "PARTIAL" ? " · Partial" : ""}',
        ),
        Text('Live usage · ${time("liveMs")}'),
        Text('Recovered usage · ${time("recoveredMs")}'),
        if ((data['importedMs'] as int? ?? 0) > 0)
          Text('Imported usage · ${time("importedMs")}'),
        smallSpace,
        Text('Latest interruption · ${data["reason"] ?? "None recorded"}'),
        if (at != null)
          Text(
            DateTime.fromMillisecondsSinceEpoch(at).toString().split('.').first,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (data['guide'] == true) ...[
          smallSpace,
          const Text(
            'Repeated gaps around 15 minutes. Background limits may be interrupting monitoring.',
          ),
          AppButton(
            compact: true,
            variant: AppButtonVariant.secondary,
            onPressed: () => showGuide(context, ref, Guide.battery),
            child: const Text('Battery settings guide'),
          ),
          AppButton(
            compact: true,
            variant: AppButtonVariant.text,
            onPressed: () => showGuide(context, ref, Guide.autostart),
            child: const Text('Background activity guide'),
          ),
        ],
        const ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('How to read this'),
          children: [
            Text(
              'Coverage is the share of today with verified monitoring. Recovered history can add usage without restoring coverage. Times use each stored session segment’s original source.',
            ),
          ],
        ),
      ],
    ], padding: 12);
  }
}
