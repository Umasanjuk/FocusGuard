import 'dart:math';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/utils/date_time_utils.dart';

typedef RecordMap = Map<String, Object?>;
const essentialApps = {
  'com.android.dialer',
  'com.google.android.dialer',
  'com.android.incallui',
  'com.android.contacts',
  'com.android.mms',
  'com.google.android.apps.messaging',
  'com.google.android.apps.maps',
};
const studyApps = {
  'com.google.android.apps.docs.editors.docs',
  'com.google.android.apps.classroom',
  'com.microsoft.office.onenote',
  'org.kiwix.kiwixmobile',
  'org.wikipedia',
  'com.ichi2.anki',
  'com.duolingo',
  'com.google.android.apps.books',
  'org.khanacademy.android',
};

int? medianMinutes(Iterable<int> recent) {
  final a = recent.take(7).toList()..sort();
  if (a.length < 3) return null;
  return (a[a.length ~/ 2] + a[(a.length - 1) ~/ 2]) ~/ 2;
}

int ceiling(int? baseline) =>
    baseline == null ? 480 : (baseline * 5 ~/ 4).clamp(90, 480);
int? suggestion(int target, int? baseline, int floor) {
  if (baseline == null || baseline > target) return null;
  final step = min(30, min(target ~/ 10, target - floor));
  return step < 15 ? null : target - step;
}

bool validDay(RecordMap d) =>
    d['coverage'] == 'COMPLETE' &&
    d['gap_flags'] == 0 &&
    d['covered_ms'] == (d['day_end_ms'] as int) - (d['day_start_ms'] as int);
int? discipline(RecordMap d, int now, int? baseline) {
  if (!validDay(d) ||
      (d['day_end_ms'] as int) > now ||
      d['reward_eligible'] != 1 ||
      (d['accepted_at_ms'] as int) >= (d['day_start_ms'] as int) ||
      (d['target_minutes'] as int) > ceiling(baseline)) {
    return null;
  }
  return (d['goal_counted_ms'] as int) <= (d['target_minutes'] as int) * 60000
      ? 1
      : 0;
}

class Streak {
  final int current, best;
  final String? last;
  const Streak([this.current = 0, this.best = 0, this.last]);
  static Streak rebuild(Map<String, int?> history, String through) {
    var current = 0, best = 0;
    String? last;
    for (final day in history.keys.toList()..sort()) {
      if (day.compareTo(through) > 0) break;
      if (history[day] != 1) continue;
      final date = DateTime.parse(day);
      current = last == dateKey(DateTime(date.year, date.month, date.day - 1))
          ? current + 1
          : 1;
      last = day;
      best = max(best, current);
    }
    return Streak(last == through ? current : 0, best, last);
  }
}

class Progress {
  final Streak visits, goals;
  final Map<String, RecordMap> days;
  final RecordMap prefs;
  final RecordMap? offer;
  final Set<String> exclusions;
  const Progress({
    this.visits = const Streak(),
    this.goals = const Streak(),
    this.days = const {},
    this.prefs = const {},
    this.offer,
    this.exclusions = const {},
  });
}

Future<List<int>> recentMinutes(
  Transaction t,
  Object? user,
  String date,
) async => [
  for (final r in await t.rawQuery(
    '''SELECT goal_counted_ms FROM wellbeing_days WHERE user_id=? AND usage_date<?
 AND coverage='COMPLETE' AND gap_flags=0 AND covered_ms=day_end_ms-day_start_ms ORDER BY usage_date DESC LIMIT 7''',
    [user, date],
  ))
    (r['goal_counted_ms'] as int) ~/ 60000,
];

Future<void> revise(
  Transaction t,
  Object? user,
  DateTime now,
  int minutes,
  Set<String> exclude, {
  String? offer,
}) async {
  if (minutes < 1 || minutes > 1440) throw RangeError.range(minutes, 1, 1440);
  if (!{...essentialApps, ...studyApps}.containsAll(exclude)) {
    throw ArgumentError('Unsupported exclusion');
  }
  final day = dateKey(DateTime(now.year, now.month, now.day + 1));
  final baseline = medianMinutes(await recentMinutes(t, user, dateKey(now)));
  final id = const Uuid().v4();
  await t.rawInsert(
    '''INSERT INTO wellbeing_goals(id,user_id,effective_date,target_minutes,accepted_at_ms,origin,revision,reward_eligible,baseline_minutes)
 SELECT ?,?,?,?,?,?,coalesce(max(revision),0)+1,?,? FROM wellbeing_goals WHERE user_id=?''',
    [
      id,
      user,
      day,
      minutes,
      now.millisecondsSinceEpoch,
      offer == null ? 'MANUAL' : 'ADAPTIVE',
      minutes <= ceiling(baseline) ? 1 : 0,
      baseline,
      user,
    ],
  );
  for (final pkg in exclude) {
    await t.insert('wellbeing_goal_exclusions', {
      'goal_id': id,
      'package_name': pkg,
      'scope': essentialApps.contains(pkg) ? 'ESSENTIAL' : 'STUDY_PHASE',
    });
  }
}

