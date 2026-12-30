// ignore: deprecated_member_use
import 'package:flutter/material.dart';

abstract final class AppDimensions {
  static const double xxs = 4,
      xs = 8,
      sm = 12,
      md = 16,
      lg = 20,
      xl = 24,
      xxl = 32,
      hero = 40;
  static const double cell = 10,
      icon = 14,
      control = 16,
      compactCard = 18,
      card = 22,
      sheet = 28;
  static const double target = 48, button = 54;
  static double gutter(double width) => width <= 320
      ? md
      : width <= 360
      ? lg
      : xl;
  static double height(BuildContext context, bool compact) =>
      compact || MediaQuery.sizeOf(context).width <= 320 ? target : button;
}
