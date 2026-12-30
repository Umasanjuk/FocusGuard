import 'package:flutter/foundation.dart' show listEquals;
import 'dart:math' as math;
import 'package:focusguard/shared/widgets/ui.dart';

String reading(int ms) => ms > 0 && ms < 1000 ? '<1 s' : duration(ms ~/ 1000);

List<Color> palette(BuildContext context) => AppColors.of(context).series;

class UsageRing extends StatelessWidget {
  const UsageRing(
    this.parts,
    this.caption,
    this.description, {
    super.key,
    this.diameter = 156,
  });
  final List<double> parts;
  final String caption, description;
  final double diameter;
  @override
  Widget build(BuildContext context) => Semantics(
    label: description,
    excludeSemantics: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: RingPainter(
                parts,
                palette(context),
                parts.length > 1
                    ? AppColors.of(context).surface
                    : AppColors.of(context).highest,
              ),
              child: SizedBox.square(
                dimension: diameter,
                child: Padding(
                  padding: EdgeInsets.all(diameter * .16),
                  child: MediaQuery.textScalerOf(context).scale(18) > 24
                      ? null
                      : Center(
                          child: Text(
                            caption,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
        if (MediaQuery.textScalerOf(context).scale(18) > 24)
          Text(
            caption,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
      ],
    ),
  );
}

class RingPainter extends CustomPainter {
  RingPainter(this.parts, this.colors, this.track);
  final List<double> parts;
  final List<Color> colors;
  final Color track;
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * .085;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track;
    canvas.drawOval(rect, brush);
    var angle = -math.pi / 2;
    for (final (i, part) in parts.indexed) {
      final sweep = math.pi * 2 * part.clamp(0, 1);
      final gap = parts.length > 1
          ? math.min(1.5 / (rect.width / 2), sweep * .25)
          : 0.0;
      canvas.drawArc(
        rect,
        angle + gap / 2,
        sweep - gap,
        false,
        brush..color = colors[i % colors.length],
      );
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(RingPainter old) =>
      !listEquals(old.parts, parts) ||
      !listEquals(old.colors, colors) ||
      old.track != track;
}

class ActivityPlot extends StatelessWidget {
  const ActivityPlot(this.values, {super.key, this.line = false});
  final List<int?> values;
  final bool line;
  @override
  Widget build(BuildContext context) {
    final peak = values.whereType<int>().fold(0, math.max);
    final labels = line ? ['Start', 'End'] : ['00', '06', '12', '18', '24'];
    final semantics = [
      for (final (i, v) in values.indexed)
        '${line ? 'Day' : 'Hour'} ${line ? i + 1 : i}: ${v == null ? 'unavailable' : reading(v)}',
    ];
    return Semantics(
      label: semantics.join(', '),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Peak · ${reading(peak)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          RepaintBoundary(
            child: CustomPaint(
              size: const Size(double.infinity, 118),
              painter: PlotPainter(
                values,
                line,
                Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final label in labels)
                Text(label, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ],
      ),
    );
  }
}

class PlotPainter extends CustomPainter {
  PlotPainter(this.values, this.line, this.color);
  final List<int?> values;
  final bool line;
  final Color color;
  @override
  void paint(Canvas c, Size size) {
    final peak = values.whereType<int>().fold(1, math.max);
    final dx = size.width / values.length;
    final pen = Paint()..color = color.withAlpha(35);
    for (int i = 0; i <= 3; i++) {
      final y = 8 + (size.height - 16) * i / 3;
      c.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    pen
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    Offset? previous;
    for (final (i, v) in values.indexed) {
      final x = (i + .5) * dx;
      if (v == null) {
        previous = null;
        continue;
      }
      final y = size.height - 8 - (size.height - 16) * v / peak;
      final point = Offset(x, y);
      if (line) {
        if (previous != null) c.drawLine(previous, point, pen);
        c.drawCircle(point, 3, pen);
        previous = point;
      } else if (v > 0) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              x - dx * .32,
              math.min(y, size.height - 10),
              x + dx * .32,
              size.height - 8,
            ),
            const Radius.circular(4),
          ),
          pen,
        );
      } else {
        c.drawCircle(point, 1, pen);
      }
    }
  }

  @override
  bool shouldRepaint(PlotPainter old) =>
      old.values != values || old.color != color || old.line != line;
}
