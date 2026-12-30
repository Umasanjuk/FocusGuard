import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';

void main() {
  testWidgets(
    'primary height, compact height, stable loading footprint and disabled taps',
    (t) async {
      var taps = 0;
      Future<void> pump(
        AppButtonStatus status, {
        bool enabled = true,
        bool compact = false,
      }) async {
        await t.pumpWidget(
          MaterialApp(
            theme: theme(Brightness.light),
            home: Scaffold(
              body: Center(
                child: AppButton(
                  status: status,
                  compact: compact,
                  onPressed: enabled ? () => taps++ : null,
                  icon: const Icon(Icons.sync),
                  child: const Text('Sync Now'),
                ),
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 200));
      }

      final button = find.byType(FilledButton);
      await pump(AppButtonStatus.idle);
      final size = t.getSize(button);
      expect(size.height, 54);
      await t.tap(button);
      await pump(AppButtonStatus.loading);
      expect(t.getSize(button), size);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await t.tap(button);
      await pump(AppButtonStatus.idle, enabled: false, compact: true);
      expect(t.getSize(button).height, 48);
      await t.tap(button);
      expect(taps, 1);
      final style = t.widget<FilledButton>(button).style!;
      expect(style.elevation!.resolve({WidgetState.disabled}), 0);
      expect(
        style.backgroundColor!.resolve({WidgetState.disabled}),
        const AppColors(0).highest,
      );
    },
  );
  testWidgets('all variants provide a live enabled callback', (t) async {
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: theme(Brightness.dark),
        home: Scaffold(
          body: Column(
            children: [
              for (final v in AppButtonVariant.values)
                AppButton(
                  variant: v,
                  onPressed: () => taps++,
                  child: Text(v.name),
                ),
            ],
          ),
        ),
      ),
    );
    for (final v in AppButtonVariant.values) {
      await t.tap(find.text(v.name));
      await t.pumpAndSettle();
    }
    expect(taps, 6);
  });

  testWidgets(
    'disabled action never scales, emits feedback or invokes callback',
    (t) async {
      final calls = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.dark),
          home: const Scaffold(
            body: AppButton(onPressed: null, child: Text('Disabled')),
          ),
        ),
      );
      calls.clear();
      final gesture = await t.startGesture(t.getCenter(find.text('Disabled')));
      await t.pump(const Duration(milliseconds: 200));
      final scale = t
          .widgetList<Transform>(
            find.descendant(
              of: find.byType(AppButton),
              matching: find.byType(Transform),
            ),
          )
          .firstWhere((x) => !x.transformHitTests);
      expect(scale.transform.entry(0, 0), 1);
      await gesture.up();
      await t.pumpAndSettle();
      expect(calls, isNot(contains('HapticFeedback.vibrate')));
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    },
  );
}
