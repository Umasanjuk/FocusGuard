// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

import '../../core/theme/app_motion.dart';

class AppChip extends StatelessWidget {
  const AppChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.showCheckmark = true,
    this.multiple = false,
  }) : onPressed = null;
  const AppChip.action({
    super.key,
    required this.label,
    required this.onPressed,
  }) : selected = false,
       onSelected = null,
       showCheckmark = false,
       multiple = false;
  final Widget label;
  final bool selected, showCheckmark, multiple;
  final ValueChanged<bool>? onSelected;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final speed = AppMotion.duration(context, AppMotion.selection);
    final animation = ChipAnimationStyle(
      selectAnimation: AnimationStyle(duration: speed, reverseDuration: speed),
      enableAnimation: AnimationStyle(duration: speed, reverseDuration: speed),
    );
    final edge = BorderSide(
      color: selected ? c.focusRing : c.muted,
      width: selected ? 1.5 : 1,
    );
    if (onPressed != null) {
      return ActionChip(
        label: label,
        onPressed: onPressed,
        side: edge,
        chipAnimationStyle: animation,
      );
    }
    if (multiple) {
      return FilterChip(
        label: label,
        selected: selected,
        onSelected: onSelected,
        side: edge,
        selectedColor: c.secondaryContainer,
        checkmarkColor: c.onSecondaryContainer,
        labelStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
          fontSize: 14,
          color: selected ? c.onSecondaryContainer : c.textPrimary,
        ),
        chipAnimationStyle: animation,
      );
    }
    return ChoiceChip(
      label: label,
      selected: selected,
      onSelected: onSelected,
      showCheckmark: showCheckmark,
      labelStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
        fontSize: 14,
        color: selected ? c.onSecondaryContainer : c.textPrimary,
      ),
      side: edge,
      chipAnimationStyle: animation,
    );
  }
}
