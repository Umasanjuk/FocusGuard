// ignore: deprecated_member_use
import 'package:flutter/material.dart';

@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors(this.darkness);
  final double darkness;
  static AppColors of(BuildContext context) =>
      Theme.of(context).extension<AppColors>() ??
      AppColors(Theme.of(context).brightness == Brightness.dark ? 1 : 0);
  Color _tone(int light, int dark) =>
      Color.lerp(Color(light), Color(dark), darkness)!;
  Color get background => _tone(0xffF8FAFC, 0xff0B1120);
  Color get surface => _tone(0xffFFFFFF, 0xff111B30);
  Color get raised => _tone(0xffF1F5F9, 0xff19253B);
  Color get highest => _tone(0xffE2E8F0, 0xff29354B);
  Color get primary => _tone(0xff4F46E5, 0xff818CF8);
  Color get onPrimary => _tone(0xffFFFFFF, 0xff0B1120);
  Color get primaryPressed => _tone(0xff4338CA, 0xff99A5FF);
  Color get secondaryContainer => _tone(0xffE0E7FF, 0xff252F55);
  Color get onSecondaryContainer => _tone(0xff3730A3, 0xffE0E7FF);
  Color get secondaryPressed => _tone(0xffCBD5FF, 0xff323F6B);
  Color get textPrimary => _tone(0xff0F172A, 0xffF1F5F9);
  Color get textSecondary => _tone(0xff52627A, 0xffB6C4D8);
  Color get muted => _tone(0xff64748B, 0xff94A3B8);
  Color get focusRing => _tone(0xff4F46E5, 0xffA5B4FC);
  Color get accentIcon => _tone(0xff0D9488, 0xff5EEAD4);
  Color get accentStrong => _tone(0xff0F766E, 0xff2DD4BF);
  Color get onAccent => _tone(0xffFFFFFF, 0xff0B1120);
  Color get success => _tone(0xff15803D, 0xff86EFAC);
  Color get onSuccess => _tone(0xffFFFFFF, 0xff0B1120);
  Color get successPressed => _tone(0xff166534, 0xff60DC96);
  Color get warning => _tone(0xffB45309, 0xffFBBF24);
  Color get error => _tone(0xffDC2626, 0xffFCA5A5);
  Color get errorStrong => _tone(0xffB91C1C, 0xffFECACA);
  Color get destructive => _tone(0xffFEE2E2, 0xff451E2A);
  Color get onDestructive => _tone(0xff991B1B, 0xffFECACA);
  Color get destructivePressed => _tone(0xffFED1D1, 0xff582636);
  Color get onDisabled => _tone(0xff475569, 0xffB6C4D8);
  Color get rose => _tone(0xffBE4560, 0xffFDA4AF);
  Color get sky => _tone(0xff0369A1, 0xff7DD3FC);
  Color get other => _tone(0xff475569, 0xff94A3B8);

  List<Color> get series => [primary, accentStrong, warning, rose, sky, other];
  static const sageMedal = Color(0xff97bca7),
      goldMedal = Color(0xffd7b56e),
      legend = Color(0xfffff2cb),
      medalEdge = Color(0xffffe8ac),
      medalInk = Color(0xff24332c);
  @override
  AppColors copyWith({double? darkness}) =>
      AppColors(darkness ?? this.darkness);
  @override
  AppColors lerp(AppColors? other, double t) => other == null
      ? this
      : AppColors(darkness + (other.darkness - darkness) * t);
}
