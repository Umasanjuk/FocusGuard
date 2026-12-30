import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';
import 'package:focusguard/features/wellbeing/overview.dart';
import 'package:focusguard/features/dashboard/home.dart';
import 'app_test.dart' show Fixture;

void main() {
  for (final width in [320.0, 360.0]) {
    for (final dark in [false, true]) {
      testWidgets('$width dp enlarged text dark=$dark reduced motion', (
        t,
      ) async {
        t.view.physicalSize = Size(width, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final fake = Fixture(registered: true);
        final state = await fake.overview();
        final report = Report(
          apps: [
            for (int i = 8; i > 0; i--)
              AppUse('Long application name $i', i * 60000, 1, 1, i * 60000),
          ],
          hours: List.filled(24, 3000),
          trend: const [null, 0, 60000],
          partial: true,
          goal: 90,
        );
        Widget view(Widget child) => ProviderScope(
          overrides: [
            api.overrideWithValue(fake),
            reports.overrideWith(
              (ref, p) async => p == Period.yesterday
                  ? Report(
                      apps: const [],
                      hours: List.filled(24, null),
                      trend: const [null],
                      partial: true,
                    )
                  : report,
            ),
          ],
          child: MaterialApp(
            theme: theme(dark ? Brightness.dark : Brightness.light),
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 800),
                textScaler: const TextScaler.linear(1.6),
                disableAnimations: true,
              ),
              child: Scaffold(body: child),
            ),
          ),
        );
        await t.pumpWidget(view(Dashboard(state, () {})));
        await t.pumpAndSettle();
        expect(find.text("Today's overview"), findsOneWidget);
        expect(find.text('Consistency'), findsOneWidget);
        expect(find.text('Discipline'), findsOneWidget);
        expect(find.text('Streak calendar'), findsOneWidget);
        expect(find.text('Current Streak'), findsOneWidget);
        expect(find.text('Total Days'), findsOneWidget);
        expect(find.byTooltip('Previous month'), findsNothing);
        final expand = find.byTooltip('Show full month');
        await t.ensureVisible(expand);
        await t.pumpAndSettle();
        await t.tap(expand);
        await t.pumpAndSettle();
        expect(find.byTooltip('Previous month'), findsOneWidget);
        expect(
          find.text('Partial tracking — comparison paused'),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(view(Insights(state)));
        await t.pumpAndSettle();
        expect(find.textContaining('Other Apps'), findsOneWidget);
        expect(find.text('Streak calendar'), findsNothing);
        expect(find.text('Achievements'), findsOneWidget);
        for (final label in ['Yesterday', 'Week', 'Month', 'Today']) {
          await t.tap(find.text(label).first);
          await t.pumpAndSettle();
          if (label == 'Yesterday') {
            expect(
              find.textContaining('No screen time recorded'),
              findsOneWidget,
            );
          }
          expect(t.takeException(), isNull);
        }
      });
    }
  }
}
