import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('median, cap, minimum step, floor', () {
    expect(medianMinutes([100, 120]), isNull);
    expect(medianMinutes([110, 125, 135, 1440]), 130);
    expect(ceiling(50), 90);
    expect(ceiling(700), 480);
    expect(suggestion(149, 120, 90), isNull);
    expect(suggestion(200, 160, 190), isNull);
    expect(suggestion(200, 160, 90), 180);
    expect(suggestion(480, 400, 90), 450);
  });
  test(
    'weekly suggestion requires opt in, explicit rejection is durable',
    () async {
      final db = await fixture(), now = DateTime(2026, 12, 30);
      final repo = WellbeingRepository(db);
      final user = (await db.query('user_profile')).single['id'];
      await repo.saveGoal(
        200,
        DateTime(2026, 12, 25),
        preferences: {'adaptive_enabled': 1},
      );
      for (var i = 27; i <= 29; i++) {
        final start = DateTime(2026, 12, i).millisecondsSinceEpoch;
        await db.insert('wellbeing_days', {
          'user_id': user,
          'usage_date': '2026-12-$i',
          'timezone': 'local',
          'day_start_ms': start,
          'day_end_ms': start + 86400000,
          'coverage': 'COMPLETE',
          'covered_ms': 86400000,
          'total_ms': 9600000,
          'goal_counted_ms': 9600000,
        });
      }
      final offer = (await repo.load(Period.today, now)).progress.offer!;
      expect(offer['suggested_minutes'], 180);
      await repo.saveGoal(180, now, offer: offer, keep: true);
      expect((await repo.load(Period.today, now)).progress.offer, isNull);
      expect((await db.query('wellbeing_goals')).length, 1);
    },
  );
}
