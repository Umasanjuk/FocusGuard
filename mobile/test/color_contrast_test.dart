import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';

void main() {
  for (final b in Brightness.values) {
    test('AA contrast for $b controls, charts and labels', () {
      final c = theme(b).extension<AppColors>()!;
      void check(Color a, Color b, [double min = 4.5]) {
        final l = [a.computeLuminance(), b.computeLuminance()]..sort();
        expect(
          (l.last + .05) / (l.first + .05),
          greaterThanOrEqualTo(min),
          reason: '$a on $b',
        );
      }

      for (final surface in [c.surface, c.background, c.raised]) {
        for (final label in [
          c.textPrimary,
          c.textSecondary,
          c.primary,
          c.accentStrong,
          c.warning,
          c.success,
          c.errorStrong,
        ]) {
          check(label, surface);
        }
        for (final icon in [c.muted, c.focusRing, c.accentIcon, ...c.series]) {
          check(icon, surface, 3);
        }
      }
      for (final (ink, fill) in [
        (c.onPrimary, c.primary),
        (c.onPrimary, c.primaryPressed),
        (c.onSecondaryContainer, c.secondaryContainer),
        (c.onSecondaryContainer, c.secondaryPressed),
        (c.onAccent, c.accentStrong),
        (c.onSuccess, c.success),
        (c.onSuccess, c.successPressed),
        (c.onDestructive, c.destructive),
        (c.onDestructive, c.destructivePressed),
        (c.onDisabled, c.highest),
        (c.error, c.surface),
        (c.muted, c.background),
        (AppColors.medalInk, AppColors.sageMedal),
        (AppColors.medalInk, AppColors.goldMedal),
        (AppColors.medalInk, AppColors.legend),
      ]) {
        check(ink, fill);
      }
    });
  }
}
