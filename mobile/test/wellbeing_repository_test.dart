import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/core/database/app_database.dart';
import 'package:focusguard/features/lock_engine/models.dart';
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'database_test.dart' show TestBridge;

Future<Database> fixture() async {
  final app = AppDatabase(
    factory: databaseFactoryFfi,
    location: inMemoryDatabasePath,
    bridge: TestBridge(),
  );
  await app.register(
    const Person(
      fullName: 'Example User',
      age: 29,
      email: 'example@example.org',
      phone: '+919999999999',
    ),
  );
  final db = await app.database;
  addTearDown(db.close);
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'manual target starts today and subsequent revisions start tomorrow',
    () async {
      final db = await fixture();
      final repo = WellbeingRepository(db);
      final now = DateTime(2026, 12, 31, 10);
      await repo.saveGoal(120, now);
      await repo.saveGoal(90, now);
      await repo.saveGoal(80, now);
      final today = await repo.load(Period.today, now);
      expect(today.goal, 120);
      expect(today.tomorrow, 80);
      expect((await repo.load(Period.today, DateTime(2027))).goal, 80);
      expect(await db.query('app_limits'), isEmpty);
      await expectLater(repo.saveGoal(0, now), throwsRangeError);
    },
  );
  test(
    'monthly average omits partial days and missing dates break the trend',
    () async {
      final db = await fixture();
      final user = (await db.query('user_profile')).single['id'];
      for (int i = 1; i <= 3; i++) {
        final d = '2026-12-0$i';
        await db.insert('wellbeing_days', {
          'user_id': user,
          'usage_date': d,
          'timezone': 'UTC',
          'day_start_ms': 0,
          'day_end_ms': 86400000,
          'coverage': i == 2 ? 'PARTIAL' : 'COMPLETE',
          'total_ms': i * 1000,
        });
        final row = {
          'user_id': user,
          'usage_date': d,
          'package_name': 'a.b',
          'foreground_ms': i * 1000,
          'open_count': 1,
        };
        await db.insert('wellbeing_daily_apps', {...row, 'app_label': 'App'});
        await db.insert('wellbeing_hourly_apps', {...row, 'hour': 11});
      }
      final report = await WellbeingRepository(
        db,
      ).load(Period.month, DateTime(2026, 12, 4));
      expect(report.total, 6000);
      expect(report.hours.length, 24);
      expect(report.hours[11], 2000);
      expect(report.trend, [1000, null, 3000, null]);
      expect(report.apps.single.opens, 3);
    },
  );
}
