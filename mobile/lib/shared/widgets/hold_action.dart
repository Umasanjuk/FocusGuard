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
      if (ModalRoute.of(context)?.isCurrent == true) widget.confirm?.call();
    });
  }

  Future<void> alternative() async {
    cancel();
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${widget.label}?'),
        content: const Text('This takes effect immediately.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Confirm now'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) widget.confirm?.call();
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
            color: Theme.of(context).colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              Text(
                widget.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
              const Text('Hold for 3 seconds'),
              const SizedBox(height: 8),
              AnimatedBuilder(
                animation: progress,
                builder: (_, _) =>
                    LinearProgressIndicator(value: progress.value),
              ),
            ],
          ),
        ),
      ),
      TextButton(
        onPressed: widget.confirm == null ? null : alternative,
        child: const Text('Confirm with taps instead'),
      ),
    ],
  );
}
