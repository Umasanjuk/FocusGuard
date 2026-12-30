import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';

void main() {
  testWidgets('icon targets and tab names remain accessible', (t) async {
    final semantics = t.ensureSemantics();
    try {
      int selected = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.dark),
          home: Scaffold(
            body: AppIconButton(
              tooltip: 'Edit budget',
              onPressed: () {},
              icon: const Icon(Icons.edit),
            ),
            bottomNavigationBar: AppNavigationBar(
              index: 0,
              onSelect: (i) => selected = i,
            ),
          ),
        ),
      );
      final size = t.getSize(find.byTooltip('Edit budget'));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      for (final label in ['Today', 'Focus', 'Limits', 'Insights', 'Profile']) {
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      await t.tap(find.text('Insights'));
      expect(selected, 3);
    } finally {
      semantics.dispose();
    }
  });
  testWidgets('loading retains spoken label and has no tap action', (t) async {
    final semantics = t.ensureSemantics();
    try {
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.light),
          home: Scaffold(
            body: AppButton(
              status: AppButtonStatus.loading,
              onPressed: () {},
              child: const Text('Upload'),
            ),
          ),
        ),
      );
      expect(find.bySemanticsLabel(RegExp('Upload')), findsOneWidget);
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    } finally {
      semantics.dispose();
    }
  });
}
