import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';
import 'wellbeing_repository_test.dart' show fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    '14:37 clips yesterday precisely, handles zero and suppresses partial history',
    () async {
      final db = await fixture();
      final repo = WellbeingRepository(db);
      final user = (await db.query('user_profile')).single['id'];
      final now = DateTime(2026, 12, 2, 14, 37);
      Future<int?> difference() async =>
          (await repo.load(Period.today, now)).difference;
      expect(await difference(), isNull);
      for (int i = 1; i <= 2; i++) {
        final d = '2026-12-0$i';
        final start = DateTime(2026, 12, i);
        await db.insert('wellbeing_days', {
          'user_id': user,
          'usage_date': d,
          'timezone': 'local',
          'day_start_ms': start.millisecondsSinceEpoch,
          'day_end_ms': start.millisecondsSinceEpoch + 86400000,
          'covered_ms': 86400000,
          'coverage': i == 1 ? 'COMPLETE' : 'OPEN',
        });
      }
      expect(await difference(), 0);
      final from = DateTime(2026, 12, 1, 14, 30).millisecondsSinceEpoch;
      await db.insert('wellbeing_sessions', {
        'id': const Uuid().v4(),
        'session_id': const Uuid().v4(),
        'user_id': user,
        'package_name': 'a.b',
        'usage_date': '2026-12-01',
        'start_ms': from,
        'end_ms': from + 1200000,
        'duration_ms': 1200000,
        'kind': 'USAGE',
        'source': 'LIVE',
        'timezone': 'local',
      });
      expect(await difference(), 420000);
      await db.update('wellbeing_days', {'gap_flags': 1});
      expect(await difference(), isNull);
      await db.update('wellbeing_days', {
        'gap_flags': 0,
        'coverage': 'PARTIAL',
      });
      expect(await difference(), isNull);
    },
  );
}
