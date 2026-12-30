import 'dart:async';
import 'package:flutter/services.dart';

abstract final class AppHaptics {
  static void confirm() => unawaited(HapticFeedback.lightImpact());
  static void complete() => unawaited(HapticFeedback.mediumImpact());
  static void select() => unawaited(HapticFeedback.selectionClick());
}
