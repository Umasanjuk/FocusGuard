import 'dart:convert';
import 'package:flutter/services.dart';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/core/cloud/auth_client.dart';
import 'package:focusguard/core/cloud/sync_service.dart';
import 'package:focusguard/core/cloud/study_sync.dart';
import 'package:focusguard/features/study_mode/study_engine.dart';
import 'package:focusguard/features/study_mode/study_store.dart'
    show StudyStore;
import 'package:focusguard/features/study_mode/study_insights.dart';
import 'package:focusguard/features/study_mode/scenes.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'app_test.dart' show Fixture, load;
import 'cloud_test.dart' show uuid, delta, stamp, endpoint;
import 'study_test.dart' show ClockBridge;

class StudyBridge extends ClockBridge {
  String? credentials;
  @override
  Future<String?> session() async => credentials;
}

StudyPlan course(int minutes, {int recall = 0, String scene = 'Ice Melt'}) =>
    StudyPlan(
      subject: 'Art',
      preset: 'Custom',
      scene: scene,
      minutes: minutes,
      seed: 7,
      recall: recall,
      apps: ['private.reader'],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  testWidgets('360dp dark Study Insights shows offline state', (t) async {
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    const channel = MethodChannel('com.focusguard.app/native.v1');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (c) async => c.method == 'protectionHealth' ? 'Active' : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await load(t, Fixture(registered: true));
    t.view.physicalSize = const Size(360, 780);
    await t.pumpAndSettle();
    await t.tap(find.text('Insights'));

    await t.pumpAndSettle();
    expect(find.text('Study Insights'), findsOneWidget);
    expect(find.textContaining('This device'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  test(
    'v5 migration failure rolls back DDL, metadata and user_version',
    () async {
      final folder = await Directory.systemTemp.createTemp();
      final path = '${folder.path}/rollback.db';
      final raw = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 5,
          onCreate: (d, _) async {
            for (final stmt in schemaStatements(
              File('test/schema_v5.sql').readAsStringSync(),
            )) {
              await d.execute(stmt);
            }
            await d.insert('restriction_removals', {
              'package_name': 'work.app',
              'due_date': '2030-01-01',
              'reason': 'Urgent',
            });
            await d.execute('CREATE TABLE focus_mode_unlocks(bad TEXT)');
          },
        ),
      );
      await raw.close();
      final app = AppDatabase(
        factory: databaseFactoryFfi,
        location: path,
        bridge: StudyBridge(),
      );
      await expectLater(app.database, throwsA(isA<DatabaseException>()));
      final check = await databaseFactoryFfi.openDatabase(path);
      try {
        expect(await check.getVersion(), 5);
        expect(
          (await check.rawQuery(
            'PRAGMA table_info(study_sessions)',
          )).map((c) => c['name']),
          isNot(contains('sync_status')),
        );
        expect(
          (await check.query('restriction_removals')).single['reason'],
          'Urgent',
        );
      } finally {
        await check.close();
        await folder.delete(recursive: true);
      }
    },
  );
  group('study v6', () {
    late StudyBridge bridge;
    late Database db;
    late StudyStore store;
    late AppDatabase app;
    late String owner;
    setUp(() async {
      bridge = StudyBridge();
      app = AppDatabase(
        factory: databaseFactoryFfi,
        location: inMemoryDatabasePath,
        bridge: bridge,
      );
      db = bridge.db = await app.database;
      await app.register(
        const Person(
          fullName: 'Test User',
          email: 'user@example.org',
          phone: '+919999999999',
          age: 20,
        ),
      );
      owner = (await db.query('user_profile')).single['id'] as String;
      store = StudyStore(app);
      bridge.credentials = jsonEncode({
        'profile_id': owner,
        'endpoint': endpoint,
        'access_token': 'test',
        'refresh_token': 'test',
      });
    });
    tearDown(() async => db.close());
    Future<StudySession> complete(int minutes, {int recall = 0}) async {
      final s = await store.start(
        course(minutes, recall: recall),
        tracking: true,
      );
      bridge.ms += minutes * 60000;
      return store.reconcile(s);
    }

    test('only ledger awards unlock packs at 25,75,150 permanently', () async {
      expect(await store.unlocked(), packs.first.modes.toSet());
      await expectLater(
        store.start(course(5, scene: 'Beeswax Candle')),
        throwsStateError,
      );
      final scores = [25, 50, 75];
      for (final (index, score) in scores.indexed) {
        final s = await complete(score);
        await store.reconcile(s);
        final eligible = await store.unlocked();
        expect(eligible, {
          for (final pack in packs.take(index + 2)) ...pack.modes,
        });
        for (int i = 0; i < 40; i++) {
          expect(
            eligible,
            contains(surprise('Ice Melt', Random(i), unlocked: eligible)),
          );
        }
      }
      expect(await store.xp(), 150);
      for (final name in scenes) {
        final s = await store.start(course(5, scene: name));
        await store.reconcile(s, abandon: true);
      }
      expect(await store.unlocked(), scenes.toSet());
    });
    test('recall finalization and active exclusion', () async {
      final s = await complete(5, recall: 1);
      expect(await studySummaries(db, pending: true), isEmpty);
      await store.answer(s.id, 1, 'A');
      await store.start(course(10));
      final row = (await studySummaries(db, pending: true)).single;
      expect(row['recall_total'], 1);
      expect(row['actual_focus_seconds'], 300);
    });
    test(
      'legacy response preserves pending, study server syncs only summaries and imports without awards',
      () async {
        final s = await complete(25);
        int pushes = 0;
        bool supports = false;
        Json? sent;
        final remote = uuid();
        final client = MockClient((req) async {
          if (req.url.path.endsWith('/push')) {
            pushes++;
            final payload = jsonDecode(req.body) as Json;
            expect(payload.keys, ['study_sessions']);
            sent = (payload['study_sessions'] as List).single as Json;
            expect(
              sent!.keys,
              unorderedEquals([
                'id',
                'subject_tag',
                'mode_id',
                'preset',
                'status',
                'started_at_utc_ms',
                'ended_at_utc_ms',
                'cycles',
                'break_minutes',
                'focus_minutes',
                'timing_integrity',
                'planned_focus_seconds',
                'actual_focus_seconds',
                'distraction_strikes',
                'strike_tracking_available',
                'recall_total',
                'recall_correct',
              ]),
            );
            return http.Response(
              jsonEncode({
                'accepted_ids': [s.id],
                'id_remappings': {},
              }),
              200,
            );
          }
          final value = delta();
          if (supports) {
            value['study_sessions'] = [
              if (sent != null)
                for (final key in [s.id, remote])
                  {
                    ...sent!,
                    'id': key,
                    'user_id': owner,
                    'server_updated_at': stamp,
                  },
            ];
          }
          return http.Response(jsonEncode(value), 200);
        });
        final service = SyncService(
          AuthClient(app, client, endpoint: endpoint),
        );
        await service.sync();
        expect(pushes, 0);
        expect(
          (await db.query('study_sessions')).single['sync_status'],
          'PENDING',
        );
        supports = true;
        await service.sync();
        await service.sync();
        expect(pushes, 1);
        expect(
          (await db.query(
            'study_sessions',
            where: "sync_status='SYNCED'",
          )).length,
          2,
        );
        expect((await db.query('study_session_runtime')).length, 1);
        expect(await store.xp(), 25);
        expect((await store.latest())!.id, s.id);
        await expectLater(
          applyDelta(db, {
            ...delta(),
            'study_sessions': [
              {...sent!, 'user_id': uuid(), 'server_updated_at': stamp},
            ],
          }),
          throwsA(isA<CloudError>()),
        );
      },
    );
    test('local dates, overlap and missing strike tracking', () async {
      await complete(25);
      final row = (await studySummaries(db)).single;
      final now = DateTime.fromMillisecondsSinceEpoch(
        row['ended_at_utc_ms'] as int,
      );
      final result = localStudy([
        row,
        {...row, 'id': uuid(), 'strike_tracking_available': false},
      ], now);
      expect(result['weekly_focus_seconds'], 1500);
      expect(result['distraction_strikes'], isNull);
      expect(result['pure_focus_streak'], 0);
    });
  });
}
