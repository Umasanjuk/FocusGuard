import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('new year does not reset streaks, miss preserves best and total', () {
    final days = <String, int?>{};
    for (final day in [
      '2026-12-30',
      '2026-12-31',
      '2027-01-01',
      '2027-01-02',
    ]) {
      days[day] = 1;
      expect(Streak.rebuild(days, day).current, days.length);
    }
    days['2027-01-03'] = null;
    expect(Streak.rebuild(days, '2027-01-03', discipline: true).current, 4);
    days['2027-01-04'] = 0;
    final result = Streak.rebuild(days, '2027-01-04', discipline: true);
    expect(result.current, 0);
    expect(result.best, 4);
    expect(result.total, 4);
  });

  test('only verified local completions of five minutes qualify', () async {
    final db = await fixture(), now = DateTime(2026, 12, 30, 10);
    final repo = WellbeingRepository(db);
    final user = (await db.query('user_profile')).single['id'];
    final start = DateTime(2026, 12, 30).millisecondsSinceEpoch;
    await db.insert('wellbeing_days', {
      'user_id': user,
      'usage_date': '2026-12-30',
      'timezone': 'local',
      'day_start_ms': start,
      'day_end_ms': start + 86400000,
      'coverage': 'PARTIAL',
    });
    for (final (id, status, integrity, ms) in [
      ('a', 'ABANDONED', 'MONOTONIC', 300000),
      ('b', 'COMPLETED', 'UNVERIFIED', 300000),
      ('c', 'COMPLETED', 'MONOTONIC', 299999),
      ('d', 'COMPLETED', 'MONOTONIC', 300000),
    ]) {
      await db.insert('study_sessions', {
        'id': id,
        'user_id': user,
        'status': status,
        'subject_tag': 'Math',
        'preset': 'exam',
        'mode_id': 'ice',
        'seed': 0,
        'focus_minutes': 5,
        'cycles': 1,
        'break_minutes': 0,
        'recall_count': 0,
        'started_at_utc_ms': start,
        'ended_at_utc_ms': start + ms,
        'timing_integrity': integrity,
      });
      await db.insert('study_session_runtime', {
        'session_id': id,
        'boot_count': 1,
        'last_elapsed_ms': ms,
        'last_utc_ms': start + ms,
        'elapsed_ms': ms,
        'committed_focus_ms': ms,
        'phase_end_utc_ms': start + ms,
      });
      expect(
        (await repo.load(Period.today, now)).progress.visits.current,
        id == 'd' ? 1 : 0,
      );
    }
  });

  test('calendar adjacency across a year and missing day', () {
    final s = Streak.rebuild({
      '2026-12-31': 1,
      '2027-01-01': 1,
      '2027-01-02': null,
      '2027-01-03': 1,
    }, '2027-01-03');
    expect(s.best, 2);
    expect(s.current, 1);
  });
  test(
    'loading does not check in, repeated check-ins credit once and rebuild',
    () async {
      final db = await fixture(), now = DateTime(2026, 12, 30, 10);
      final repo = WellbeingRepository(db);
      final user = (await db.query('user_profile')).single['id'];
      final start = DateTime(2026, 12, 30).millisecondsSinceEpoch;
      await db.insert('wellbeing_days', {
        'user_id': user,
        'usage_date': '2026-12-30',
        'timezone': 'local',
        'day_start_ms': start,
        'day_end_ms': start + 86400000,
        'coverage': 'PARTIAL',
      });
      expect((await repo.load(Period.today, now)).progress.visits.current, 0);
      await repo.checkIn(now);
      await repo.checkIn(now.add(const Duration(hours: 1)));
      await db.delete('wellbeing_streaks');
      final p = (await repo.load(Period.today, now)).progress;
      expect(p.visits.current, 1);
      expect(p.goals.current, 0);
      expect(
        p.days['2026-12-30']!['checked_at_ms'],
        now.millisecondsSinceEpoch,
      );
    },
  );
}
