import 'package:sqflite/sqflite.dart';
import 'progress.dart';
import '../../core/utils/date_time_utils.dart';

enum Period { today, yesterday, week, month }

class AppUse {
  const AppUse(
    this.label,
    this.ms,
    this.opens,
    this.sessions,
    this.longest, [
    this.package,
  ]);
  final String? package;
  final String label;
  final int ms, opens, sessions, longest;
}

class Report {
  const Report({
    required this.apps,
    required this.hours,
    required this.trend,
    required this.partial,
    this.goal,
    this.tomorrow,
    this.difference,
    this.through,
    this.validDays = 0,
    this.progress = const Progress(),
    this.counted,
  });
  final List<AppUse> apps;
  final List<int?> hours, trend;
  final int? goal, tomorrow, difference;
  final String? through;
  final int validDays;
  final bool partial;
  final Progress progress;
  final int? counted;
  int get total => apps.fold(0, (sum, a) => sum + a.ms);
  List<AppUse> get distribution => apps.length <= 5
      ? apps
      : [
          ...apps.take(5),
          AppUse(
            'Other Apps',
            apps.skip(5).fold<int>(0, (sum, a) => sum + a.ms),
            0,
            0,
            0,
          ),
        ];
}

class WellbeingRepository {
  const WellbeingRepository(this.db);
  final Database db;

  Future<void> saveGoal(
    int minutes,
    DateTime now, {
    Set<String> exclusions = const {},
    RecordMap? preferences,
    RecordMap? offer,
    bool keep = false,
  }) => db.transaction((t) async {
    final user = (await t.query('user_profile', columns: ['id'])).single['id'];
    if (preferences != null) {
      await t.update(
        'wellbeing_preferences',
        preferences,
        where: 'user_id=?',
        whereArgs: [user],
      );
    }
    if (offer != null) {
      final changed = await t.update(
        'wellbeing_suggestions',
        {
          'status': keep
              ? 'REJECTED'
              : minutes == offer['suggested_minutes']
              ? 'ACCEPTED'
              : 'MODIFIED',
          'resolved_at_ms': now.millisecondsSinceEpoch,
        },
        where: "user_id=? AND id=? AND status='PENDING'",
        whereArgs: [user, offer['id']],
      );
      if (changed != 1) throw StateError('Suggestion expired');
    }
    if (!keep) {
      await revise(
        t,
        user,
        now,
        minutes,
        exclusions,
        offer: offer?['id'] as String?,
      );
    }
  });
  Future<void> checkIn(DateTime now) => db.transaction((t) async {
    final user = (await t.query('user_profile', columns: ['id'])).single['id'];
    await evaluate(t, user, now, checkIn: true);
  });

