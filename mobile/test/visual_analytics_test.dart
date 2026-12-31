import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/visual_analytics.dart';
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';
import 'package:focusguard/shared/widgets/ui.dart';

const apps = [
  AppUse('App 7', 20, 1, 1, 20),
  AppUse('App 4', 80, 1, 1, 80),
  AppUse('App 2', 200, 1, 1, 200),
  AppUse('App 1', 500, 1, 1, 500),
  AppUse('App 3', 100, 1, 1, 100),
  AppUse('App 6', 40, 1, 1, 40),
  AppUse('App 5', 60, 1, 1, 60),
];

Widget host({
  double width = 360,
  double scale = 1.8,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  List<AppUse> values = apps,
  ScrollController? controller,
  double topSpace = 0,
}) {
  final total = values.fold<int>(0, (sum, app) => sum + app.ms);
  return MaterialApp(
    theme: theme(brightness),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 420),
        textScaler: TextScaler.linear(scale),
        disableAnimations: disableAnimations,
      ),
      child: Scaffold(
        body: SingleChildScrollView(
          controller: controller,
          child: Column(
            children: [
              SizedBox(height: topSpace),
              SizedBox(width: width, child: AppBreakdown(values, total)),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'Normal text keeps leading share inline and all five rows compact',
    (t) async {
      await t.pumpWidget(
        host(width: 320, scale: 1, values: apps.take(6).toList()),
      );
      await t.pumpAndSettle();
      expect(find.text('Show 1 more app'), findsOneWidget);
      expect(
        t.getCenter(find.text('App 1')).dy,
        closeTo(t.getCenter(find.text('53.2%')).dy, 1),
      );
      expect(t.getBottomLeft(find.text('Show 1 more app')).dy, lessThan(540));
    },
  );

  for (final width in [320.0, 360.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('breakdown fits $width dp in $brightness at enlarged text', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(host(width: width, brightness: brightness));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('app-breakdown-highlight-App 1')),
          findsOneWidget,
        );
        expect(find.text('50.0%'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('highlights largest shares with ms-based badge and bar', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    for (final label in ['App 1', 'App 2', 'App 3']) {
      expect(
        find.byKey(ValueKey('app-breakdown-highlight-$label')),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const ValueKey('app-breakdown-highlight-App 4')),
      findsNothing,
    );
    expect(find.text('50.0%'), findsOneWidget);
    expect(find.text('20.0%'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('app-breakdown-progress-App 1')),
          )
          .value,
      .5,
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('app-breakdown-progress-App 1')),
          )
          .minHeight,
      6,
    );
  });

  testWidgets('keeps remaining apps behind one dynamic toggle', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(find.text('Show 2 more apps'), findsOneWidget);
    expect(find.text('App 6'), findsNothing);
    expect(find.byType(Scrollable), findsOneWidget);

    await tester.ensureVisible(find.text('Show 2 more apps'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show 2 more apps'));
    await tester.pumpAndSettle();
    expect(find.text('App 6'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);

    await tester.ensureVisible(find.text('Show less'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show less'));
    await tester.pumpAndSettle();
    expect(find.text('App 6'), findsNothing);
    expect(find.text('Show 2 more apps'), findsOneWidget);
    expect(find.byType(Scrollable), findsOneWidget);
  });

  testWidgets('hides the toggle for five or fewer apps', (tester) async {
    for (final count in [4, 5]) {
      await tester.pumpWidget(host(values: apps.take(count).toList()));
      await tester.pumpAndSettle();
      expect(find.textContaining('more apps'), findsNothing);
      expect(find.text('Show less'), findsNothing);
      expect(find.byType(AppButton), findsNothing);
    }
  });

  testWidgets('collapse leaves the toggle visible at the current scroll area', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(controller: controller, topSpace: 440));

    await tester.ensureVisible(find.text('Show 2 more apps'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show 2 more apps'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show less'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show less'));
    await tester.pumpAndSettle();

    expect(find.text('App 6'), findsNothing);
    expect(find.text('Show 2 more apps'), findsOneWidget);
    expect(controller.offset, greaterThan(0));
  });

  testWidgets('animations honor reduced motion', (tester) async {
    await tester.pumpWidget(host(disableAnimations: true));

    expect(
      tester.widget<AnimatedSize>(find.byType(AnimatedSize)).duration,
      Duration.zero,
    );
    expect(
      tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).duration,
      Duration.zero,
    );
  });
}