Future<Progress> evaluate(
  Transaction t,
  Object? user,
  DateTime now, {
  bool checkIn = false,
}) async {
  final today = dateKey(now),
      yesterday = dateKey(DateTime(now.year, now.month, now.day - 1));
  final ms = now.millisecondsSinceEpoch;
  if (checkIn) {
    await t.rawUpdate(
      '''UPDATE wellbeing_days SET checked_at_ms=coalesce(checked_at_ms,?) WHERE user_id=? AND usage_date=? AND ? >= day_start_ms AND ? < day_end_ms''',
      [ms, user, today, ms, ms],
    );
  }
  // Only local sessions have runtime evidence. Cloud summaries cannot earn check-ins.
  await t.rawUpdate(
    '''UPDATE wellbeing_days SET qualified_focus_ms=(
 SELECT max(r.committed_focus_ms) FROM study_sessions s JOIN study_session_runtime r ON r.session_id=s.id
 WHERE s.user_id=wellbeing_days.user_id AND s.status='COMPLETED' AND s.timing_integrity='MONOTONIC'
 AND r.committed_focus_ms>=300000 AND s.ended_at_utc_ms>=day_start_ms AND s.ended_at_utc_ms<day_end_ms AND s.ended_at_utc_ms<=?)
 WHERE user_id=? AND qualified_focus_ms IS NULL AND (finalized_at_ms IS NULL OR usage_date>=?)''',
    [ms, user, yesterday],
  );
  final rows = await t.rawQuery(
    '''SELECT d.*,g.target_minutes,g.reward_eligible,g.accepted_at_ms FROM wellbeing_days d LEFT JOIN wellbeing_goals g ON d.goal_id=g.id AND d.user_id=g.user_id AND g.effective_date<=d.usage_date
 WHERE d.user_id=? AND d.usage_date<=? ORDER BY d.usage_date''',
    [user, today],
  );
  final history = <String, RecordMap>{};
  final recent = <int>[];
  for (final row in rows) {
    final day = row['usage_date'] as String;
    final past = day.compareTo(today) < 0 && (row['day_end_ms'] as int) <= ms;
    final visit =
        row['checked_at_ms'] != null || row['qualified_focus_ms'] != null
        ? 1
        : past
        ? 0
        : null;
    final goal = !past || !validDay(row)
        ? null
        : row['finalized_at_ms'] != null
        ? row['discipline_result'] as int?
        : discipline(row, ms, medianMinutes(recent.reversed));
    final changes = {
      'consistency_result': visit,
      'discipline_result': goal,
      'finalized_at_ms':
          row['finalized_at_ms'] ??
          (past && row['coverage'] != 'OPEN' ? ms : null),
    };
    if (changes.keys.any((key) => row[key] != changes[key])) {
      await t.update(
        'wellbeing_days',
        changes,
        where: 'user_id=? AND usage_date=?',
        whereArgs: [user, day],
      );
    }
    history[day] = {...row, ...changes};
    if (past && validDay(row)) {
      recent.add((row['goal_counted_ms'] as int) ~/ 60000);
    }
  }
  Future<Streak> rebuild(String kind, String through) async {
    final streak = Streak.rebuild({
      for (final e in history.entries) e.key: e.value['${kind}_result'] as int?,
    }, through);
    await t.insert('wellbeing_streaks', {
      'user_id': user,
      'kind': kind.toUpperCase(),
      'current_days': streak.current,
      'longest_days': streak.best,
      'last_qualified_date': streak.last,
      'evaluated_through': through,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return streak;
  }

  final visits = await rebuild(
    'consistency',
    history[today]?['consistency_result'] == 1 ? today : yesterday,
  );
  final goals = await rebuild('discipline', yesterday);
  final prefs = (await t.query(
    'wellbeing_preferences',
    where: 'user_id=?',
    whereArgs: [user],
  )).single;
  final latest = (await t.query(
    'wellbeing_goals',
    where: 'user_id=?',
    whereArgs: [user],
    orderBy: 'effective_date DESC,revision DESC',
    limit: 1,
  )).firstOrNull;
  final exclusions = {
    for (final r in await t.query(
      'wellbeing_goal_exclusions',
      where: 'goal_id=?',
      whereArgs: [latest?['id']],
    ))
      r['package_name'] as String,
  };
  final baseline = medianMinutes(recent.reversed);
  final next = latest == null
      ? null
      : suggestion(
          latest['target_minutes'] as int,
          baseline,
          prefs['suggested_floor_minutes'] as int,
        );
  final cutoff = ms - 7 * 86400000;
  await t.rawUpdate(
    "UPDATE wellbeing_suggestions SET status='EXPIRED',resolved_at_ms=? WHERE user_id=? AND status='PENDING' AND (created_at_ms<=? OR suggested_minutes IS NOT ? OR ?=0)",
    [ms, user, cutoff, next, prefs['adaptive_enabled']],
  );
  if (next != null &&
      prefs['adaptive_enabled'] == 1 &&
      (latest!['effective_date'] as String).compareTo(today) <= 0 &&
      (await t.query(
        'wellbeing_suggestions',
        where: 'user_id=? AND created_at_ms>?',
        whereArgs: [user, cutoff],
        limit: 1,
      )).isEmpty) {
    await t.insert('wellbeing_suggestions', {
      'id': const Uuid().v4(),
      'user_id': user,
      'created_at_ms': ms,
      'baseline_minutes': baseline,
      'suggested_minutes': next,
      'status': 'PENDING',
    });
  }
  final offer = (await t.query(
    'wellbeing_suggestions',
    where: "user_id=? AND status='PENDING'",
    whereArgs: [user],
  )).firstOrNull;
  return Progress(
    visits: visits,
    goals: goals,
    days: history,
    prefs: prefs,
    offer: offer,
    exclusions: exclusions,
  );
}
