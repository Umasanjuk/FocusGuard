import 'dart:math';
import 'dart:io';
import 'package:focusguard/features/study_mode/study_engine.dart';
import 'package:focusguard/features/study_mode/study_store.dart'
    show StudyStore;
import 'package:focusguard/features/study_mode/scenes.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/shared/widgets/hold_action.dart';
import 'database_test.dart' show TestBridge;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

class ClockBridge extends TestBridge {
  late Database db;
  int ms = 0, boot = 57;
  @override
  Future<Map<String, int>> studyClock(String? id) async => {
    'utc': 1700000000000 + ms,
    'elapsed': ms,
    'boot': boot,
    'revision': id == null
        ? -1
        : (await db.query(
                'study_session_runtime',
                where: 'session_id=?',
                whereArgs: [id],
              )).single['revision']
              as int,
  };
}

StudyPlan plan([int count = 5]) => StudyPlan(
  subject: 'Math',
  preset: 'Pomodoro',
  scene: scenes.first,
  minutes: 5,
  cycles: 2,
  breakMinutes: 2,
  seed: 3,
  recall: 2,
  apps: List.generate(count, (i) => 'reader.$i'),
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('breaks, warning expiry, elapsed rollback, boot and clock change', () {
    expect(() => plan(6), throwsArgumentError);
    StudyClock at(int ms) => StudyClock(1000000 + ms, ms, 9);
    final a = StudySession('a', plan(), at(0)).advance(at(298000), warn: true);
    expect(a.status, StudyStatus.warning);
    final b = a.advance(at(301000));
    expect(b.status, StudyStatus.running);
    expect(b.warningUntil, isNull);
    expect(b.resting, isTrue);
    expect(b.phaseEndUtc, 1420000);
    expect(b.committed, 300000);
    expect(b.advance(at(430000)).committed, 310000);
    for (final bad in [
      at(2),
      const StudyClock(1500000, 500000, 10),
      const StudyClock(9999999, 500000, 9),
    ]) {
      final s = b.advance(bad);
      expect(s.verified, isFalse);
      expect(s.active, isFalse);
      expect(s.committed, b.committed);
    }
  });
  testWidgets('fourteen scenes, reduced motion and non-repeating surprise', (
    t,
  ) async {
    expect(scenes.toSet().length, 14);
    for (final name in scenes) {
      final pick = surprise(name, Random(7), previousSession: scenes.last);
      expect(packs.first.modes, contains(pick));
      expect(pick, isNot(name));
      expect(pick, isNot(scenes.last));
      for (final state in SceneState.values) {
        final x = state == SceneState.completed
            ? 1.0
            : state == SceneState.failed
            ? 0.0
            : 0.5;
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LivingScene(
                FocusSceneController(name, 32, x, state),
                animate: false,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
    }
  });
  testWidgets('Emergency Exit needs uninterrupted three second hold', (
    t,
  ) async {
    int calls = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HoldAction('Emergency Exit', () => calls++)),
      ),
    );
    final point = t.getCenter(find.text('Emergency Exit'));
    final drag = await t.startGesture(point);
    await drag.moveBy(const Offset(0, 30));
    await t.pump(const Duration(seconds: 4));
    await drag.up();
    expect(calls, 0);
    for (final complete in [false, true]) {
      final finger = await t.startGesture(point);
      await t.pump(const Duration(milliseconds: 2999));
      expect(calls, 0);
      if (complete) {
        await t.pump(const Duration(milliseconds: 1));
      }
      await finger.up();
      await t.pumpAndSettle();
    }
    expect(calls, 1);
  });
  group('offline v6', () {
    sqfliteFfiInit();
    late AppDatabase api;
    late ClockBridge bridge;
    late Database db;
    const app = Choice(packageId: 'example.video', label: 'Video');
    const person = Person(
      fullName: 'Test Profile',
      email: 'test@example.com',
      phone: '+919999999999',
      age: 29,
    );
    setUp(() async {
      bridge = ClockBridge();
      api = AppDatabase(
        bridge: bridge,
        factory: databaseFactoryFfi,
        location: inMemoryDatabasePath,
      );
      db = bridge.db = await api.database;
      await api.register(person);
    });
    tearDown(() async => db.close());

    test(
      'resume past breaks, revision guard, isolated recall and idempotent XP',
      () async {
        final store = StudyStore(api);
        final first = await store.start(plan());
        bridge.ms = 350000;
        final restored = (await store.latest())!;
        expect(restored.plan.apps, plan().apps);
        final paused = await store.reconcile(restored);
        expect(paused.committed, 300000);
        await expectLater(store.reconcile(first), throwsStateError);
        bridge.ms = 900000;
        final done = await store.reconcile(paused);
        expect(done.status, StudyStatus.completed);
        expect(done.committed, 600000);
        expect(done.phaseEndUtc, first.last.utc + 720000);
        expect(
          (await db.query('study_sessions')).single['ended_at_utc_ms'],
          done.phaseEndUtc,
        );
        await store.reconcile(done);
        expect(await store.xp(), 10);
        final quiz = await store.questions(done.id);
        expect(quiz.length, 2);
        final row = (await db.rawQuery(
          'SELECT q.correct_option FROM study_recall_attempts a JOIN question_bank q ON q.id=a.question_id WHERE slot=1',
        )).single;
        final answer = row['correct_option'] as String;
        expect(await store.answer(done.id, 1, answer), isTrue);
        expect(await store.answer(done.id, 1, answer), isFalse);
        expect(await store.xp(), 15);
        expect(await db.query('unlock_attempts'), isEmpty);
        expect(await db.query('daily_usage_logs'), isEmpty);
      },
    );
    test(
      'owner notes take priority and deletion preserves recall history',
      () async {
        final user = (await db.query('user_profile')).single;
        final q = (await db.query('question_bank', limit: 1)).single;
        final note = const Uuid().v4();
        await db.insert('question_bank', {
          ...q,
          'id': note,
          'category': 'STUDY_NOTES',
          'source_type': 'AI_STUDY_NOTE',
          'user_id': user['id'],
          'document_id': const Uuid().v4(),
          'server_updated_at': '2026-12-20T00:00:00Z',
          'sync_status': 'SYNCED',
        });
        final store = StudyStore(api);
        final s = await store.start(plan());
        bridge.ms = 720000;
        await store.reconcile(s);
        final quiz = await store.questions(s.id);
        expect(quiz.first['source_type'], 'AI_STUDY_NOTE');
        expect(quiz.last['source_type'], 'BUILTIN');
        await store.answer(s.id, 1, q['correct_option'] as String);
        await db.delete('question_bank', where: 'id=?', whereArgs: [note]);
        final saved = (await db.query(
          'study_recall_attempts',
          where: 'slot=1',
        )).single;
        expect(saved['question_id'], isNull);
        expect(saved['source_type'], 'AI_STUDY_NOTE');
        expect(saved['is_correct'], 1);
        expect(await store.xp(), 15);
      },
    );
    test(
      'native promotion SQL removes multiple targets only on the due day',
      () async {
        const other = Choice(packageId: 'example.audio', label: 'Audio');
        for (final a in [app, other]) {
          await api.budget(a, 5, true, 5);
        }
        await api.removeRestrictions({
          app.packageId,
          other.packageId,
        }, now: false);
        final due = (await db.query('restriction_removals')).first['due_date'];
        final source = await File(
          'android/app/src/main/kotlin/com/focusguard/app/data/FocusStore.kt',
        ).readAsString();
        final sql = source
            .split('fun promote(day: String)')
            .last
            .split('"""')[1];
        await db.execute(sql, ['2000-01-01']);
        expect((await api.overview()).budgets.length, 2);
        await db.execute(sql, [due]);
        expect((await api.overview()).budgets, isEmpty);
        expect(await db.query('restriction_removals'), isEmpty);
      },
    );
    test('reboot after checkpoint releases timer without XP', () async {
      final store = StudyStore(api);
      final s = await store.start(plan());
      bridge.ms = 25000;
      await store.reconcile(s);
      bridge.boot++;
      bridge.ms = 999999;
      final result = await store.reconcile((await store.latest())!);
      expect(result.active, isFalse);
      expect(result.committed, 25000);
      expect(await store.xp(), 0);
      expect(
        (await db.query('study_sessions')).single['timing_integrity'],
        'UNVERIFIED',
      );
      await store.start(plan());
    });
    test(
      'defer then urgent at zero lives preserves history and reuses identity',
      () async {
        await api.budget(app, 1, true, 5);
        await api.saveWindow(
          WindowRule(
            id: '',
            title: 'Evening',
            startMinute: 1320,
            endMinute: 60,
            days: [1, 2],
            packages: [app.packageId],
            enabled: true,
          ),
        );
        final limit = (await db.query('app_limits')).single;
        final keys = {
          'user_id': limit['user_id'],
          'package_name': app.packageId,
          'usage_date': bridge.day,
        };
        final q = (await db.query(
          'question_bank',
          where: 'difficulty=1',
          limit: 1,
        )).single;
        final id = const Uuid().v4();
        await db.insert('daily_usage_logs', {
          ...keys,
          'id': const Uuid().v4(),
          'used_seconds': 60,
          'lives_remaining': 1,
          'pending_attempt_id': id,
          'pending_question_id': q['id'],
        });
        await db.insert('unlock_attempts', {
          ...keys,
          'id': id,
          'question_id': q['id'],
          'selected_option': q['correct_option'] == 'A' ? 'B' : 'A',
          'is_correct': 0,
          'lives_after_attempt': 0,
          'attempted_ms': 1700000000000,
          'elapsed_ms': 150000,
          'boot_count': 57,
        });
        await api.removeRestrictions({app.packageId}, now: false);
        expect((await api.overview()).budgets.single.removing, isTrue);
        final before = bridge.invalidations;
        await api.removeRestrictions(
          {app.packageId},
          now: true,
          reason: 'Work/Study',
        );
        expect(
          (await db.query('urgent_removal_tags')).single['reason'],
          'Work/Study',
        );
        expect(bridge.invalidations, before + 1);
        for (final table in [
          'app_limits',
          'focus_schedules',
          'schedule_apps',
        ]) {
          final row = (await db.query(table)).single;
          expect(row['deleted_at'], isNotNull);
          expect(row['sync_status'], 'PENDING');
        }
        expect((await db.query('app_limits')).single['is_active'], 0);
        expect(await db.query('restriction_removals'), isEmpty);
        expect((await api.overview()).budgets, isEmpty);
        await api.budget(app, 15, true, 5);
        final active = (await db.query('app_limits')).single;
        expect(active['id'], limit['id']);
        expect(active['deleted_at'], isNull);
        expect(active['is_active'], 1);
        expect(
          (await db.query('daily_usage_logs')).single['lives_remaining'],
          0,
        );
        expect((await db.query('unlock_attempts')).single['id'], id);
      },
    );
  });
}
