import 'dart:math' as math;
import '../../../shared/widgets/ui.dart';

class TutorialPlayer extends StatefulWidget {
  const TutorialPlayer(this.steps, {super.key});
  final List<String> steps;
  @override
  State<TutorialPlayer> createState() => _TutorialPlayerState();
}

class _TutorialPlayerState extends State<TutorialPlayer>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  );
  bool? reduced;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = MediaQuery.disableAnimationsOf(context);
    if (reduced != next) {
      reduced = next;
      if (next) {
        clock.stop();
      } else {
        clock.repeat();
      }
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  void seek(int i) {
    clock.stop();
    clock.value = i / widget.steps.length;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.steps.length;
    return AnimatedBuilder(
      animation: clock,
      builder: (context, _) {
        final progress = clock.value * count;
        final i = math.min(count - 1, progress.floor());
        final c = AppColors.of(context);
        final playing = clock.isAnimating;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(
              value: playing ? clock.value : (i + 1) / count,
              semanticsLabel: 'Guide progress',
            ),
            smallSpace,
            Text(
              'Step ${i + 1} of $count',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            smallSpace,
            DecoratedBox(
              decoration: BoxDecoration(
                color: c.raised,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  children: [
                    ExcludeSemantics(
                      child: Row(
                        children: [
                          const Icon(Icons.arrow_back, size: 16),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Container(
                              height: 5,
                              decoration: BoxDecoration(
                                color: c.highest,
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Icon(Icons.search, size: 16),
                        ],
                      ),
                    ),
                    smallSpace,
                    GestureDetector(
                      onTap: i + 1 < count ? () => seek(i + 1) : null,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: c.secondaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.steps[i],
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(color: c.onSecondaryContainer),
                              ),
                            ),
                            CustomPaint(
                              size: const Size.square(36),
                              painter: _Touch(
                                c.primary,
                                playing ? (progress * 3) % 1 : .4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (i + 1 < count)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          'Next · ${widget.steps[i + 1]}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppIconButton(
                  tooltip: 'Previous step',
                  onPressed: i > 0 ? () => seek(i - 1) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                if (!reduced!)
                  AppIconButton(
                    tooltip: playing ? 'Pause' : 'Play',
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    onPressed: () => setState(() {
                      if (playing) {
                        clock.stop();
                      } else {
                        clock.repeat();
                      }
                    }),
                  ),
                AppIconButton(
                  tooltip: 'Next step',
                  onPressed: i < count - 1 ? () => seek(i + 1) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
                AppIconButton(
                  tooltip: 'Replay',
                  icon: const Icon(Icons.replay),
                  onPressed: () {
                    seek(0);
                    if (!reduced!) clock.repeat();
                  },
                ),
                AppButton(
                  compact: true,
                  variant: AppButtonVariant.text,
                  onPressed: () => seek(count - 1),
                  child: const Text('Skip'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Touch extends CustomPainter {
  const _Touch(this.color, this.phase);
  final Color color;
  final double phase;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(center, 5, Paint()..color = color);
    canvas.drawCircle(
      center,
      7 + 10 * phase,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: 1 - phase),
    );
  }

  @override
  bool shouldRepaint(_Touch old) => old.phase != phase || old.color != color;
}
