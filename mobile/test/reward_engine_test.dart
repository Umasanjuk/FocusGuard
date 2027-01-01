import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'package:focusguard/core/utils/date_time_utils.dart';

Future<Progress> seedRun(
  Database db,
  int count, {
  Set<int> missed = const {},
  Set<int> partial = const {},
  Set<int> unknown = const {},
}) async {
  final user = (await db.query('user_profile')).single['id'];
  final batch = db.batch();
  for (var i = 0; i < count; i++) {
    final d = DateTime(2025, 12, 30 + i);
    final start = d.millisecondsSinceEpoch,
        end = DateTime(d.year, d.month, d.day + 1).millisecondsSinceEpoch;
    final coverage = partial.contains(i)
        ? 'PARTIAL'
        : unknown.contains(i)
        ? 'UNKNOWN'
        : 'COMPLETE';
    batch.insert('wellbeing_days', {
      'user_id': user,
      'usage_date': dateKey(d),
      'day_start_ms': start,
      'day_end_ms': end,
      'timezone': 'local',
      'coverage': coverage,
      'covered_ms': end - start,
      'goal_id': '00000000-0000-4000-8000-000000000001',
      'total_ms': 5400000,
      'goal_counted_ms': 5400000,
      'checked_at_ms': missed.contains(i) ? null : start + 1000,
      'finalized_at_ms': end,
      'discipline_result': coverage == 'COMPLETE'
          ? (missed.contains(i) ? 0 : 1)
          : null,
    });
  }
  await db.insert('wellbeing_goals', {
    'user_id': user,
    'id': '00000000-0000-4000-8000-000000000001',
    'target_minutes': 90,
    'effective_date': '2025-12-30',
    'accepted_at_ms': 1,
    'reward_eligible': 1,
    'origin': 'MANUAL',
    'revision': 1,
  });
  await batch.commit(noResult: true);
  return db.transaction(
    (t) => evaluate(t, user, DateTime(2025, 12, 30 + count)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('365 days unlock both tracks once, rebuild is cosmetic only', () async {
    final db = await fixture();
    final before = await db.query('focus_mode_unlocks');
    final p = await seedRun(db, 365);
    expect(p.awards.length, 14);
    expect(p.xp, 1800);
    expect(p.visits.current, 365);
    expect(p.goals.current, 365);
    for (final gold in [false, true]) {
      expect(
        p.awards.where((a) => a.gold == gold).map((a) => a.points),
        gold ? [10, 20, 40, 80, 120, 200, 730] : [5, 10, 20, 40, 60, 100, 365],
      );
    }
    final earned = await db.query('wellbeing_rewards');
    await db.delete('wellbeing_streaks');
    await db.transaction(
      (t) => evaluate(t, p.awards.first.user, DateTime(2027)),
    );
    expect(await db.query('wellbeing_rewards'), earned);
    expect(await db.query('focus_mode_unlocks'), before);
    expect(await db.query('focus_xp_ledger'), isEmpty);
  });
  test(
    'late usage on a partial day never creates duplicate or Discipline awards',
    () async {
      final db = await fixture();
      addTearDown(db.close);
      final before = await seedRun(db, 3, partial: {2});
      final owner = before.awards.single.user;
      expect(before.awards.single.gold, isFalse);
      for (final amount in [5500000, 5700000, 5700000]) {
        await db.update('wellbeing_days', {
          'total_ms': amount,
          'goal_counted_ms': amount,
          'covered_ms': 14844,
        }, where: "coverage='PARTIAL'");
        final after = await db.transaction(
          (t) => evaluate(t, owner, DateTime(2026, 1, 2)),
        );
        expect(after.awards.single.kind, 'CONSISTENCY');
        expect(after.xp, before.xp);
        expect(after.goals.total, 2);
      }
    },
  );
  test('miss and rebuild never pay twice', () async {
    final p = await seedRun(await fixture(), 7, missed: {3});
    expect(p.awards.length, 2);
    expect(p.goals.current, 3);
    expect(p.visits.total, 6);
    expect(p.awards.first.date, '2026-01-01');
  });
  test('partial and unknown cannot create Discipline credit', () async {
    final p = await seedRun(await fixture(), 4, partial: {1}, unknown: {2});
    expect(p.goals.total, 2);
    expect(p.goals.current, 2);
    expect(p.awards.single.gold, false);
  });
  test('retention preserves lifetime best and long current run', () {
    final history = {
      for (int i = 0; i < 730; i++) dateKey(DateTime(2024, 1, 1 + i)): 1,
    };
    final s = Streak.rebuild(
      history,
      history.keys.last,
      previous: {
        'longest_days': 1000,
        'evaluated_through': history.keys.last,
        'current_days': 820,
      },
    );
    expect(s.current, 820);
    expect(s.total, 730);
    final paused = Streak.rebuild(
      {...history, history.keys.first: null, history.keys.last: null},
      history.keys.last,
      discipline: true,
      previous: {
        'longest_days': 729,
        'evaluated_through': history.keys.last,
        'current_days': 729,
      },
    );
    expect(paused.current, 729);
    expect(paused.total, 728);
    expect(paused.crossings, isEmpty);

    expect(s.best, 1000);
  });
}
