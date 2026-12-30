import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'reward_engine_test.dart' show seedRun;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'award identity, amount and timestamps immutable after acknowledgement',
    () async {
      final db = await fixture();
      final a = (await seedRun(db, 3)).awards.first;
      final row = (await db.query('wellbeing_rewards')).first;
      await expectLater(
        db.insert('wellbeing_rewards', {
          ...row,
          'id': '00000000-0000-4000-8000-000000000023',
        }),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.update('wellbeing_rewards', {
          'earned_date': '2025-12-25',
          'celebrated_at_ms': 123,
        }),
        throwsA(isA<DatabaseException>()),
      );
      expect(await acknowledge(db, a, 123), isTrue);
      expect(await acknowledge(db, a, 456), isFalse);
      await expectLater(
        db.update('wellbeing_rewards', {'celebrated_at_ms': null}),
        throwsA(isA<DatabaseException>()),
      );
      expect((await readAwards(db, a.user)).where((a) => a.pending).length, 1);
    },
  );
}
