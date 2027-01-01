import 'package:flutter/services.dart';
import '../../shared/widgets/ui.dart';

/// The router and recovery providers mount immediately behind the reveal.
class BrandIntro extends StatefulWidget {
  const BrandIntro({required this.child, super.key});
  final Widget child;
  @override
  State<BrandIntro> createState() => _BrandIntroState();
}

class _BrandIntroState extends State<BrandIntro>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  bool visible = false, finished = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  Future<void> load() async {
    try {
      final cold = await const MethodChannel('com.focusguard.app/native.v1')
          .invokeMethod<bool>('consumeBrandIntro')
          .timeout(const Duration(milliseconds: 350));
      if (!mounted ||
          finished ||
          cold != true ||
          MediaQuery.disableAnimationsOf(context)) {
        return;
      }
      setState(() => visible = true);
      await clock.forward().orCancel;
      if (mounted) skip();
    } on Exception {
      return;
    }
  }

  void skip() {
    finished = true;
    if (visible) {
      clock.stop();
      setState(() => visible = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      skip();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) skip();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeSemantics(excluding: visible, child: widget.child),
      if (visible)
        Material(
          color: AppColors.of(context).background,
          child: SafeArea(
            child: Stack(
              children: [
                Center(
                  child: Semantics(
                    label: 'FocusGuard',
                    child: CustomPaint(
                      size: const Size.square(124),
                      painter: _Reveal(clock, AppColors.of(context)),
                    ),
                  ),
                ),
                Positioned(
                  right: 16,
                  top: 12,
                  child: AppButton(
                    compact: true,
                    variant: AppButtonVariant.secondary,
                    onPressed: skip,
                    child: const Text('Skip'),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class _Reveal extends CustomPainter {
  _Reveal(this.clock, this.colors) : super(repaint: clock);
  final Animation<double> clock;
  final AppColors colors;
  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    for (var i = 0; i < 2; i++) {
      final t = Curves.easeOutCubic.transform(
        ((clock.value - i * .13) / .64).clamp(0.0, 1.0),
      );
      if (t == 0) continue;
      final h = side * (i == 0 ? .74 : .54) * t;
      final rect = Rect.fromLTWH(
        side * (.23 + i * .31),
        side * .86 - h,
        side * .23,
        h,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(side * .12)),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              colors.primary,
              colors.darkness > .5 ? colors.accentStrong : colors.accentIcon,
            ],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_Reveal old) => old.colors != colors || old.clock != clock;
}
