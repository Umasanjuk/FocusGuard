import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/permissions/usage_diagnostics.dart';
import 'package:focusguard/features/permissions/tutorials/tutorial_sheet.dart';
import 'package:focusguard/shared/widgets/ui.dart';

void main() {
  const channel = MethodChannel('com.focusguard.app/native.v1');
  for (final brightness in Brightness.values) {
    testWidgets('Monitoring distinguishes coverage and recovery, $brightness', (
      t,
    ) async {
      t.view.physicalSize = const Size(320, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      bool gaps = true;
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'manufacturer') return 'vivo';
        expect(call.method, 'monitoringSummary');
        return {
          'live': 'Accessibility disconnected',
          'liveMs': 0,
          'recoveredMs': 5422505,
          'coverage': 'PARTIAL',
          'coveragePercent': 0.05,
          'guide': gaps,
          'reason': 'Collector checkpoint delayed',
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: theme(brightness),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 800),
                disableAnimations: true,
                textScaler: TextScaler.linear(1.6),
              ),
              child: const Scaffold(body: Body([MonitoringSummary()])),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.textContaining('Live monitoring · Accessibility disconnected'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Recovered usage · 1h 30m 22s'),
        findsOneWidget,
      );
      expect(find.textContaining('<0.1% · Partial'), findsOneWidget);
      final guide = find.text('Battery settings guide');
      await t.ensureVisible(guide);
      await t.pumpAndSettle();
      await t.tap(guide);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(TutorialSheet), findsOneWidget);
      Navigator.pop(t.element(find.byType(TutorialSheet)));
      await t.pumpAndSettle();
      gaps = false;
      await t.pump(const Duration(seconds: 21));
      await t.pump();
      expect(guide, findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
