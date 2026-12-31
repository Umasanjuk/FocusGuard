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

const milestones = <int, (String, int)>{
  3: ('Getting Started', 5),
  7: ('Consistency Builder', 10),
  15: ('Focus Explorer', 20),
  30: ('Focus Master', 40),
  50: ('Digital Warrior', 60),
  100: ('Discipline Champion', 100),
  365: ('Digital Legend', 365),
};

class Streak {
  final int current, best;
  // Cumulative effort within the retained wellbeing_days window (730 days).
  final int total;
  final String? last;
  final Map<int, String> crossings;
  const Streak([
    this.current = 0,
    this.best = 0,
    this.last,
    this.total = 0,
    this.crossings = const {},
  ]);
  static Streak rebuild(
    Map<String, int?> history,
    String through, {
    bool discipline = false,
    RecordMap? previous,
  }) {
    final dates = history.keys.where((d) => d.compareTo(through) <= 0).toList()
      ..sort();
    final crossings = <int, String>{};
    int current = 0, total = 0, best = previous?['longest_days'] as int? ?? 0;
    String? last;
    String yesterday(String day) {
      final d = DateTime.parse(day);
      return dateKey(DateTime(d.year, d.month, d.day - 1));
    }

    // Carry the portion of an uninterrupted run older than the retention window.
    // Only retained evidence can create a badge. Never mint XP from a cached best.
    final priorThrough = previous?['evaluated_through'] as String?;
    final priorCurrent = previous?['current_days'] as int? ?? 0;
    if (priorCurrent > 0 &&
        priorThrough != null &&
        dates.isNotEmpty &&
        DateTime.parse(
              '${through}T00:00:00Z',
            ).difference(DateTime.parse('${dates.first}T00:00:00Z')).inDays >=
            729 &&
        dates.contains(priorThrough)) {
      final retained = dates
          .where((d) => d.compareTo(priorThrough) <= 0)
          .toList();
      if (retained.every(
        (d) => history[d] == 1 || (discipline && history[d] == null),
      )) {
        current = max(
          0,
          priorCurrent - retained.where((d) => history[d] == 1).length,
        );
        last = yesterday(dates.first);
      }
    }
    var verifiedRun = 0;
    for (final day in dates) {
      final value = history[day];
      if (value == null && discipline) continue;
      if (value != 1) {
        current = 0;
        verifiedRun = 0;
        continue;
      }
      if (!discipline && last != yesterday(day)) {
        current = 0;
        verifiedRun = 0;
      }
      verifiedRun++;
      current++;
      total++;
      last = day;
      best = max(best, current);
      if (milestones.containsKey(current) && verifiedRun >= current) {
        crossings.putIfAbsent(current, () => day);
      }
    }
    if (!discipline && last != through) current = 0;
    return Streak(current, best, last, total, crossings);
  }
}

class Award {
  const Award(
    this.user,
    this.kind,
    this.days,
    this.points,
    this.date,
    this.pending,
  );
  final String user, kind, date;
  final int days, points;
  final bool pending;
  bool get gold => kind == 'DISCIPLINE';
  String get title => milestones[days]!.$1;
  String get track => gold ? 'Discipline' : 'Consistency';
}

Future<List<Award>> readAwards(DatabaseExecutor db, Object? user) async => [
  for (final row in await db.query(
    'wellbeing_rewards',
    where: 'user_id=?',
    whereArgs: [user],
    orderBy: 'awarded_at_ms,earned_date,milestone,kind',
  ))
    Award(
      row['user_id'] as String,
      row['kind'] as String,
      row['milestone'] as int,
      row['points'] as int,
      row['earned_date'] as String,
      row['celebrated_at_ms'] == null,
    ),
];

Future<bool> acknowledge(Database db, Award a, int when) async =>
    await db.rawUpdate(
      '''UPDATE wellbeing_rewards SET celebrated_at_ms=max(?,awarded_at_ms)
 WHERE user_id=? AND kind=? AND milestone=? AND celebrated_at_ms IS NULL''',
      [when, a.user, a.kind, a.days],
    ) ==
    1;

Future<bool> readyToCelebrate(
  Database db,
  Award a,
  Future<bool> Function() clear,
) async {
  final rows = await db.rawQuery(
    '''SELECT 1 FROM wellbeing_rewards WHERE user_id=? AND kind=? AND milestone=?
 AND celebrated_at_ms IS NULL AND NOT EXISTS(SELECT 1 FROM study_sessions WHERE status IN ('RUNNING','WARNING'))''',
    [a.user, a.kind, a.days],
  );
  return rows.isNotEmpty && await clear();
}

class Progress {
  final Streak visits, goals;
  final List<Award> awards;
  int get xp => awards.fold(0, (sum, a) => sum + a.points);
  final Map<String, RecordMap> days;
  final RecordMap prefs;
  final RecordMap? offer;
  final Set<String> exclusions;
  const Progress({
    this.awards = const [],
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
    final old = (await t.query(
      'wellbeing_streaks',
      where: 'user_id=? AND kind=?',
      whereArgs: [user, kind.toUpperCase()],
    )).firstOrNull;
    final streak = Streak.rebuild(
      {
        for (final e in history.entries)
          e.key: e.value['${kind}_result'] as int?,
      },
      through,
      discipline: kind == 'discipline',
      previous: old,
    );
    await t.insert('wellbeing_streaks', {
      'user_id': user,
      'kind': kind.toUpperCase(),
      'current_days': streak.current,
      'longest_days': streak.best,
      'last_qualified_date': streak.last,
      'evaluated_through': through,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    // Same transaction as day finalization and summary update. Only the
    // unique milestone key can conflict after a rebuild.
    for (final hit in streak.crossings.entries) {
      final points = milestones[hit.key]!.$2 * (kind == 'discipline' ? 2 : 1);
      await t.rawInsert(
        '''INSERT INTO wellbeing_rewards
      (id,user_id,kind,milestone,earned_date,points,awarded_at_ms)
      SELECT ?,?,?,?,?,?,? WHERE NOT EXISTS (SELECT 1 FROM wellbeing_rewards
        WHERE user_id=? AND kind=? AND milestone=?)''',
        [
          const Uuid().v4(),
          user,
          kind.toUpperCase(),
          hit.key,
          hit.value,
          points,
          ms,
          user,
          kind.toUpperCase(),
          hit.key,
        ],
      );
    }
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
  final exclusions = <String>{
    if (latest != null)
      for (final r in await t.query(
        'wellbeing_goal_exclusions',
        where: 'goal_id=?',
        whereArgs: [latest['id']],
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
    awards: await readAwards(t, user),
    visits: visits,
    goals: goals,
    days: history,
    prefs: prefs,
    offer: offer,
    exclusions: exclusions,
  );
}
