import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/features/splash/brand_intro.dart';

void main() {
  Future<void> launch(
    WidgetTester t, {
    bool cold = true,
    bool reduced = false,
  }) async {
    const channel = MethodChannel('com.focusguard.app/native.v1');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'consumeBrandIntro');
      return cold;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: const BrandIntro(child: Scaffold(body: Text('Ready'))),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Ready'), findsOneWidget);
  }

  testWidgets('cold launch reveals for 1600 ms while content mounts', (
    t,
  ) async {
    await launch(t);
    await t.pump(const Duration(milliseconds: 1550));
    expect(find.text('Skip'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    expect(find.text('Skip'), findsNothing);
  });
  testWidgets('Skip dismisses immediately', (t) async {
    await launch(t);
    await t.tap(find.text('Skip'));
    await t.pump();
    expect(find.text('Skip'), findsNothing);
  });
  testWidgets('notification or overlay launch bypasses intro', (t) async {
    await launch(t, cold: false);
    expect(find.text('Skip'), findsNothing);
  });
  testWidgets('reduced motion bypasses intro', (t) async {
    await launch(t, reduced: true);
    expect(find.text('Skip'), findsNothing);
  });
  testWidgets('warm resume does not replay', (t) async {
    await launch(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(find.text('Skip'), findsNothing);
  });
}
