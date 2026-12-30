import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';
import 'package:focusguard/features/wellbeing/charts.dart';
import 'package:focusguard/shared/widgets/ui.dart';

void main() {
  test('Other Apps retains exact milliseconds', () {
    final r = Report(
      apps: [for (int i = 7; i > 0; i--) AppUse('App $i', i * 101, 1, 1, 101)],
      hours: const [],
      trend: const [],
      partial: false,
    );
    expect(r.distribution.length, 6);
    expect(r.distribution.last.ms, 303);
    expect(r.total, 2828);
  });
  testWidgets('accessible plot distinguishes empty coverage and zero', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ActivityPlot([null, 0, 61000], line: true)),
      ),
    );
    expect(
      find.bySemanticsLabel(RegExp('Day 1: unavailable.*Day 2: 0 min')),
      findsOneWidget,
    );
    semantics.dispose();
  });
}
