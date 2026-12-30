import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('completed, fully covered and eligible only', () {
    final day = {
      'coverage': 'COMPLETE',
      'gap_flags': 0,
      'covered_ms': 86400000,
      'day_start_ms': 100,
      'day_end_ms': 86400100,
      'accepted_at_ms': 99,
      'target_minutes': 120,
      'reward_eligible': 1,
      'goal_counted_ms': 7200000,
    };
    expect(discipline(day, 86400099, 120), isNull);
    expect(discipline(day, 86400100, 120), 1);
    expect(discipline({...day, 'goal_counted_ms': 7200001}, 86400100, 120), 0);
    for (final change in [
      {'gap_flags': 1},
      {'coverage': 'PARTIAL'},
      {'reward_eligible': 0},
      {'covered_ms': 0},
      {'accepted_at_ms': 100},
      {'target_minutes': 151},
    ]) {
      expect(discipline({...day, ...change}, 86400100, 120), isNull);
    }
  });
  test('exclusion allowlist and inflation ceiling', () async {
    final db = await fixture(), now = DateTime(2026, 12, 30);
    final repo = WellbeingRepository(db);
    await expectLater(
      repo.saveGoal(90, now, exclusions: {'com.instagram.android'}),
      throwsArgumentError,
    );
    await repo.saveGoal(
      481,
      now,
      exclusions: {'com.android.dialer', 'com.duolingo'},
    );
    expect((await db.query('wellbeing_goals')).single['reward_eligible'], 0);
    expect((await db.query('wellbeing_goal_exclusions')).length, 2);
  });
}
