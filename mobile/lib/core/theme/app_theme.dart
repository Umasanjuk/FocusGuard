// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'app_colors.dart';
import 'app_dimensions.dart';
import 'app_typography.dart';

ThemeData theme(Brightness brightness) {
  final c = AppColors(brightness == Brightness.dark ? 1 : 0);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: c.primary,
        brightness: brightness,
      ).copyWith(
        primary: c.primary,
        onPrimary: c.onPrimary,
        primaryContainer: c.secondaryContainer,
        onPrimaryContainer: c.onSecondaryContainer,
        secondary: c.primary,
        onSecondary: c.onPrimary,
        secondaryContainer: c.secondaryContainer,
        onSecondaryContainer: c.onSecondaryContainer,
        tertiary: c.accentStrong,
        onTertiary: c.onAccent,
        surface: c.background,
        surfaceContainerLowest: c.background,
        surfaceContainerLow: c.surface,
        surfaceContainer: c.surface,
        surfaceContainerHigh: c.raised,
        surfaceContainerHighest: c.highest,
        surfaceTint: Colors.transparent,
        onSurface: c.textPrimary,
        onSurfaceVariant: c.textSecondary,
        outline: c.muted,
        outlineVariant: c.highest,
        error: c.error,
        onError: c.onPrimary,
        errorContainer: c.destructive,
        onErrorContainer: c.onDestructive,
        inverseSurface: c.textPrimary,
        onInverseSurface: c.background,
        inversePrimary: brightness == Brightness.dark
            ? const Color(0xff3730a3)
            : const Color(0xffa5b4fc),
      );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.background,
    extensions: [c],
  );
  final text = AppTypography.build(base.textTheme, c);
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppDimensions.control),
        borderSide: BorderSide(color: color, width: width),
      );
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppDimensions.control),
  );
  final style = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    shape: WidgetStatePropertyAll(shape),
  );
  final choice = WidgetStateProperty.resolveWith<Color>(
    (s) => s.contains(WidgetState.disabled)
        ? c.highest
        : s.contains(WidgetState.selected)
        ? c.primary
        : c.surface,
  );
  return base.copyWith(
    textTheme: text,
    disabledColor: c.onDisabled,
    appBarTheme: AppBarTheme(
      backgroundColor: c.background,
      foregroundColor: c.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: style.copyWith(
        minimumSize: const WidgetStatePropertyAll(Size(48, 54)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(style: style),
    textButtonTheme: TextButtonThemeData(style: style),
    iconButtonTheme: IconButtonThemeData(style: style),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface,
      border: border(c.muted),
      enabledBorder: border(c.muted),
      focusedBorder: border(c.focusRing, 2),
      errorBorder: border(c.error),
      focusedErrorBorder: border(c.error, 2),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      modalBackgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppDimensions.sheet),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimensions.sheet),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.textPrimary,
      contentTextStyle: text.bodyMedium!.copyWith(color: c.background),
    ),
    switchTheme: SwitchThemeData(
      trackColor: choice,
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? c.onDisabled
            : s.contains(WidgetState.selected)
            ? c.onPrimary
            : c.muted,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: choice,
      checkColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled) ? c.onDisabled : c.onPrimary,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: style.copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? c.highest
              : s.contains(WidgetState.selected)
              ? c.secondaryContainer
              : c.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? c.onDisabled
              : s.contains(WidgetState.selected)
              ? c.onSecondaryContainer
              : c.textPrimary,
        ),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: c.raised,
      selectedColor: c.secondaryContainer,
      secondarySelectedColor: c.secondaryContainer,
      checkmarkColor: c.onSecondaryContainer,
      labelStyle: text.labelLarge!.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      shape: const StadiumBorder(),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.primary,
      linearTrackColor: c.highest,
      circularTrackColor: c.highest,
    ),
    dividerColor: c.highest,
  );
}
