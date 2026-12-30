import 'dart:async';
import 'ui.dart';

class HoldAction extends StatefulWidget {
  const HoldAction(this.label, this.confirm, {super.key});
  final String label;
  final VoidCallback? confirm;
  @override
  State<HoldAction> createState() => _HoldActionState();
}

class _HoldActionState extends State<HoldAction>
    with SingleTickerProviderStateMixin {
  late final progress = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
    animationBehavior: AnimationBehavior.preserve,
  );
  late final AppLifecycleListener lifecycle;
  Timer? timer;
  int? pointer;
  Offset origin = Offset.zero;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onInactive: cancel);
  }

  void cancel() {
    pointer = null;
    timer?.cancel();
    progress.reset();
  }

  void begin(PointerDownEvent event) {
    if (pointer != null || widget.confirm == null) return;
    origin = event.position;
    pointer = event.pointer;
    progress.forward(from: 0);
    timer = Timer(const Duration(seconds: 3), () {
      cancel();
      if (ModalRoute.of(context)?.isCurrent == true) _confirmHold();
    });
  }

  void _confirmHold() {
    if (widget.confirm == null) return;
    AppHaptics.complete();
    widget.confirm?.call();
  }

  Future<void> alternative() async {
    cancel();
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${widget.label}?'),
        content: const Text('This takes effect immediately.'),
        actions: [
          AppButton(
            variant: AppButtonVariant.text,
            compact: true,
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          AppButton(
            variant: AppButtonVariant.destructive,
            compact: true,
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Confirm now'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) _confirmHold();
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle.dispose();
    progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Listener(
        onPointerDown: begin,
        onPointerUp: (e) {
          if (e.pointer == pointer) cancel();
        },
        onPointerCancel: (_) => cancel(),
        onPointerMove: (e) {
          if (e.pointer == pointer &&
              ((e.position - origin).distance > 18 ||
                  !(Offset.zero & context.size!).contains(e.localPosition))) {
            cancel();
          }
        },
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: widget.confirm == null
                ? AppColors.of(context).highest
                : AppColors.of(context).destructive,
            borderRadius: BorderRadius.circular(AppDimensions.control),
          ),
          child: Column(
            children: [
              Text(
                widget.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: widget.confirm == null
                      ? AppColors.of(context).onDisabled
                      : AppColors.of(context).onDestructive,
                ),
              ),
              Text(
                'Hold for 3 seconds',
                style: TextStyle(
                  color: widget.confirm == null
                      ? AppColors.of(context).onDisabled
                      : AppColors.of(context).onDestructive,
                ),
              ),
              const SizedBox(height: 8),
              AnimatedBuilder(
                animation: progress,
                builder: (_, _) => LinearProgressIndicator(
                  color: AppColors.of(context).onDestructive,
                  backgroundColor: Colors.transparent,
                  value: progress.value,
                ),
              ),
            ],
          ),
        ),
      ),
      AppButton(
        variant: AppButtonVariant.text,
        compact: true,
        onPressed: widget.confirm == null ? null : alternative,
        child: const Text('Confirm with taps instead'),
      ),
    ],
  );
}
