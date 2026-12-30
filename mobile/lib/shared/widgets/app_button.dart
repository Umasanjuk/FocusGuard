// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimensions.dart';
import '../../core/theme/app_motion.dart';

enum AppButtonVariant {
  primary,
  secondary,
  outlined,
  success,
  destructive,
  text,
}

enum AppButtonStatus { idle, loading, success, error }

class AppButton extends StatefulWidget {
  const AppButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.variant = AppButtonVariant.primary,
    this.status = AppButtonStatus.idle,
    this.compact = false,
    this.selected = false,
    this.focusNode,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final AppButtonVariant variant;
  final AppButtonStatus status;
  final bool compact, selected;
  final FocusNode? focusNode;
  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton>
    with SingleTickerProviderStateMixin {
  final states = WidgetStatesController();
  late final press = AnimationController(vsync: this);
  bool animate = false;
  bool down = false;
  @override
  void initState() {
    super.initState();
    states.addListener(_syncPress);
  }

  void _syncPress() {
    final next = states.value.contains(WidgetState.pressed);
    if (next == down) return;
    down = next;
    if (animate) {
      press.animateTo(
        down ? 1 : 0,
        duration: Duration(
          milliseconds: down ? AppMotion.press : AppMotion.release,
        ),
        curve: AppMotion.settle,
      );
    }
  }

  @override
  void dispose() {
    states.removeListener(_syncPress);
    press.dispose();
    states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final loading = widget.status == AppButtonStatus.loading;
    final disabled = widget.onPressed == null && !loading;
    animate = !disabled && !loading && !MediaQuery.disableAnimationsOf(context);
    final v = switch (widget.status) {
      AppButtonStatus.success => AppButtonVariant.success,
      AppButtonStatus.error => AppButtonVariant.destructive,
      _ => widget.selected ? AppButtonVariant.secondary : widget.variant,
    };
    final primary = v == AppButtonVariant.primary;
    final height = AppDimensions.height(context, widget.compact || !primary);
    final (bg, ink, pressed) = switch (v) {
      AppButtonVariant.primary => (c.primary, c.onPrimary, c.primaryPressed),
      AppButtonVariant.secondary => (
        c.secondaryContainer,
        c.onSecondaryContainer,
        c.secondaryPressed,
      ),
      AppButtonVariant.success => (c.success, c.onSuccess, c.successPressed),
      AppButtonVariant.destructive => (
        c.destructive,
        c.onDestructive,
        c.destructivePressed,
      ),
      _ => (Colors.transparent, c.primary, c.secondaryContainer),
    };
    final lead = switch (widget.status) {
      AppButtonStatus.success => const Icon(Icons.check_circle_outline),
      AppButtonStatus.error => const Icon(Icons.error_outline),
      _ => widget.selected ? const Icon(Icons.check) : widget.icon,
    };
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(48, height)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(
          horizontal: widget.compact || v == AppButtonVariant.text ? 12 : 16,
          vertical: 10,
        ),
      ),
      textStyle: WidgetStatePropertyAll(
        Theme.of(
          context,
        ).textTheme.labelLarge!.copyWith(fontSize: primary ? 16 : 15),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDimensions.control),
        ),
      ),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      animationDuration: AppMotion.duration(context, AppMotion.press),
      shadowColor: WidgetStatePropertyAll(c.primary.withAlpha(45)),
      elevation: WidgetStateProperty.resolveWith(
        (s) =>
            primary && !disabled && !loading && !s.contains(WidgetState.pressed)
            ? 2
            : 0,
      ),
      backgroundColor: WidgetStateProperty.resolveWith(
        (s) => disabled
            ? c.highest
            : s.contains(WidgetState.pressed)
            ? pressed
            : bg,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (s) => disabled
            ? c.onDisabled
            : s.contains(WidgetState.pressed) && bg == Colors.transparent
            ? c.onSecondaryContainer
            : ink,
      ),
      side: WidgetStateProperty.resolveWith((s) {
        if (disabled) return BorderSide.none;
        if (s.contains(WidgetState.focused)) {
          return BorderSide(
            color: primary || v == AppButtonVariant.success ? ink : c.focusRing,
            width: 2,
          );
        }
        if (v == AppButtonVariant.outlined || widget.selected) {
          return BorderSide(color: widget.selected ? c.focusRing : c.muted);
        }
        return BorderSide.none;
      }),
    );
    final label = lead == null
        ? widget.child
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconTheme.merge(data: const IconThemeData(size: 20), child: lead),
              const SizedBox(width: 8),
              Flexible(child: widget.child),
            ],
          );
    final control = FilledButton(
      focusNode: widget.focusNode,
      statesController: states,
      style: style,
      onPressed: loading ? null : widget.onPressed,
      child: DefaultTextStyle.merge(
        textAlign: TextAlign.center,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: loading ? 0 : 1,
              alwaysIncludeSemantics: true,
              child: label,
            ),
            if (loading)
              Positioned.fill(
                child: Center(
                  child: MediaQuery.disableAnimationsOf(context)
                      ? Icon(Icons.hourglass_top, size: 18, color: ink)
                      : SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: ink,
                            backgroundColor: Colors.transparent,
                          ),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
    return Semantics(
      selected: widget.selected ? true : null,
      liveRegion: widget.status != AppButtonStatus.idle,
      value: switch (widget.status) {
        AppButtonStatus.loading => 'Loading',
        AppButtonStatus.success => 'Success',
        AppButtonStatus.error => 'Error',
        _ => null,
      },
      child: AnimatedBuilder(
        animation: press,
        child: control,
        builder: (_, child) => Transform.scale(
          scale: animate ? 1 - .02 * press.value : 1,
          transformHitTests: false,
          child: child,
        ),
      ),
    );
  }
}
