// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'app_colors.dart';

abstract final class AppTypography {
  static const figures = [FontFeature.tabularFigures()];
  static TextTheme build(TextTheme base, AppColors c) {
    TextStyle style(
      double size,
      double height,
      FontWeight weight, {
      bool serif = false,
      bool secondary = false,
    }) => TextStyle(
      fontFamily: serif ? 'serif' : null,
      fontSize: size,
      height: height,
      fontWeight: weight,
      fontFeatures: figures,
      color: secondary ? c.textSecondary : c.textPrimary,
    );
    return base.copyWith(
      displaySmall: style(44, 1.1, FontWeight.w600),
      headlineLarge: style(32, 1.16, FontWeight.w600, serif: true),
      headlineMedium: style(28, 1.2, FontWeight.w600, serif: true),
      headlineSmall: style(26, 1.15, FontWeight.w700),
      titleLarge: style(22, 1.25, FontWeight.w600, serif: true),
      titleMedium: style(18, 1.3, FontWeight.w600),
      bodyLarge: style(16, 1.5, FontWeight.w400),
      bodyMedium: style(16, 1.5, FontWeight.w400),
      bodySmall: style(14, 1.45, FontWeight.w400, secondary: true),
      labelLarge: style(16, 1.25, FontWeight.w600),
      labelMedium: style(12, 1.25, FontWeight.w600),
      labelSmall: style(12, 1.25, FontWeight.w500),
    );
  }
}
