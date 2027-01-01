// Compatible with both the 3.38 and 3.50 SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:async';
import 'app_button.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_dimensions.dart';
import '../../core/theme/app_colors.dart';
export '../../core/theme/app_colors.dart';
export '../../core/theme/app_dimensions.dart';
export '../../core/theme/app_motion.dart';
export '../../core/theme/app_haptics.dart';
export 'app_button.dart';
export 'app_icon_button.dart';
export 'app_toggle.dart';
export 'app_chip.dart';
export 'app_navigation_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/app_database.dart';
import '../../features/lock_engine/models.dart';

// ignore: deprecated_member_use
export 'package:flutter/material.dart';
export 'package:flutter_riverpod/flutter_riverpod.dart';
export 'package:go_router/go_router.dart';
export '../../core/theme/app_theme.dart';
export '../../core/database/app_database.dart';
export '../../features/lock_engine/models.dart';
export '../../core/utils/date_time_utils.dart';

final api = Provider<FocusApi>((ref) => AppDatabase());
final today = FutureProvider<Overview>((ref) async {
  Timer? timer;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final state = await ref.watch(api).overview();
  if (!disposed && state.budgets.isNotEmpty) {
    final now = DateTime.now();
    var delay = 60000 - now.second * 1000 - now.millisecond;
    for (final b in state.budgets) {
      if (b.waitMs > 0 && b.waitMs < delay) delay = b.waitMs;
    }
    timer = Timer(Duration(milliseconds: delay + 50), ref.invalidateSelf);
  }
  return state;
});
final installed = FutureProvider.autoDispose<List<Choice>>(
  (ref) => ref.watch(api).apps(),
);

Future<bool> commit(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function(FocusApi) task,
) async {
  try {
    await task(ref.read(api));
    if (context.mounted) ref.invalidate(today);
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not complete that action. Check your settings and try again.',
          ),
        ),
      );
    }
    return false;
  }
}

class Sheet extends StatelessWidget {
  const Sheet(this.children, {super.key, this.padding = 20});
  final List<Widget> children;
  final double padding;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppDimensions.card),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class Heading extends StatelessWidget {
  const Heading(this.small, this.title, {super.key});
  final String small, title;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          small.toUpperCase(),
          style: t.textTheme.labelMedium!.copyWith(
            letterSpacing: 2.1,
            color: t.colorScheme.primary,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        Text(title, style: t.textTheme.headlineLarge),
        const SizedBox(height: 22),
      ],
    );
  }
}

class Body extends StatelessWidget {
  const Body(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(
            horizontal: AppDimensions.gutter(MediaQuery.sizeOf(context).width),
            vertical: AppDimensions.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );
}

const space = SizedBox(height: 16);
const smallSpace = SizedBox(height: 8);
Future<int?> pickTime(BuildContext context, int value) async {
  final t = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: value ~/ 60, minute: value % 60),
  );
  return t == null ? null : t.hour * 60 + t.minute;
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String description,
  String action, {
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Text(description),
        actions: [
          AppButton(
            variant: AppButtonVariant.text,
            compact: true,
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          AppButton(
            compact: true,
            variant: destructive
                ? AppButtonVariant.destructive
                : AppButtonVariant.primary,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Duration motion(BuildContext context, int ms) =>
    AppMotion.duration(context, ms);

class FocusMark extends StatelessWidget {
  const FocusMark({this.size = 66, this.color, super.key});
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        curve: Curves.easeOutCubic,
        duration: motion(context, AppMotion.mark),
        builder: (context, value, _) => CustomPaint(
          painter: _MarkPainter(
            color ?? Theme.of(context).colorScheme.primary,
            value,
          ),
        ),
      ),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color, this.progress);
  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 64;
    canvas.scale(scale);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;
    for (final radius in [26.0, 14.0]) {
      final path = Path()
        ..moveTo(32 - radius, 54)
        ..lineTo(32 - radius, 32)
        ..arcToPoint(Offset(32 + radius, 32), radius: Radius.circular(radius))
        ..lineTo(32 + radius, 54);
      final metric = path.computeMetrics().first;
      canvas.drawPath(metric.extractPath(0, metric.length * progress), stroke);
    }
    canvas.drawCircle(
      const Offset(32, 46),
      4 * progress,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.progress != progress;
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.secondaryContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: c.onSecondaryContainer),
        ),
      ),
    );
  }
}
