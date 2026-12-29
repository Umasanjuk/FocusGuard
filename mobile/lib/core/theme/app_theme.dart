// Keep the Material entry point shared with Flutter 3.38 devices and CI.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const pine = Color(0xff162d2d),
    gold = Color(0xffebce94),
    ivory = Color(0xfff9f7ef);
const leaf = Color(0xff2c6754);
ThemeData theme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: leaf, brightness: brightness)
      .copyWith(
        primary: dark ? const Color(0xffacd4bf) : leaf,
        onPrimary: dark ? pine : Colors.white,
        surface: dark ? const Color(0xff121D20) : ivory,
        surfaceContainerLow: dark ? const Color(0xff1c2a2d) : Colors.white,
        outlineVariant: dark
            ? const Color(0xff344941)
            : const Color(0xffdce2db),
      );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
  );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      headlineLarge: base.textTheme.headlineLarge!.copyWith(
        fontFamily: 'serif',
        height: 1.15,
        letterSpacing: -.8,
      ),
      titleLarge: base.textTheme.titleLarge!.copyWith(fontFamily: 'serif'),
      bodyMedium: base.textTheme.bodyMedium!.copyWith(
        fontSize: 16,
        height: 1.45,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 54),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      indicatorColor: scheme.primaryContainer,
      backgroundColor: scheme.surfaceContainerLow,
      elevation: 0,
    ),
  );
}
