import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/shared/widgets/hold_action.dart';

void main() {
  for (final reduced in [true, false]) {
    testWidgets('visual-only press, reduced=$reduced', (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.light),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Scaffold(
              body: Center(
                child: AppButton(
                  onPressed: () {},
                  child: const Text('Begin focus'),
                ),
              ),
            ),
          ),
        ),
      );
      final button = find.byType(AppButton);
      final original = t.getSize(button);
      final gesture = await t.startGesture(t.getCenter(button));
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 100));
      final transform = t
          .widgetList<Transform>(
            find.descendant(of: button, matching: find.byType(Transform)),
          )
          .firstWhere((x) => !x.transformHitTests);
      expect(transform.transform.entry(0, 0), closeTo(reduced ? 1 : .98, .001));
      expect(t.getSize(button), original);
      await gesture.up();
      await t.pumpAndSettle();
    });
  }
  testWidgets(
    'hold requires full three seconds even with reduced motion, drag cancels',
    (t) async {
      var calls = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.dark),
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(body: HoldAction('Exit', () => calls++)),
          ),
        ),
      );
      final origin = t.getCenter(find.text('Hold for 3 seconds'));
      final first = await t.startGesture(origin);
      await first.moveBy(const Offset(19, 0));
      await t.pump(const Duration(seconds: 3));
      await first.up();
      expect(calls, 0);
      final next = await t.startGesture(origin);
      await t.pump(const Duration(milliseconds: 2999));
      expect(calls, 0);
      await t.pump(const Duration(milliseconds: 1));
      expect(calls, 1);
      await next.up();
      expect(find.text('Confirm with taps instead'), findsOneWidget);
    },
  );
}
