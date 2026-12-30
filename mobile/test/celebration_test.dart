import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'wellbeing_repository_test.dart' show fixture;
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/features/wellbeing/achievements.dart';
import 'reward_engine_test.dart' show seedRun;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  testWidgets(
    'gallery shows both ladders, locked and earned at compact width',
    (t) async {
      t.view.physicalSize = const Size(320, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: Gallery(
              Progress(
                awards: [
                  Award('user', 'CONSISTENCY', 3, 5, '2027-01-01', true),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('5 Wellbeing XP'), findsOneWidget);
      expect(find.text('Locked'), findsNWidgets(13));
      expect(find.text('Digital Legend'), findsNWidgets(2));
      expect(t.takeException(), isNull);
    },
  );

  test('active Study and overlay leave pending reward untouched', () async {
    final db = await fixture();
    final a = (await seedRun(db, 3)).awards.first;
    await db.insert('study_sessions', {
      'id': 'running',
      'user_id': a.user,
      'status': 'RUNNING',
      'subject_tag': 'Math',
      'preset': 'study',
      'mode_id': 'ice',
      'seed': 1,
      'focus_minutes': 5,
      'cycles': 1,
      'break_minutes': 0,
      'recall_count': 0,
      'started_at_utc_ms': 1,
      'timing_integrity': 'MONOTONIC',
    });
    expect(await readyToCelebrate(db, a, () async => true), isFalse);
    await db.update('study_sessions', {'status': 'WARNING'});
    expect(await readyToCelebrate(db, a, () async => true), isFalse);
    await db.delete('study_sessions');
    expect(await readyToCelebrate(db, a, () async => false), isFalse);
    expect(await readyToCelebrate(db, a, () async => true), isTrue);
    expect((await readAwards(db, a.user)).every((r) => r.pending), isTrue);
  });
  for (final reduced in [true, false]) {
    testWidgets('premium celebration reduced motion=$reduced', (t) async {
      const a = Award('user', 'DISCIPLINE', 365, 730, '2026-12-30', true);
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showDialog<bool>(
                context: ctx,
                builder: (_) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(disableAnimations: reduced),
                  child: const Celebration(a),
                ),
              ),
              child: const Text('Show'),
            ),
          ),
        ),
      );
      await t.tap(find.text('Show'));
      await t.pumpAndSettle();
      expect(find.text('Digital Legend'), findsOneWidget);
      expect(find.text('+730 Wellbeing XP'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(Celebration),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        reduced ? findsNothing : findsOneWidget,
      );
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.byType(Celebration), findsNothing);
    });
  }
}
