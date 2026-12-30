import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/wellbeing/progress_view.dart';
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';

void main() {
  test('partial coverage suppresses directional feedback', () {
    String message(bool partial, int diff) => motivation(
      Report(
        apps: const [],
        hours: const [],
        trend: const [],
        partial: partial,
        difference: diff,
      ),
    );
    expect(message(true, 10000), contains('paused'));
    expect(message(false, 10000), contains('back'));
    expect(message(false, -10000), contains('busier'));
  });
}
