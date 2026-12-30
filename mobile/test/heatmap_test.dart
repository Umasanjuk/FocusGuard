import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/features/wellbeing/progress_view.dart';

void main() {
  for (final width in [320.0, 360.0]) {
    testWidgets('calendar details and accessible switch at $width', (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: Heatmap(Progress())),
          ),
        ),
      );
      await t.tap(find.text('Discipline'));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.today));
      await t.pumpAndSettle();
      expect(find.textContaining('Today · In progress'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
