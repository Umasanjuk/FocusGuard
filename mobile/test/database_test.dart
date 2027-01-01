import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/core/database/app_database.dart';
import 'package:focusguard/core/platform/native_bridge.dart';
import 'package:focusguard/core/utils/date_time_utils.dart';
import 'package:focusguard/features/lock_engine/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

class TestBridge extends NativeBridge {
  int invalidations = 0;
  @override
  Future<void> rulesChanged() async {
    invalidations++;
  }

  String day = '2026-12-31';

  @override
  Future<Map<String, Object?>> refresh() async => {
    'day': day,
    'scheduled': <String>[],
    'usage': true,
    'access': true,
    'overlay': true,
  };

  @override
  Future<void> checkTarget(String package) async {
    if (package == 'android') throw ArgumentError();
  }

  @override
  Future<List<String>> contacts(
    List<String> fields, {
    required bool encrypt,
  }) async => fields
      .map((value) => encrypt ? 'sealed-$value' : value.substring(7))
      .toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late AppDatabase api;
  late TestBridge bridge;
  late Database db;
  const app = Choice(packageId: 'example.video', label: 'Video');
  const person = Person(
    fullName: 'Test Profile',
    email: 'test@example.com',
    phone: '+919999999999',
    age: 29,
  );
  setUp(() async {
    bridge = TestBridge();
    api = AppDatabase(
      bridge: bridge,
      factory: databaseFactoryFfi,
      location: inMemoryDatabasePath,
    );
    db = await api.database;
  });
  tearDown(() async => db.close());
  test(
    'reserved contact plaintext fails before inserting any profile',
    () async {
      await expectLater(
        api.register(
          const Person(
            fullName: 'Test',
            email: ProfileContacts.reserved,
            phone: '',
            age: 13,
          ),
        ),
        throwsFormatException,
      );
      expect(await db.query('user_profile'), isEmpty);
    },
  );
  test('only successfully decoded blanks are optional', () async {
    await api.register(
      const Person(fullName: 'Test', email: '', phone: '', age: 13),
    );
    final profile = (await api.overview()).profile!;
    expect(profile.email, isEmpty);
    expect(profile.phone, isEmpty);
    expect(profile.mode, ProtectionMode.cognitive);
    await db.update('user_profile', {'email': 'bad'});
    // TestBridge rejects the truncated envelope. The app must propagate it.
    await expectLater(api.overview(), throwsRangeError);
  });

  test(
    'stricter fields apply now and only weaker fields wait for tomorrow',
    () async {
      await api.register(person);
      await api.budget(app, 30, false, 5);
      await api.budget(app, 1, true, 10);
      final first = (await db.query('app_limits')).single;
      expect(first['is_active'], 1);
      expect(first['daily_limit_minutes'], 1);
      expect(first['extension_minutes'], 5);
      expect(first['next_extension'], 10);
      await api.budget(app, 45, false, 5);
      final next = (await db.query('app_limits')).single;
      expect(next['daily_limit_minutes'], 1);
      expect(next['is_active'], 1);
      expect(next['next_minutes'], 45);
      expect(next['next_active'], 0);
      expect(bridge.invalidations, 3);
    },
  );

  test('shipped DDL matches docs and imports every question once', () async {
    expect(
      File('assets/data/schema.sql').readAsStringSync(),
      File('../docs/schema.sql').readAsStringSync(),
    );
    expect(
      (await db.rawQuery('SELECT count(*) n FROM question_bank')).single['n'],
      600,
    );
    expect((await db.rawQuery('PRAGMA foreign_keys')).single.values.single, 1);
    expect(
      (await db.rawQuery('PRAGMA integrity_check')).single.values.single,
      'ok',
    );
    expect((await api.overview()).profile, isNull);
  });

  test('age and mode are frozen and contact fields are transformed', () async {
    await api.register(person);
    expect(
      (await db.query('user_profile')).single['full_name'],
      'sealed-Test Profile',
    );
    expect((await api.overview()).profile!.fullName, person.fullName);
    expect((await api.overview()).quizMode, isTrue);
    await expectLater(
      db.update('user_profile', {'age': 28}),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(api.register(person), throwsA(isA<DatabaseException>()));
    await expectLater(
      api.setWellness(const Wellness(remind: true)),
      throwsStateError,
    );
    await expectLater(
      api.budget(
        const Choice(packageId: 'android', label: 'System'),
        1,
        true,
        5,
      ),
      throwsArgumentError,
    );
  });

  test(
    'per-app settings and zero-filled local week roll into next year',
    () async {
      await api.register(person);
      await api.budget(app, 5, true, 10);
      await api.budget(app, 20, false, 5);
      final id = (await db.query('user_profile')).single['id'];
      await db.insert('daily_usage_logs', {
        'id': const Uuid().v4(),
        'user_id': id,
        'package_name': app.packageId,
        'usage_date': bridge.day,
        'used_seconds': 300,
        'lives_remaining': 0,
        'is_hard_locked': 1,
      });
      final current = await api.overview();
      expect(current.budgets.single.extension, 10);
      expect(current.budgets.single.nextExtension, 5);
      expect(current.budgets.single.lives, 0);
      expect(current.weekSeconds, [0, 0, 0, 0, 0, 0, 300]);
      bridge.day = '2027-01-01';
      final next = await api.overview();
      expect(next.budgets.single.lives, 3);
      expect(next.budgets.single.secondsUsed, 0);
      expect(next.weekSeconds, [0, 0, 0, 0, 0, 300, 0]);
      expect(lastWeek(DateTime(2028, 3, 1))[5], '2028-02-29');
    },
  );

  test(
    'wellness settings and overnight schedules round trip transactionally',
    () async {
      await api.register(
        const Person(
          fullName: 'Test',
          email: 't@example.com',
          phone: '+919999999999',
          age: 30,
        ),
      );
      await api.setWellness(
        const Wellness(remind: true, startMinute: 1320, endMinute: 420),
      );
      await api.budget(app, 30, true, 5);
      await api.saveWindow(
        WindowRule(
          id: '',
          title: 'Evening',
          startMinute: 1320,
          endMinute: 60,
          days: const [1, 2, 3],
          packages: [app.packageId],
          enabled: true,
        ),
      );
      final snapshot = await api.overview();
      expect(snapshot.quizMode, isFalse);
      expect(snapshot.wellness.startMinute, 1320);
      expect(snapshot.windows.single.days, [1, 2, 3]);
      expect(snapshot.windows.single.packages, [app.packageId]);
      await api.removeWindow(snapshot.windows.single.id);
      expect((await api.overview()).windows, isEmpty);
      for (final table in ['schedule_apps', 'focus_schedules']) {
        final removed = (await db.query(table)).single;
        expect(removed['deleted_at'], isNotNull);
        expect(removed['sync_status'], 'PENDING');
      }
    },
  );
}
