// ignore: deprecated_member_use
import 'package:flutter/material.dart';

abstract final class AppMotion {
  static const press = 90,
      release = 150,
      selection = 160,
      navigation = 180,
      page = 240,
      modal = 260,
      reveal = 450,
      mark = 750;
  static const settle = Curves.easeOutCubic;
  static Duration duration(BuildContext context, int ms) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : Duration(milliseconds: ms);
}
