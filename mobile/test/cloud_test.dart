import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/core/cloud/auth_client.dart';
import 'package:focusguard/core/cloud/sync_service.dart';
import 'package:focusguard/core/database/app_database.dart';
import 'package:focusguard/core/database/seed_questions.dart';
import 'package:focusguard/features/lock_engine/models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';
import 'database_test.dart' show TestBridge;

class Vault extends TestBridge {
  String? value;
  @override
  Future<String?> session() async => value;
  @override
  Future<void> saveSession(String? s) async {
    value = s;
  }

  @override
  Future<String> zone() async => 'Asia/Kolkata';
}

String uuid() => const Uuid().v4();
const endpoint = 'https://focus.example';
const stamp = '2026-12-01T00:00:00.000123Z';
const target = Choice(packageId: 'example.video', label: 'Video');
Json delta() => {
  'next_cursor': stamp,
  for (final table in [questions, ...tables]) table: <Json>[],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Vault vault;
  late AppDatabase store;
  late Database db;
  late String owner;
  setUp(() async {
    vault = Vault();
    store = AppDatabase(
      factory: databaseFactoryFfi,
      location: inMemoryDatabasePath,
      bridge: vault,
    );
    db = await store.database;
    await store.register(
      const Person(
        fullName: 'Test Name',
        email: 'user@example.org',
        phone: '+919999999999',
        age: 29,
      ),
    );
    owner = (await db.query('user_profile')).single['id'] as String;
    await store.budget(target, 5, true, 5);
  });
  test(
    'registration refuses missing or reserved canonical contacts before HTTP',
    () async {
      var calls = 0;
      final auth = AuthClient(
        store,
        MockClient((_) async {
          calls++;
          return http.Response('', 500);
        }),
        endpoint: endpoint,
      );
      for (final pair in const [
        ('', ''),
        ('valid@example.org', ''),
        ('', '+919999999999'),
        (ProfileContacts.reserved, '+919999999999'),
        ('valid@example.org', ProfileContacts.reserved),
      ]) {
        await db.update('user_profile', {
          'email': 'sealed-${pair.$1}',
          'phone_number': 'sealed-${pair.$2}',
        });
        await expectLater(
          auth.link('safe test passphrase', email: 'display@example.org'),
          throwsA(
            isA<CloudError>().having(
              (e) => e.denial,
              'reason',
              Denial.contacts,
            ),
          ),
        );
      }
      expect(calls, 0);
    },
  );
  test(
    'explicit contact completion keeps UUID, age and mode and links only canonical contacts',
    () async {
      await db.update('user_profile', {
        'email': 'sealed-',
        'phone_number': 'sealed-',
      });
      await expectLater(
        store.completeContacts('alex@example.org', 'bad'),
        throwsFormatException,
      );
      await store.completeContacts('alex@example.org', '+91 99999 99999');
      final row = (await db.query('user_profile')).single;
      expect(row['email'], 'sealed-alex@example.org');
      expect(row['phone_number'], 'sealed-+919999999999');
      expect(row['age'], 29);
      expect(row['protection_mode'], 'COGNITIVE_FRICTION');
      final auth = AuthClient(
        store,
        MockClient((request) async {
          final payload = jsonDecode(request.body) as Json;
          expect(payload['profile_id'], owner);
          expect(payload['email'], 'alex@example.org');
          expect(payload['phone_number'], '+919999999999');
          return http.Response(
            jsonEncode({
              'profile_id': owner,
              'access_token': 'a',
              'refresh_token': 'r',
            }),
            200,
          );
        }),
        endpoint: endpoint,
      );
      await auth.link('safe test passphrase', email: 'display@example.org');
      await expectLater(
        store.completeContacts('other@example.org', '+919999999999'),
        throwsStateError,
      );
    },
  );
  test(
    'large offline batch stages time, preserves edits and applies a remote grade only once',
    () async {
      vault.value = jsonEncode({
        'endpoint': endpoint,
        'profile_id': owner,
        'access_token': 'a',
        'refresh_token': 'r',
      });
      final b = db.batch();
      for (var i = 0; i < 199; i++) {
        b.insert('focus_schedules', {
          'id': uuid(),
          'user_id': owner,
          'title': 'Window $i',
          'days_of_week': '1',
          'start_time_hhmm': '08:00',
          'end_time_hhmm': '10:00',
        });
      }
      await b.commit(noResult: true);
      final q = (await db.query(
        questions,
        where: 'difficulty=1',
        limit: 1,
      )).single;
      final day = {
        'id': uuid(),
        'user_id': owner,
        'package_name': target.packageId,
        'usage_date': vault.day,
        'used_seconds': 300,
      };
      final event = {
        'id': uuid(),
        'user_id': owner,
        'package_name': target.packageId,
        'usage_date': vault.day,
        'question_id': q['id'],
        'selected_option': q['correct_option'],
        'is_correct': 1,
        'extension_granted_minutes': 5,
        'lives_after_attempt': 3,
        'attempted_ms': 100000,
      };
      await db.insert(logs, {
        ...day,
        'pending_attempt_id': event['id'],
        'pending_question_id': q['id'],
      });
      await db.insert(ledger, {...event, 'boot_count': 1, 'elapsed_ms': 500});
      final sizes = <int>[];
      final client = MockClient((r) async {
        if (r.method == 'GET') return http.Response(jsonEncode(delta()), 200);
        final data = jsonDecode(r.body) as Json;
        final ids = [
          for (final key in tables)
            for (final row
                in ((data[key] as List<dynamic>?) ?? []).cast<Json>())
              row['id'],
        ];
        expect(ids.toSet().length, ids.length);
        if (sizes.isEmpty) await store.budget(target, 9, true, 5);
        sizes.add(ids.length);
        return http.Response(
          jsonEncode({'accepted_ids': ids, 'id_remappings': {}}),
          200,
        );
      });
      await SyncService(AuthClient(store, client, endpoint: endpoint)).sync();
      expect(sizes, [200, 2, 1]);
      expect((await db.query('app_limits')).single['sync_status'], 'PENDING');
      expect((await db.query(logs)).single['sync_status'], 'SYNCED');
      final remote = {
        ...delta(),
        logs: [
          {
            ...day,
            'used_seconds': 600,
            'extensions_count': 2,
            'granted_extension_seconds': 600,
            'lives_remaining': 3,
            'server_updated_at': stamp,
          },
        ],
        ledger: [
          {...event, 'id': uuid(), 'server_updated_at': stamp},
        ],
      };
      await applyDelta(db, remote);
      await applyDelta(db, remote);
      expect((await db.query(ledger)).length, 2);
      expect((await db.query(logs)).single['granted_extension_seconds'], 600);
    },
  );

  tearDown(() async {
    await db.close();
  });

  for (final source in [2, 3, 4, 5, 6]) {
    test(
      'v$source upgrade preserves private and synced data plus accounting boundaries',
      () async {
        final dir = await Directory.systemTemp.createTemp();
        final path = '${dir.path}/upgrade.db';
        final first = await databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(
            version: source,
            onCreate: (d, _) async {
              for (final stmt in schemaStatements(
                File('test/schema_v$source.sql').readAsStringSync(),
              )) {
                await d.execute(stmt);
              }
              await seedQuestions(
                d,
                File('assets/data/question_bank_v1.json').readAsStringSync(),
              );
            },
          ),
        );
        final profile = (await db.query('user_profile')).single;
        final meta = {
          'singleton': 1,
          'device_id': uuid(),
          'timezone': 'Asia/Kolkata',
          'last_sync_cursor': stamp,
        };
        await first.insert('user_profile', profile);
        await first.insert('sync_metadata', meta);
        final rule = {
          ...(await db.query('app_limits')).single,
          'tracking_since_ms': 500,
          'observed_until_ms': 35500,
        };
        await first.insert('app_limits', rule);
        await first.insert(logs, {
          'id': uuid(),
          'user_id': owner,
          'package_name': target.packageId,
          'usage_date': vault.day,
          'used_seconds': 35,
          'used_remainder_ms': 720,
          'granted_extension_seconds': 300,
          'extensions_count': 1,
          'lives_remaining': 2,
        });
        final note = {
          ...(await first.query(questions, limit: 1)).single,
          'id': uuid(),
          'category': 'STUDY_NOTES',
          'source_type': 'AI_STUDY_NOTE',
          'user_id': owner,
          'document_id': uuid(),
          'server_updated_at': stamp,
          'sync_status': 'SYNCED',
        };
        await first.insert(questions, note);
        if (source >= 3) {
          await first.insert('tracking_coverage', {
            'package_name': target.packageId,
            'start_ms': 500,
            'end_ms': 35500,
          });
          await first.update('tracking_session_state', {
            'last_committed_ms': 35500,
            'package_name': target.packageId,
            'last_elapsed_ms': 777,
          });
        }
        if (source >= 4) {
          final window = uuid();
          await first.insert('focus_schedules', {
            'id': window,
            'user_id': owner,
            'title': 'Weekdays',
            'start_time_hhmm': '12:00',
            'end_time_hhmm': '14:00',
            'days_of_week': '1,2',
          });
          await first.insert('schedule_apps', {
            'id': uuid(),
            'schedule_id': window,
            'limit_id': rule['id'],
          });
          await first.insert('enforcement_preferences', {
            'package_name': target.packageId,
            'show_icon': 0,
          });
          await first.insert('enforcement_journal', {
            'package_name': target.packageId,
            'gate': 'WAIT',
            'updated_ms': 100,
          });
          await first.insert('enforcement_diagnostics', {
            'package_name': target.packageId,
            'gate': 'WAIT',
            'recorded_ms': 100,
          });
        }
        if (source >= 5) {
          for (final status in ['COMPLETED', 'ABANDONED', 'WARNING']) {
            final id = uuid();
            await first.insert('study_sessions', {
              'id': id,
              'user_id': owner,
              'subject_tag': 'Coding',
              'mode_id': 'Ice Melt',
              'preset': 'Quick Study',
              'seed': 42,
              'status': status,
              'timing_integrity': 'MONOTONIC',
              'focus_minutes': 25,
              'cycles': 1,
              'break_minutes': 0,
              'recall_count': 0,
              'started_at_utc_ms': 1700000000000,
              'ended_at_utc_ms': status == 'WARNING' ? null : 1700001500000,
            });
            await first.insert('study_session_runtime', {
              'session_id': id,
              'boot_count': 1,
              'last_elapsed_ms': 1500000,
              'last_utc_ms': 1700001500000,
              'elapsed_ms': 1500000,
              'committed_focus_ms': 1500000,
              'phase_end_utc_ms': 1700001500000,
              'revision': 3,
              'strikes': 0,
            });
            await first.insert('study_session_apps', {
              'session_id': id,
              'slot': 1,
              'app_ref': 'example.notes',
            });
            if (status == 'COMPLETED') {
              await first.insert('focus_xp_ledger', {
                'session_id': id,
                'reward_key': 'COMPLETION',
                'points': 25,
              });
              await first.insert('study_recall_attempts', {
                'session_id': id,
                'slot': 1,
                'question_id': note['id'],
                'source_type': 'AI_STUDY_NOTE',
              });
            }
          }
          await first.insert('restriction_removals', {
            'package_name': target.packageId,
            'due_date': '2028-01-01',
            'reason': 'Work/Study',
          });
          await first.insert('urgent_removal_tags', {
            'package_name': 'other.example',
            'removed_at': stamp,
            'reason': 'Urgent',
          });
          await first.insert('local_reactivations', {
            'package_name': 'other.readded',
            'server_deleted': 1,
          });
        }
        final before = {
          for (final table in [
            if (source >= 5) ...[
              'study_sessions',
              'study_session_runtime',
              'study_session_apps',
              'study_recall_attempts',
              'focus_xp_ledger',
              'restriction_removals',
              'urgent_removal_tags',
              'local_reactivations',
            ],
            if (source == 6) 'focus_mode_unlocks',
            if (source >= 3) 'tracking_session_state',
            if (source >= 4) ...[
              'schedule_apps',
              'focus_schedules',
              'enforcement_preferences',
              'enforcement_journal',
              'enforcement_diagnostics',
            ],
            'user_profile',
            'app_limits',
            'sync_metadata',
            logs,
            questions,
          ])
            table: await first.query(table, orderBy: 'rowid'),
        };
        vault.value = 'encrypted session outside SQLite';
        await first.close();
        final upgraded = await AppDatabase(
          factory: databaseFactoryFfi,
          location: path,
          bridge: vault,
        ).database;
        try {
          expect(await upgraded.getVersion(), 7);
          for (final entry in before.entries) {
            expect(
              await upgraded.query(
                entry.key,
                columns: entry.key == 'study_sessions'
                    ? entry.value.first.keys.toList()
                    : null,
                orderBy: 'rowid',
              ),
              entry.value,
            );
          }
          if (source == 5) {
            final sessions = await upgraded.query(
              'study_sessions',
              orderBy: 'rowid',
            );
            expect(sessions.map((r) => r['sync_status']), [
              'PENDING',
              'PENDING',
              'LOCAL',
            ]);
            expect(
              sessions.every(
                (r) =>
                    r['server_updated_at'] == null &&
                    r['strike_tracking_available'] == 0,
              ),
              isTrue,
            );
            expect((await upgraded.query('focus_mode_unlocks')).length, 8);
          }
          expect((await upgraded.query(questions)).length, 601);
          expect(
            (await upgraded.query(
              'tracking_session_state',
            )).single['last_committed_ms'],
            source >= 3 ? equals(35500) : isNull,
          );
          expect(
            (await upgraded.query('tracking_coverage')).single['end_ms'],
            35500,
          );
          expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          expect(vault.value, 'encrypted session outside SQLite');
          expect(tables.where((t) => t.startsWith('enforcement_')), isEmpty);
          final batch = upgraded.batch();
          for (var i = 0; i < 140; i++) {
            batch.insert('enforcement_diagnostics', {
              'package_name': target.packageId,
              'gate': 'WAIT',
              'recorded_ms': i,
            });
          }
          await batch.commit(noResult: true);
          expect((await upgraded.query('enforcement_diagnostics')).length, 128);
          expect(tables.where((t) => t.startsWith('tracking_')), isEmpty);
        } finally {
          await upgraded.close();
          await dir.delete(recursive: true);
        }
      },
    );
  }

  test(
    'actual v1 database migrates atomically with profile, rule and full catalog',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      final path = '${dir.path}/focusguard.db';
      final first = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (d, _) async {
            for (final stmt in schemaStatements(
              File('test/schema_v1.sql').readAsStringSync(),
            )) {
              await d.execute(stmt);
            }
            await seedQuestions(
              d,
              File('assets/data/question_bank_v1.json').readAsStringSync(),
            );
          },
        ),
      );
      await first.insert(
        'user_profile',
        (await db.query('user_profile')).single,
      );
      final rule = Map.of((await db.query('app_limits')).single)
        ..remove('domains')
        ..remove('deleted_at')
        ..remove('server_updated_at');
      await first.insert('app_limits', rule);
      await first.close();
      final migrated = await AppDatabase(
        factory: databaseFactoryFfi,
        location: path,
        bridge: vault,
      ).database;
      try {
        expect(await migrated.getVersion(), 7);
        expect((await migrated.query('user_profile')).single['id'], owner);
        expect((await migrated.query('app_limits')).single['id'], rule['id']);
        expect((await migrated.query(questions)).length, 600);
        expect(await migrated.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        expect(
          (await migrated.query('sync_metadata')).single['device_id'],
          isNotNull,
        );
      } finally {
        await migrated.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'registration, 401 rotation, remapping, tombstones and incremental pull',
    () async {
      await store.saveWindow(
        WindowRule(
          id: '',
          title: 'Read',
          days: [1],
          startMinute: 5,
          endMinute: 66,
          enabled: true,
          packages: [target.packageId],
        ),
      );
      final local = (await db.query('app_limits')).single['id'] as String;
      final canonical = uuid();
      var refresh = 0, pulls = 0;
      final token = {
        'profile_id': owner,
        'access_token': 'old',
        'refresh_token': 'secret',
      };
      final httpClient = MockClient((request) async {
        final path = request.url.path;
        final body = request.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(request.body) as Json;
        http.Response reply(Object value) =>
            http.Response(jsonEncode(value), 200);
        if (path.endsWith('/register')) {
          expect(body['profile_id'], owner);
          expect(body['full_name'], 'Test Name');
          expect(body['email'], 'user@example.org');
          expect(body['phone_number'], '+919999999999');
          expect(body['timezone'], 'Asia/Kolkata');
          return reply(token);
        }
        if (path.endsWith('/refresh')) {
          refresh++;
          expect(body['refresh_token'], 'secret');
          return reply({
            ...token,
            'access_token': 'new',
            'refresh_token': 'rotated',
          });
        }
        if (request.headers['Authorization'] == 'Bearer old') {
          return http.Response('', 401);
        }
        expect(request.headers['Authorization'], 'Bearer new');
        if (path.endsWith('/push')) {
          final ids = [
            for (final k in rules)
              for (final row in (body[k] as List<dynamic>? ?? []).cast<Json>())
                row['id'],
          ];
          return reply({
            'accepted_ids': ids,
            'id_remappings': {local: canonical},
          });
        }
        if (pulls++ > 0) expect(request.url.queryParameters['since'], stamp);
        final removed = Map.of((await db.query('app_limits')).single);
        expect(removed['id'], canonical);
        expect((await db.query('schedule_apps')).single['limit_id'], canonical);
        return reply({
          ...delta(),
          'app_limits': [
            {
              ...removed,
              'domains': [],
              'deleted_at': stamp,
              'server_updated_at': stamp,
            },
          ],
        });
      });
      final auth = AuthClient(store, httpClient, endpoint: endpoint);
      await auth.link('safe test passphrase');
      final sync = SyncService(auth);
      await Future.wait([sync.sync(), sync.sync()]);
      await sync.sync();
      expect(pulls, 2);
      expect(refresh, 1);
      expect(vault.value, contains('rotated'));
      expect((await store.overview()).budgets, isEmpty);
      expect((await db.query('schedule_apps')).single['sync_status'], 'SYNCED');
      final pkg =
          (await db.query('app_limits')).single['package_name'] as String;
      await store.budget(
        Choice(packageId: pkg, label: 'Re-added'),
        20,
        true,
        5,
      );
      await sync.sync();
      expect((await db.query('app_limits')).single['deleted_at'], isNull);
      expect(
        (await db.query('local_reactivations')).single['server_deleted'],
        1,
      );
    },
  );

  test(
    'urgent deletion syncs only tombstones and ignores stale pull',
    () async {
      vault.value = jsonEncode({
        'endpoint': endpoint,
        'profile_id': owner,
        'access_token': 'access',
        'refresh_token': 'token',
      });
      await store.saveWindow(
        WindowRule(
          id: '',
          title: 'Evening',
          startMinute: 1320,
          endMinute: 60,
          days: [1],
          packages: [target.packageId],
          enabled: true,
        ),
      );
      final stale = (await db.query('app_limits')).single;
      await db.insert(logs, {
        'id': uuid(),
        'package_name': target.packageId,
        'usage_date': vault.day,
        'user_id': owner,
        'used_seconds': 99,
      });
      await store.removeRestrictions(
        {target.packageId},
        now: true,
        reason: 'Urgent',
      );
      var pushes = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/push')) {
          pushes++;
          final packet = jsonDecode(request.body) as Json;
          expect(packet.keys, unorderedEquals(['device_id', ...rules]));
          final ids = <String>[];
          for (final name in rules) {
            final row = (packet[name] as List).single as Json;
            expect(row['deleted_at'], isNotNull);
            ids.add(row['id'] as String);
          }
          return http.Response(
            jsonEncode({'accepted_ids': ids, 'id_remappings': {}}),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            ...delta(),
            'app_limits': [
              {...stale, 'domains': [], 'server_updated_at': stamp},
            ],
          }),
          200,
        );
      });
      final service = SyncService(
        AuthClient(store, client, endpoint: endpoint),
      );
      await service.sync();
      await service.sync();
      expect(pushes, 1);
      expect((await store.overview()).budgets, isEmpty);
      expect((await db.query(logs)).single['used_seconds'], 99);
    },
  );
  test(
    'restore requires explicit review, survives rejection and clears only on receipt',
    () async {
      vault.value = jsonEncode({
        'endpoint': endpoint,
        'profile_id': owner,
        'access_token': 'access',
        'refresh_token': 'token',
      });
      final original = (await db.query('app_limits')).single;
      await applyDelta(db, {
        ...delta(),
        'app_limits': [
          {
            ...original,
            'domains': [],
            'deleted_at': stamp,
            'server_updated_at': stamp,
          },
        ],
      });
      await store.budget(target, 10, true, 5);
      int status = 403, pushes = 0;
      final service = SyncService(
        AuthClient(
          store,
          MockClient((request) async {
            if (request.url.path.endsWith('/pull')) {
              return http.Response(jsonEncode(delta()), 200);
            }
            pushes++;
            final body = jsonDecode(request.body) as Json;
            final row = (body['app_limits'] as List).single as Json;
            expect(row['reactivate'], true);
            expect(row['server_updated_at'], stamp);
            expect(row.containsKey('user_id'), false);
            return http.Response(
              jsonEncode({
                'accepted_ids': [original['id']],
                'id_remappings': {},
              }),
              status,
            );
          }),
          endpoint: endpoint,
        ),
      );
      await service.sync();
      expect(pushes, 0);
      final reviewed = (await service.restorations()).single;
      for (final code in [403, 409]) {
        status = code;
        await expectLater(
          service.restore(reviewed),
          throwsA(isA<CloudError>().having((e) => e.status, 'status', code)),
        );
        expect(await service.restorations(), hasLength(1));
      }
      status = 200;
      await service.restore(reviewed);
      expect(await db.query('local_reactivations'), isEmpty);
      expect((await db.query('app_limits')).single['sync_status'], 'SYNCED');
      await expectLater(service.restore(reviewed), throwsA(isA<CloudError>()));
      expect(pushes, 3);
    },
  );

  test(
    'another device accepts only a newer active revision and follows pagination',
    () async {
      final original = (await db.query('app_limits')).single;
      await applyDelta(db, {
        ...delta(),
        'app_limits': [
          {
            ...original,
            'domains': [],
            'deleted_at': stamp,
            'server_updated_at': stamp,
          },
        ],
      });
      await applyDelta(db, {
        ...delta(),
        'app_limits': [
          {
            ...original,
            'deleted_at': null,
            'domains': [],
            'server_updated_at': stamp,
          },
        ],
      });
      expect((await store.overview()).budgets, isEmpty);
      vault.value = jsonEncode({
        'endpoint': endpoint,
        'profile_id': owner,
        'access_token': 'access',
        'refresh_token': 'token',
      });
      const middle = '2026-12-01T00:00:01Z', end = '2026-12-01T00:00:02Z';
      var calls = 0;
      final service = SyncService(
        AuthClient(
          store,
          MockClient((request) async {
            expect(
              request.url.queryParameters['since'],
              calls == 0 ? stamp : middle,
            );
            return http.Response(
              jsonEncode(
                calls++ == 0
                    ? {...delta(), 'next_cursor': middle, 'has_more': true}
                    : {
                        ...delta(),
                        'next_cursor': end,
                        'app_limits': [
                          {...original, 'domains': [], 'server_updated_at': end}
                            ..remove('deleted_at'),
                        ],
                      },
              ),
              200,
            );
          }),
          endpoint: endpoint,
        ),
      );
      await service.sync();
      expect(calls, 2);
      expect((await store.overview()).budgets.single.minutes, 5);
      expect((await db.query('sync_metadata')).single['last_sync_cursor'], end);
      await expectLater(
        applyDelta(db, {
          ...delta(),
          'next_cursor': end,
          'app_limits': [
            {
              ...original,
              'user_id': uuid(),
              'server_updated_at': end,
              'domains': [],
            },
          ],
        }),
        throwsA(isA<CloudError>().having((e) => e.status, 'status', 403)),
      );
    },
  );

  test(
    'stale offline edit loses to deletion and never becomes consent',
    () async {
      vault.value = jsonEncode({
        'endpoint': endpoint,
        'profile_id': owner,
        'access_token': 'access',
        'refresh_token': 'token',
      });
      final original = (await db.query('app_limits')).single;
      var pushes = 0;
      final service = SyncService(
        AuthClient(
          store,
          MockClient((request) async {
            if (request.url.path.endsWith('/push')) {
              pushes++;
              expect(request.body, isNot(contains('reactivate')));
              return http.Response('{}', 409);
            }
            return http.Response(
              jsonEncode({
                ...delta(),
                'app_limits': [
                  {
                    ...original,
                    'domains': [],
                    'deleted_at': stamp,
                    'server_updated_at': stamp,
                  },
                ],
              }),
              200,
            );
          }),
          endpoint: endpoint,
        ),
      );
      await expectLater(service.sync(), throwsA(isA<CloudError>()));
      await service.sync();
      expect(pushes, 1);
      expect(await service.restorations(), isEmpty);
      expect((await store.overview()).budgets, isEmpty);
    },
  );

  test('offline and unauthenticated leave pending rules intact', () async {
    final client = MockClient(
      (_) async => throw const SocketException('offline'),
    );
    final service = SyncService(AuthClient(store, client, endpoint: endpoint));
    await service.sync();
    vault.value = jsonEncode({
      'endpoint': endpoint,
      'profile_id': owner,
      'access_token': 'access',
      'refresh_token': 'token',
    });
    await expectLater(service.sync(), throwsA(isA<SocketException>()));
    expect((await db.query('app_limits')).single['sync_status'], 'PENDING');
    expect((await store.overview()).budgets.single.minutes, 5);
  });

  test('rollback on foreign notes and restrictive merge of usage', () async {
    final entry = {
      'id': uuid(),
      'package_name': target.packageId,
      'usage_date': vault.day,
      'user_id': owner,
      'used_seconds': 500,
      'lives_remaining': 2,
      'sync_status': 'SYNCED',
    };
    await db.insert(logs, entry);
    final note = {
      ...(await db.query(questions, limit: 1)).single,
      'id': uuid(),
      'document_id': uuid(),
      'user_id': owner,
      'category': 'STUDY_NOTES',
      'source_type': 'AI_STUDY_NOTE',
      'server_updated_at': stamp,
    };
    await expectLater(
      applyDelta(db, {
        ...delta(),
        questions: [
          note,
          {...note, 'user_id': uuid()},
        ],
      }),
      throwsA(isA<CloudError>()),
    );
    expect(
      (await db.query('sync_metadata')).single['last_sync_cursor'],
      isNull,
    );
    expect((await db.query(questions)).length, 600);
    await applyDelta(db, {
      ...delta(),
      questions: [note],
      logs: [
        {
          ...entry,
          'used_seconds': 20,
          'lives_remaining': 0,
          'is_hard_locked': true,
          'cooldown_until_utc': stamp,
        },
      ],
    });
    final merged = (await db.query(logs)).single;
    expect(merged['used_seconds'], 500);
    expect(merged['is_hard_locked'], 1);
    expect(merged['cooldown_until_utc'], stamp);
    expect((await db.query(questions)).length, 601);
  });
}
