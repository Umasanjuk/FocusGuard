import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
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