  Future<Report> load(
    Period period,
    DateTime now, {
    bool available = true,
  }) => db.transaction((t) async {
    DateTime day(int delta) => DateTime(now.year, now.month, now.day + delta);
    final end = period == Period.yesterday ? -1 : 0;
    final start = switch (period) {
      Period.month => 1 - now.day,
      Period.week => -6,
      _ => end,
    };
    final days = [for (var i = start; i <= end; i++) dateKey(day(i))];
    final user = (await t.query('user_profile', columns: ['id'])).single['id'];
    final range = [user, days.first, days.last];
    const filter = 'user_id=? AND usage_date BETWEEN ? AND ?';
    final apps = await t.rawQuery(
      """SELECT package_name,max(app_label) label,sum(foreground_ms) ms,
      sum(open_count) opens,sum(session_count) sessions,max(longest_session_ms) longest
      FROM wellbeing_daily_apps WHERE $filter GROUP BY package_name ORDER BY ms DESC,package_name""",
      range,
    );
    final records = {
      for (final row in await t.query(
        'wellbeing_days',
        where: filter,
        whereArgs: range,
      ))
        row['usage_date']: row,
    };
    bool valid(String d) =>
        records[d]?['coverage'] == 'COMPLETE' ||
        (d == dateKey(now) && available && records[d]?['coverage'] == 'OPEN');
    final aggregate = period == Period.month || period == Period.week;
    final usable = days
        .where(
          (d) => aggregate
              ? (records[d]?['coverage'] == 'COMPLETE')
              : records.containsKey(d),
        )
        .toList();
    final values = List<int>.filled(24, 0), counts = List<int>.filled(24, 0);
    for (final d in usable) {
      final date = DateTime.parse(d);
      for (var i = 0; i < 24; i++) {
        final mark = DateTime(date.year, date.month, date.day, i);
        if (mark.hour == i && !mark.isAfter(now)) counts[i]++;
      }
    }
    final hours = await t.rawQuery(
      'SELECT usage_date,hour,sum(foreground_ms) ms FROM wellbeing_hourly_apps WHERE $filter GROUP BY usage_date,hour',
      range,
    );
    for (final row in hours) {
      if (usable.contains(row['usage_date'])) {
        values[row['hour'] as int] += row['ms'] as int;
      }
    }
    final goals = await t.query(
      'wellbeing_goals',
      where: 'user_id=? AND effective_date<=?',
      whereArgs: [user, dateKey(day(1))],
      orderBy: 'effective_date DESC,revision DESC',
    );
    int? goal(bool future) =>
        goals
                .where(
                  (r) => future
                      ? (r['effective_date'] == dateKey(day(1)))
                      : (r['effective_date'] as String).compareTo(
                              dateKey(now),
                            ) <=
                            0,
                )
                .firstOrNull?['target_minutes']
            as int?;
    int? diff;
    final minute = now.hour * 60 + now.minute;
    if (period == Period.today &&
        available &&
        valid(days.first) &&
        minute > 0) {
      final y = (await t.query(
        'wellbeing_days',
        where: 'user_id=? AND usage_date=?',
        whereArgs: [user, dateKey(day(-1))],
      )).firstOrNull;
      final current = records[days.first]!;
      final cutoff = DateTime(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
      );
      final previous = DateTime(
        now.year,
        now.month,
        now.day - 1,
        now.hour,
        now.minute,
      );
      if (y?['coverage'] == 'COMPLETE' &&
          y?['gap_flags'] == 0 &&
          current['gap_flags'] == 0 &&
          y!['covered_ms'] ==
              (y['day_end_ms'] as int) - (y['day_start_ms'] as int) &&
          y['timezone'] == current['timezone'] &&
          cutoff.timeZoneOffset == now.timeZoneOffset &&
          previous.hour == now.hour &&
          previous.minute == now.minute &&
          cutoff.difference(day(0)) == previous.difference(day(-1)) &&
          (current['covered_ms'] as int) >=
              cutoff.difference(day(0)).inMilliseconds) {
        Future<int> through(DateTime at) async {
          final full = await t.rawQuery(
            'SELECT coalesce(sum(foreground_ms),0) n FROM wellbeing_hourly_apps WHERE user_id=? AND usage_date=? AND hour<?',
            [user, dateKey(at), at.hour],
          );
          // The wall clock may skip part of an hour at a DST boundary.
          // Include only slices assigned to the current local hour.
          final from = at
              .subtract(Duration(minutes: at.minute))
              .millisecondsSinceEpoch;
          final to = at.millisecondsSinceEpoch;
          final rest = await t.rawQuery(
            """SELECT coalesce(sum(min(end_ms,?)-max(start_ms,?)),0) n FROM wellbeing_sessions
            WHERE user_id=? AND kind='USAGE' AND start_ms>=? AND start_ms<? AND end_ms>?""",
            [to, from, user, from, to, from],
          );
          return (full.single['n'] as int) + (rest.single['n'] as int);
        }

        diff = await through(previous) - await through(cutoff);
      }
    }
    return Report(
      progress: await evaluate(t, user, now),
      counted: records[dateKey(now)]?['goal_counted_ms'] as int?,
      apps: [
        for (final r in apps)
          AppUse(
            r['label'] as String,
            r['ms'] as int,
            r['opens'] as int,
            r['sessions'] as int,
            r['longest'] as int,
            r['package_name'] as String,
          ),
      ],
      hours: [
        for (int h = 0; h < 24; h++)
          counts[h] == 0 ? null : (values[h] / counts[h]).round(),
      ],
      trend: [
        for (final d in days) valid(d) ? records[d]!['total_ms'] as int : null,
      ],
      partial: days.any((d) => !valid(d)),
      validDays: usable.length,
      goal: goal(false),
      tomorrow: goal(true),
      difference: diff,
      through: clock(minute),
    );
  });
}
