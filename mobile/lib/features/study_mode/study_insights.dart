import 'dart:math';
import 'package:http/http.dart' as http;
import '../../core/cloud/auth_client.dart';
import '../../core/cloud/study_sync.dart';
import '../../shared/widgets/ui.dart';

/// Convert calendar boundaries once. All duration arithmetic is elapsed UTC.
Json localStudy(List<Json> rows, DateTime now) {
  final lower = DateTime(
    now.year,
    now.month,
    now.day - 6,
  ).millisecondsSinceEpoch;
  final upper = now.millisecondsSinceEpoch;
  final days = <DateTime, bool>{};
  final spans = <(int, int, String, String, String)>[];
  int completed = 0, abandoned = 0, correct = 0, total = 0, strikes = 0;
  bool unknown = false;
  for (final row in rows) {
    int n(String k) => row[k] as int;
    final end = n('ended_at_utc_ms');
    if (end > upper) continue;
    final local = DateTime.fromMillisecondsSinceEpoch(end);
    final day = DateTime(local.year, local.month, local.day);
    final verified = row['timing_integrity'] == 'MONOTONIC';
    final finished = row['status'] == 'COMPLETED';
    final known = row['strike_tracking_available'] == true;
    days[day] =
        (days[day] ?? true) &&
        verified &&
        finished &&
        known &&
        n('distraction_strikes') == 0;
    if (end < lower) continue;
    if (finished) {
      completed++;
    } else {
      abandoned++;
    }
    unknown = unknown || !known;
    strikes += n('distraction_strikes');
    total += n('recall_total');
    correct += n('recall_correct');
    if (!verified) continue;
    var start = n('started_at_utc_ms'), left = n('actual_focus_seconds') * 1000;
    final focus = n('focus_minutes') * 60000;
    for (int i = 0; i < n('cycles') && left > 0; i++) {
      final length = min(left, focus);
      spans.add((
        start,
        min(end, start + length),
        row['id'] as String,
        row['mode_id'] as String,
        row['subject_tag'] as String,
      ));
      start += focus + n('break_minutes') * 60000;
      left -= length;
    }
  }
  spans.sort(
    (a, b) => a.$1 == b.$1 ? a.$3.compareTo(b.$3) : a.$1.compareTo(b.$1),
  );
  final modes = <String, int>{}, subjects = <String, int>{};
  var cursor = lower, ms = 0;
  for (final span in spans) {
    final add = span.$2 - max<int>(cursor, span.$1);
    if (add <= 0) continue;
    cursor = span.$2;
    ms += add;
    modes[span.$4] = (modes[span.$4] ?? 0) + add;
    subjects[span.$5] = (subjects[span.$5] ?? 0) + add;
  }
  String? best(Map<String, int> data) => data.isEmpty
      ? null
      : data.keys.reduce((a, b) => data[a]! >= data[b]! ? a : b);
  var date = DateTime(now.year, now.month, now.day);
  DateTime previous() => DateTime(date.year, date.month, date.day - 1);
  if (!days.containsKey(date)) date = previous();
  int streak = 0;
  while (days[date] == true) {
    streak++;
    date = previous();
  }
  return {
    'weekly_focus_seconds': ms ~/ 1000,
    'completed_sessions': completed,
    'abandoned_sessions': abandoned,
    'pure_focus_streak': streak,
    'best_focus_mode': best(modes),
    'top_subject': best(subjects),
    'distraction_strikes': unknown ? null : strikes,
    'recall_accuracy_percent': total == 0 ? null : 100 * correct / total,
  };
}

final studyData = StreamProvider.autoDispose<(String, Json)>((ref) async* {
  final app = ref.watch(api);
  final local = app is AppDatabase
      ? await studySummaries(await app.database)
      : <Json>[];
  final device = localStudy(local, DateTime.now());
  yield ('This device', device);
  if (!cloudEnabled || app is! AppDatabase) return;
  final client = http.Client();
  ref.onDispose(client.close);
  try {
    final auth = AuthClient(app, client);
    if (await auth.session() == null) return;
    final response = await auth.call('analytics/insights') as Json;
    final cloud = response['study'];
    if (cloud is Json && cloud['weekly_focus_seconds'] is int) {
      final pending = await (await app.database).query(
        'study_sessions',
        columns: ['id'],
        where: "sync_status='PENDING'",
        limit: 1,
      );
      yield (
        pending.isEmpty
            ? 'Account · ${response["timezone"]}'
            : 'This device · sync pending',
        pending.isEmpty ? cloud : device,
      );
    }
  } catch (_) {
    // Keep the local snapshot when offline or using a legacy server.
  }
});

class StudyInsights extends ConsumerWidget {
  const StudyInsights({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(studyData);
    final value = snapshot.asData?.value;
    final d = value?.$2;
    final accuracy = d?['recall_accuracy_percent'];
    return Sheet([
      Text('Study Insights', style: Theme.of(context).textTheme.titleLarge),
      smallSpace,
      if (d == null)
        Text(
          snapshot.hasError
              ? 'Study history unavailable'
              : 'Loading study history…',
        )
      else ...[
        Text('${value!.$1} · Last seven days'),
        smallSpace,
        if (d['completed_sessions'] == 0 && d['abandoned_sessions'] == 0)
          const Text('Finish your first session to see study patterns.')
        else ...[
          Text(
            '${duration(d['weekly_focus_seconds'] as int)} focused',
            style: Theme.of(context).textTheme.headlineSmall!.copyWith(
              color: AppColors.of(context).accentStrong,
            ),
          ),
          ExpansionTile(
            title: const Text('Session details'),
            children: [
              Text(
                '${d["completed_sessions"]} completed · ${d["abandoned_sessions"]} abandoned',
              ),
              Text('Top subject · ${d["top_subject"] ?? "—"}'),
              Text('Best scene · ${d["best_focus_mode"] ?? "—"}'),
              Text(
                'Distractions · ${d["distraction_strikes"] ?? "Tracking incomplete"}',
              ),
              Text(
                'Recall · ${accuracy is num ? "${accuracy.round()}%" : "No answers"}',
              ),
            ],
          ),
        ],
        Text('Pure focus streak · ${d["pure_focus_streak"]} days'),
      ],
    ]);
  }
}
