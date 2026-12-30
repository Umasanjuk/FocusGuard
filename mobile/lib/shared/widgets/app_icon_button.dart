// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimensions.dart';
import '../../core/theme/app_motion.dart';

class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.icon,
  });
  final String tooltip;
  final VoidCallback? onPressed;
  final Widget icon;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: icon,
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size.square(AppDimensions.target),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDimensions.icon),
          ),
        ),
        animationDuration: AppMotion.duration(context, AppMotion.press),
        foregroundColor: WidgetStatePropertyAll(
          onPressed == null ? c.onDisabled : c.primary,
        ),
        backgroundColor: WidgetStatePropertyAll(
          onPressed == null ? c.highest : Colors.transparent,
        ),
        side: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused)
              ? BorderSide(color: c.focusRing, width: 2)
              : BorderSide.none,
        ),
      ),
    );
  }
}
