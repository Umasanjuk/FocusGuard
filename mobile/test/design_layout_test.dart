import 'package:focusguard/features/study_mode/focus_page.dart';
import 'package:focusguard/features/study_mode/study_controller.dart';
import 'package:focusguard/features/study_mode/focus_interruption_controller.dart';
import 'package:focusguard/features/study_mode/study_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/features/wellbeing/charts.dart';

void main() {
  for (final width in [320.0, 360.0]) {
    for (final b in Brightness.values) {
      testWidgets('Active scene and accessible exit at $width $b', (t) async {
        t.view.physicalSize = Size(width, 680);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final ctrl = StudyController(null, AndroidFocusInterruptionController())
          ..display = StudySession(
            'session',
            StudyPlan(
              subject: 'Math',
              preset: 'Pomodoro',
              scene: 'Ice Melt',
              minutes: 25,
              seed: 1,
              cycles: 2,
              breakMinutes: 5,
            ),
            const StudyClock(1, 1, 1),
            status: StudyStatus.running,
          );
        addTearDown(ctrl.dispose);
        await t.pumpWidget(
          ProviderScope(
            overrides: [focusController.overrideWithValue(ctrl)],
            child: MaterialApp(
              theme: theme(b),
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 680),
                  textScaler: const TextScaler.linear(1.8),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: const FocusPage(),
                  bottomNavigationBar: AppNavigationBar(
                    index: 1,
                    onSelect: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pump();
        expect(find.text('25:00'), findsOneWidget);
        expect(
          find.text('Confirm with taps instead').hitTestable(),
          findsOneWidget,
        );
        expect(find.text('Emergency Exit').hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
      });
      testWidgets('wrapped controls and chart at $width $b 180%', (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.pumpWidget(
          MaterialApp(
            theme: theme(b),
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 900),
                textScaler: const TextScaler.linear(1.8),
              ),
              child: Scaffold(
                bottomNavigationBar: AppNavigationBar(
                  index: 0,
                  onSelect: (_) {},
                ),
                body: Body([
                  Sheet([
                    const UsageRing(
                      [.5, .25, .25],
                      '12 h 55 min',
                      'Daily use',
                      diameter: 132,
                    ),
                    AppButton(
                      onPressed: () {},
                      icon: const Icon(Icons.upload_file),
                      child: const Text('Upload study notes'),
                    ),
                    AppButton(
                      variant: AppButtonVariant.secondary,
                      onPressed: () {},
                      child: const Text('Priority Conversations Setup'),
                    ),
                    AppToggle(
                      title: const Text('Allow repeat callers'),
                      value: true,
                      onChanged: (_) {},
                    ),
                    Wrap(
                      children: [
                        AppChip(
                          label: const Text('Discipline'),
                          selected: true,
                          onSelected: (_) {},
                        ),
                      ],
                    ),
                  ]),
                ]),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('12 h 55 min'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(t.takeException(), isNull);
      });
    }
  }
}
