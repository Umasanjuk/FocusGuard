import 'dart:io';
import 'package:flutter/services.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:focusguard/features/study_mode/study_store.dart'
    show StudyStore;
import 'package:focusguard/features/study_mode/study_engine.dart';
import 'study_test.dart' show plan, ClockBridge;
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/study_mode/focus_interruption_controller.dart';
import 'package:focusguard/features/study_mode/focus_page.dart';
import 'package:focusguard/features/study_mode/interruption_setup.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'app_test.dart' show Fixture, load;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native study SQL invalidates stale Flutter writes without daily rows',
    () async {
      sqfliteFfiInit();
      final bridge = ClockBridge();
      final app = AppDatabase(
        bridge: bridge,
        factory: databaseFactoryFfi,
        location: inMemoryDatabasePath,
      );
      final db = bridge.db = await app.database;
      addTearDown(db.close);
      await app.register(
        const Person(
          fullName: 'Test User',
          email: 'user@example.com',
          phone: '+919999999999',
          age: 23,
        ),
      );
      final store = StudyStore(app);
      final session = await store.start(plan());
      final source = await File(
        'android/app/src/main/kotlin/com/focusguard/app/study/StudyRuntimeStore.kt',
      ).readAsString();
      final sql = source.split('"""');
      final update = source
          .split('db.execSQL("UPDATE study_sessions')
          .last
          .split('"')
          .first;
      final phase = (await db.rawQuery(sql[1])).single;
      expect(phase['id'], session.id);
      Future<void> native(bool exit) async {
        final time = bridge.ms + session.last.utc;
        await db.transaction((tx) async {
          await tx.execute(sql[3], [
            exit ? 0 : 1,
            exit ? null : time + 3000,
            bridge.ms,
            time,
            bridge.ms,
            bridge.ms,
            exit ? time : session.phaseEndUtc,
            session.id,
          ]);
          await tx.execute('UPDATE study_sessions$update', [
            exit ? 'ABANDONED' : 'WARNING',
            exit ? time : null,
            session.id,
          ]);
        });
      }

      bridge.ms = 1200;
      await native(false);
      await expectLater(store.reconcile(session), throwsStateError);
      final warning = (await store.latest())!;
      expect(warning.status, StudyStatus.warning);
      expect(warning.strikes, 1);
      bridge.ms = 5000;
      final resumed = await store.reconcile(warning);
      expect(resumed.status, StudyStatus.running);
      bridge.ms = 9000;
      await native(true);
      await expectLater(store.reconcile(resumed), throwsStateError);
      expect((await store.latest())!.status, StudyStatus.abandoned);
      expect(await db.rawQuery(sql[1]), isEmpty);
      expect(await store.xp(), 0);
      for (final table in [
        'app_limits',
        'daily_usage_logs',
        'unlock_attempts',
      ]) {
        expect(await db.query(table), isEmpty);
      }
    },
  );
  const channel = AndroidFocusInterruptionController.channel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'Android consent precedes picker, no number crosses the channel',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (request) async {
        calls.add(request);
        if (request.method == 'chooseParent') return true;
        if (request.method == 'studyEffects') {
          return {
            'blocking': 'Ready',
            'contact': true,
            'enabled': true,
            'repeat': false,
          };
        }
        return null;
      });
      final driver = AndroidFocusInterruptionController();
      expect(await driver.pick(consent: false), isFalse);
      expect(calls, isEmpty);
      expect(await driver.pick(consent: true), isTrue);
      final state = await driver.reconcile(
        enabled: true,
        repeat: false,
        invalidate: true,
      );
      expect(state.contact, isTrue);
      expect(state.repeat, isFalse);
      expect(calls.last.arguments, {
        'enabled': true,
        'repeat': false,
        'clear': false,
        'invalidate': true,
      });
      await driver.dial();
      expect(calls.last.method, 'dialParent');
      expect(calls.last.arguments, isNull);
    },
  );
  test('iOS tokens are opaque, immutable and capped', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final token = IOSAppToken(bytes);
    bytes[0] = 4;
    expect(token.data.first, 1);
    final ios = IOSFocusInterruptionController();
    expect(
      () => ios.schedule('abc', List.filled(6, token), 123),
      throwsArgumentError,
    );
    expect((await ios.reconcile()).dnd, contains('Manual'));
  });
  testWidgets('iOS setup explains limits without a system Focus switch', (
    t,
  ) async {
    await t.pumpWidget(const MaterialApp(home: IOSStudyGuide()));
    expect(find.textContaining('cannot toggle system Focus'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
  });
  testWidgets('notification return opens focus with manual priority setup', (
    t,
  ) async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'consumeStudyRoute' ? 'focus' : null,
    );
    await load(t, Fixture(registered: true));
    expect(find.text('Focus Mode'), findsOneWidget);
    expect(find.textContaining('Study Blocking'), findsOneWidget);
    expect(find.textContaining('Timer only'), findsNothing);
    await t.tap(find.text('Priority Conversations Setup'));
    await t.pumpAndSettle();
    expect(find.textContaining('MANUAL SETUP / TESTED BY YOU'), findsOneWidget);
    expect(find.textContaining('cannot inspect senders'), findsOneWidget);
  });
  testWidgets(
    'emergency notification never ends a session without confirmation',
    (t) async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'consumeStudyRoute' ? 'exit' : null,
      );
      await load(t, Fixture(registered: true));
      expect(find.text('No active session'), findsOneWidget);
      await t.tap(find.text('Return to Study'));
      await t.pumpAndSettle();
      expect(find.text('Focus Mode'), findsOneWidget);
    },
  );
  test('allowlisted app with a daily lock is flagged before start', () async {
    final data = await (Fixture(
      registered: true,
    )..gate = 'EXHAUSTED').overview();
    expect(studyConflicts(data, {'example.app'}), ['Reader']);
    expect(studyConflicts(data, {'other.app'}), isEmpty);
  });
}
