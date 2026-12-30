import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/core/database/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'database_test.dart' show TestBridge;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'late v7 DDL failure rolls back the entire upgrade including version',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      final file = '${dir.path}/old.db';
      final old = await databaseFactoryFfi.openDatabase(
        file,
        options: OpenDatabaseOptions(
          version: 6,
          onCreate: (db, _) async {
            for (final s in schemaStatements(
              File('test/schema_v6.sql').readAsStringSync(),
            )) {
              await db.execute(s);
            }
            await db.execute('CREATE TABLE wellbeing_rewards(conflict TEXT)');
            await db.update('tracking_session_state', {
              'last_committed_ms': 12345,
            });
          },
        ),
      );
      await old.close();
      final app = AppDatabase(
        factory: databaseFactoryFfi,
        location: file,
        bridge: TestBridge(),
      );
      await expectLater(app.database, throwsA(isA<DatabaseException>()));
      final after = await databaseFactoryFfi.openDatabase(file);
      expect(await after.getVersion(), 6);
      expect(
        await after.rawQuery(
          "SELECT * FROM sqlite_master WHERE name='wellbeing_sessions'",
        ),
        isEmpty,
      );
      expect(
        (await after.query(
          'tracking_session_state',
        )).single['last_committed_ms'],
        12345,
      );
      await after.close();
      await dir.delete(recursive: true);
    },
  );
}
