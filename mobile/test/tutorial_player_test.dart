import 'package:flutter/services.dart' show MethodChannel;
import 'dart:ui' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/features/permissions/permissions.dart';
import 'package:focusguard/features/permissions/tutorials/tutorial_catalog.dart';
import 'package:focusguard/features/permissions/tutorials/tutorial_sheet.dart';
import 'package:focusguard/features/permissions/tutorials/oem_steps.dart';
import 'package:focusguard/features/permissions/tutorials/tutorial_player.dart';
import 'app_test.dart' show Fixture;

class Recorder extends Fixture {
  final opened = <String>[];
  @override
  Future<void> openSetting(String step) async {
    opened.add(step);
  }
}

void main() {
  test('OEM aliases map to the right menus', () {
    expect(Oem.identify('iQOO'), Oem.vivo);
    expect(Oem.identify('POCO'), Oem.xiaomi);
    expect(Oem.identify('realme'), Oem.oppo);
    expect(Oem.identify('Google'), Oem.stock);
  });
  for (final width in [320.0, 360.0]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'all nine guides, static frames and TalkBack at $width $brightness',
        (t) async {
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = Size(width, 800);
          addTearDown(t.view.resetDevicePixelRatio);
          addTearDown(t.view.resetPhysicalSize);

          expect(Guide.values, hasLength(9));
          for (final g in Guide.values) {
            await t.pumpWidget(
              MaterialApp(
                theme: theme(brightness),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 800),
                    disableAnimations: true,
                    textScaler: const TextScaler.linear(1.8),
                  ),
                  child: Scaffold(
                    body: TutorialSheet(g, Oem.stock, key: ValueKey(g)),
                  ),
                ),
              ),
            );
            await t.pump(const Duration(seconds: 7));
            expect(find.text('Step 1 of 4'), findsOneWidget);
            expect(find.byTooltip('Pause'), findsNothing);
            await t.ensureVisible(find.byTooltip('Next step'));
            await t.pump();
            expect(
              t
                  .getSemantics(find.byTooltip('Next step'))
                  .getSemanticsData()
                  .hasAction(SemanticsAction.tap),
              isTrue,
            );
            await t.tap(find.byTooltip('Next step'));
            await t.pump();
            expect(find.text('Step 2 of 4'), findsOneWidget);
            expect(t.takeException(), isNull);
          }
        },
      );
    }
  }
  testWidgets('Pause, Play, Skip, Replay and loop timing', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TutorialPlayer(Oem.stock.steps(Guide.access))),
      ),
    );
    await t.pump();
    await t.tap(find.byTooltip('Pause'));
    await t.pump(const Duration(seconds: 6));
    expect(find.text('Step 1 of 4'), findsOneWidget);
    await t.tap(find.byTooltip('Play'));
    await t.pump();
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Step 2 of 4'), findsOneWidget);
    await t.tap(find.text('Skip'));
    await t.pump();
    expect(find.text('Step 4 of 4'), findsOneWidget);
    await t.tap(find.byTooltip('Replay'));
    await t.pump();
    expect(find.text('Step 1 of 4'), findsOneWidget);
    await t.pump(const Duration(seconds: 16));
    expect(find.text('Step 1 of 4'), findsOneWidget);
  });
  testWidgets('switching OEM changes the demo and written fallback', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: TutorialSheet(Guide.access, Oem.stock)),
      ),
    );
    await t.tap(find.text('Samsung'));
    await t.pump();
    expect(find.textContaining('Installed apps'), findsOneWidget);
    await t.tap(find.byTooltip('Pause'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Written steps'));
    await t.tap(find.text('Written steps'));
    await t.pumpAndSettle();
    expect(find.text('Installed apps'), findsOneWidget);
  });
  testWidgets('granted steps stay closed, guide cannot bypass consent', (
    t,
  ) async {
    const channel = MethodChannel('com.focusguard.app/native.v1');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => 'vivo',
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final recorder = Recorder();
    await t.pumpWidget(
      ProviderScope(
        overrides: [api.overrideWithValue(recorder)],
        child: const MaterialApp(home: Permissions()),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(TutorialSheet), findsNothing);
    expect(find.text('Done'), findsNWidgets(3));
    expect(find.text('Watch guide'), findsOneWidget);
    for (final agree in [false, true]) {
      await t.tap(find.text('Accessibility service'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(TutorialSheet), findsOneWidget);
      final footer = find.descendant(
        of: find.byType(TutorialSheet),
        matching: find.text('Open Settings'),
      );
      await t.ensureVisible(footer);
      await t.pump();
      await t.tap(footer);
      await t.pumpAndSettle();
      expect(find.textContaining('passwords'), findsOneWidget);
      expect(recorder.opened, isEmpty);
      await t.tap(find.text(agree ? 'Agree and continue' : 'Not now'));
      await t.pumpAndSettle();
      expect(recorder.opened, agree ? ['access'] : isEmpty);
    }
  });
}
