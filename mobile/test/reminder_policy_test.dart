import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'off by default and database rejects duplicate claims or slot three',
    () async {
      final db = await fixture();
      final pref = (await db.query('wellbeing_preferences')).single;
      expect(pref['reminders_enabled'], 0);
      Future<int> claim(int slot, String kind) =>
          db.insert('wellbeing_reminders', {
            'user_id': pref['user_id'],
            'usage_date': '2026-12-30',
            'slot': slot,
            'kind': kind,
            'claimed_at_ms': 1,
          });
      await claim(1, 'GOAL');
      await expectLater(claim(2, 'GOAL'), throwsA(isA<DatabaseException>()));
      await expectLater(claim(3, 'STREAK'), throwsA(isA<DatabaseException>()));
      await claim(2, 'STREAK');
    },
  );
}
