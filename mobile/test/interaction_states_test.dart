import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';

void main() {
  testWidgets('focused, selected, success and error are distinguishable', (
    t,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    Future<void> render(AppButtonStatus status) async {
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.light),
          home: Scaffold(
            body: AppButton(
              selected: true,
              status: status,
              focusNode: node,
              onPressed: () {},
              child: const Text('Review'),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await render(AppButtonStatus.idle);
    node.requestFocus();
    await t.pumpAndSettle();
    expect(node.hasFocus, isTrue);
    final style = t.widget<FilledButton>(find.byType(FilledButton)).style!;
    expect(style.side!.resolve({WidgetState.focused})!.width, 2);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await render(AppButtonStatus.success);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    await render(AppButtonStatus.error);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });
  testWidgets('toggle and chip relay single selection events', (t) async {
    var switches = 0, chips = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: theme(Brightness.dark),
        home: Scaffold(
          body: Column(
            children: [
              AppToggle(
                title: const Text('Reminder'),
                value: false,
                onChanged: (_) => switches++,
              ),
              AppChip(
                label: const Text('Weekly'),
                selected: false,
                onSelected: (_) => chips++,
              ),
            ],
          ),
        ),
      ),
    );
    await t.tap(find.text('Reminder'));
    await t.tap(find.text('Weekly'));
    await t.pumpAndSettle();
    expect([switches, chips], [1, 1]);
  });
}
