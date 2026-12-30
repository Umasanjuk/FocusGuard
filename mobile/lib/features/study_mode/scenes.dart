import 'dart:math';
import '../../shared/widgets/ui.dart';

part 'candle_painter.dart';
part 'cabin_painter.dart';
part 'potion_painter.dart';
part 'lantern_painter.dart';
part 'origami_painter.dart';
part 'tea_painter.dart';
part 'paper_boat_painter.dart';
part 'snow_globe_painter.dart';
part 'canvas_painter.dart';

const packs = [
  (
    name: 'Starter',
    xp: 0,
    modes: [
      'Sprout to Bonsai',
      'Ice Melt',
      'Campfire Blaze',
      'Desert Hourglass',
      'Lunar Eclipse',
    ],
  ),
  (
    name: 'Calm Rituals',
    xp: 25,
    modes: ['Beeswax Candle', 'Matcha / Tea Steep', 'Storm Lantern Charge'],
  ),
  (
    name: 'Craft & Build',
    xp: 75,
    modes: ['Cozy Cabin Build', 'Origami Crane', 'Paper Boat Voyage'],
  ),
  (
    name: 'Wonder & Art',
    xp: 150,
    modes: ['Alchemist Potion', 'Snow Globe Calm', 'Blank Sketch to Canvas'],
  ),
];
final scenes = [for (final pack in packs) ...pack.modes];
String surprise(
  String previous,
  Random random, {
  String? previousSession,
  Set<String> unlocked = const {},
}) {
  final choices = scenes
      .where(
        (s) =>
            (packs.first.modes.contains(s) || unlocked.contains(s)) &&
            s != previous &&
            s != previousSession,
      )
      .toList();
  return choices[random.nextInt(choices.length)];
}

enum SceneState { running, warning, completed, failed }

class FocusSceneController {
  final String scene;
  final int seed, strikes;
  final double progress;
  final SceneState state;
  const FocusSceneController(
    this.scene,
    this.seed,
    this.progress,
    this.state, {
    this.strikes = 0,
  });
}

abstract interface class RiveSceneAdapter {
  Widget render(FocusSceneController controller, {required bool reducedMotion});
}

class LivingScene extends StatefulWidget {
  const LivingScene(this.scene, {super.key, this.adapter, this.animate = true});
  final FocusSceneController scene;
  final RiveSceneAdapter? adapter;
  final bool animate;
  @override
  State<LivingScene> createState() => _LivingSceneState();
}

class _LivingSceneState extends State<LivingScene>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  );
  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context) || !widget.animate;
    if (!reduced && !clock.isAnimating) {
      clock.repeat();
    } else if (reduced && clock.isAnimating) {
      clock.stop();
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label:
          '${widget.scene.scene}, ${(widget.scene.progress * 100).round()} percent',
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: AspectRatio(
            aspectRatio: 1.65,
            child:
                widget.adapter?.render(widget.scene, reducedMotion: reduced) ??
                CustomPaint(
                  painter: ScenePainter(widget.scene, clock, dark, reduced),
                ),
          ),
        ),
      ),
    );
  }
}

class ScenePainter extends CustomPainter {
  ScenePainter(this.model, this.clock, this.dark, this.reduced)
    : super(repaint: clock);
  final FocusSceneController model;
  final Animation<double> clock;
  final bool dark, reduced;
  @override
  bool shouldRepaint(ScenePainter old) =>
      old.model != model || old.dark != dark || old.reduced != reduced;
  @override
  void paint(Canvas c, Size size) {
    final p = model.progress.clamp(0.0, 1.0);
    final t = reduced ? 0.0 : 2 * pi * clock.value;
    final r = Random(model.seed);
    final night =
        dark ||
        model.scene == scenes[4] ||
        model.scene == scenes[2] ||
        const [
          'Storm Lantern Charge',
          'Beeswax Candle',
          'Snow Globe Calm',
          'Alchemist Potion',
        ].contains(model.scene);
    c.scale(size.width / 330, size.height / 200);
    const bounds = Rect.fromLTWH(0, 0, 330, 200);
    final sky = night
        ? const [Color(0xff0d1c2b), Color(0xff264348)]
        : const [Color(0xffdbeae3), Color(0xfff9e5bf)];
    c.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: sky,
        ).createShader(bounds),
    );
    Paint ink(int color) => Paint()..color = Color(color);
    void oval(double x, double y, double a, double b, int color) => c.drawOval(
      Rect.fromCenter(center: Offset(x, y), width: a, height: b),
      ink(color),
    );
    void line(double x, double y, double ex, double ey, double w, int color) =>
        c.drawLine(
          Offset(x, y),
          Offset(ex, ey),
          ink(color)
            ..strokeWidth = w
            ..strokeCap = StrokeCap.round,
        );
    void glow(double x, double y, double radius, int color) {
      final rect = Rect.fromCircle(center: Offset(x, y), radius: radius);
      c.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [Color(color), Color(color).withAlpha(0)],
          ).createShader(rect),
      );
    }

    for (var i = 0; i < 44; i++) {
      final x = r.nextDouble() * 330, y = r.nextDouble() * 137;
      oval(
        x,
        y + sin(t + i) * 1.4,
        1.6 + sin(t + i),
        1.6 + sin(t + i),
        night ? 0xaffff1cc : 0xaaffffff,
      );
    }
    if (model.scene != scenes[4]) {
      glow(253, 48, 64, 0x4affdc98);
      oval(253, 48, 32, 32, night ? 0xffd1cdb3 : 0xfffdf2ce);
    }
    for (var i = 0; i < 3; i++) {
      final path = Path()..moveTo(-4, 210);
      for (double x = -4; x < 338; x += 3) {
        path.lineTo(
          x,
          137 + i * 18 + 11 * sin(x / 47 + i * 2) + 6 * cos(x / 23 + i),
        );
      }
      path.lineTo(338, 210);
      c.drawPath(
        path,
        ink(
          night
              ? [0xff234047, 0xff1d353d, 0xff102a32][i]
              : [0xffb1c9b7, 0xff86a99b, 0xff567e72][i],
        ),
      );
    }
    c.translate(
      165 + (model.state == SceneState.warning ? 3 * sin(t * 32) : 0),
      163,
    );
    oval(0, 5, 150, 15, 0x34203332);
    final art = _Art(c, p, t, r);
    switch (model.scene) {
      case 'Beeswax Candle':
        art.candle();
      case 'Cozy Cabin Build':
        art.cabin();
      case 'Alchemist Potion':
        art.potion();
      case 'Storm Lantern Charge':
        art.lantern();
      case 'Origami Crane':
        art.origami();
      case 'Matcha / Tea Steep':
        art.tea();
      case 'Paper Boat Voyage':
        art.boat();
      case 'Snow Globe Calm':
        art.globe();
      case 'Blank Sketch to Canvas':
        art.canvasArt();
      case 'Sprout to Bonsai':
        final h = 32 + 92 * p;
        void branch(Offset a, double length, double angle, int level) {
          final b = a + Offset(sin(angle), -cos(angle)) * length;
          final bend = Offset(
            (a.dx + b.dx) / 2 + length * .16,
            (a.dy + b.dy) / 2,
          );
          c.drawPath(
            Path()
              ..moveTo(a.dx, a.dy)
              ..quadraticBezierTo(bend.dx, bend.dy, b.dx, b.dy),
            ink(0xff503e30)
              ..style = PaintingStyle.stroke
              ..strokeWidth = level * 1.55
              ..strokeCap = StrokeCap.round,
          );
          if (level > 1 && level > 4 - p * 4) {
            branch(b, length * .69, angle - .64, level - 1);
            branch(b, length * .74, angle + .68, level - 1);
          } else {
            for (var j = 0; j < 10; j++) {
              final l =
                  b +
                  Offset(
                    (r.nextDouble() - .5) * (21 + 22 * p),
                    -r.nextDouble() * 15 + sin(t * 2 + j) * 1.1,
                  );
              oval(
                l.dx,
                l.dy,
                14 + 8 * p,
                9 + 5 * p,
                [0xff185849, 0xff367558, 0xff67a464, 0xffa7c678][j ~/ 3],
              );
            }
          }
        }
        branch(const Offset(0, -17), h * .51, .06 * sin(t), 4);
        c.drawPath(
          Path()
            ..moveTo(-40, -19)
            ..lineTo(40, -19)
            ..lineTo(29, 2)
            ..lineTo(-29, 2)
            ..close(),
          ink(0xffab684c),
        );
        line(-42, -19, 42, -19, 7, 0xffe3af80);
        line(-33, -11, 33, -11, 2, 0xfff1c797);
      case 'Ice Melt':
        final w = 79 - 70 * p;
        for (var i = 0; i < 4; i++) {
          oval(
            0,
            0,
            90 + 120 * p - i * 12,
            25 + 14 * p - i * 5,
            i.isEven ? 0xff81c7ce : 0xffb7e5e2,
          );
        }
        c.translate(0, -w * .42);
        c.rotate(-.1 + sin(t) * .018);
        final block = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: w, height: w),
          Radius.circular(w * .19),
        );
        c.drawRRect(
          block,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xfff9ffff), Color(0xff9de7f6), Color(0xff499bb7)],
            ).createShader(block.outerRect),
        );
        c.drawRRect(
          block,
          ink(0xdfffffff)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
        line(-w * .34, -w * .22, -w * .1, -w * .37, 3, 0xffffffff);
        line(-w * .14, w * .43, w * .38, -w * .25, 1.3, 0x9affffff);
      case 'Campfire Blaze':
        glow(0, -45, 105, 0x88ff9a42);
        for (final sign in [-1, 1]) {
          line(-48, sign * 10 - 6, 48, -sign * 10 - 6, 14, 0xff683e31);
          oval(48, -sign * 10 - 6, 13, 13, 0xffdd9762);
        }
        for (var i = 0; i < 5; i++) {
          final h = (45 + 78 * p) * (1 - i * .14) + sin(t * 7 + i) * 5;
          final w = 45 - i * 7.0;
          final x = sin(t * 5 + i) * 13;
          c.drawPath(
            Path()
              ..moveTo(0, -12)
              ..cubicTo(-w * 1.7, -15, -w * .36, -h * .67, x, -h - 12)
              ..cubicTo(x - 5, -h * .42, w * 1.8, -27, 0, -12),
            ink(
              [0xffff6531, 0xffff9235, 0xffffb536, 0xffffdb72, 0xfffffacc][i],
            ),
          );
        }
        for (var i = 0; i < 18; i++) {
          final f = (r.nextDouble() + t / pi) % 1;
          oval(
            (r.nextDouble() - .5) * 76 + sin(t * 3 + i) * 6,
            -28 - 124 * f,
            2,
            3,
            0xeaffb756,
          );
        }
      case 'Desert Hourglass':
        for (final sign in [-1, 1]) {
          c.save();
          c.translate(0, -65);
          c.scale(1, sign.toDouble());
          final glass = Path()
            ..moveTo(-41, -57)
            ..cubicTo(-39, -16, -4, -18, -3, 0)
            ..lineTo(3, 0)
            ..cubicTo(4, -18, 39, -16, 41, -57)
            ..close();
          c.drawPath(glass, ink(0x50ffffff));
          c.drawPath(
            glass,
            ink(0xafffffff)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
          c.clipPath(glass);
          if (sign == 1) {
            c.drawRect(
              Rect.fromLTRB(-44, -57 * sqrt(1 - p), 44, 0),
              ink(0xffe9b360),
            );
          } else {
            c.drawPath(
              Path()
                ..moveTo(-43, -57)
                ..lineTo(0, -57 + 56 * p)
                ..lineTo(43, -57)
                ..close(),
              ink(0xffd49542),
            );
          }
          c.restore();
        }
        if (p < 1) line(0, -65, 0, -8 - 56 * p, 1.8, 0xffffda8e);
        for (final x in [-48.0, 48.0]) {
          line(x, -126, x, -4, 4, 0xff956341);
        }
        for (final y in [-126.0, -4.0]) {
          line(-54, y, 54, y, 9, 0xff61422f);
          line(-52, y - 2, 52, y - 2, 2, 0xffd8a275);
        }
      case 'Lunar Eclipse':
        glow(0, -78, 90, 0xaff1bd79);
        oval(0, -78, 95, 95, 0xffffe4ad);
        final disc = Path()
          ..addOval(
            Rect.fromCircle(center: const Offset(0, -78), radius: 47.5),
          );
        c.save();
        c.clipPath(disc);
        oval(-96 * (1 - p), -78, 91, 91, 0xff162532);
        c.restore();
        for (var i = 0; i < 7; i++) {
          line(
            -27 + i * 3.0,
            -13 + i * 3.0,
            27 - i * 3.0,
            -13 + i * 3.0,
            1,
            0x8ff5d59a,
          );
        }
    }
    if (model.state == SceneState.completed) {
      for (var i = 0; i < 18; i++) {
        final x = r.nextDouble() * 230 - 115, y = -r.nextDouble() * 145;
        line(x - 3, y, x + 3, y, 1.5, 0xffffe7ac);
        line(x, y - 4, x, y + 4, 1.5, 0xffffe7ac);
      }
    }
  }
}

// Shared 330 × 200 scene coordinates with the origin on the ground line.
class _Art {
  _Art(this.c, this.p, this.t, this.random);
  final Canvas c;
  final double p, t;
  final Random random;
  static const ink = 0xff233d42,
      ivory = 0xfffff1cc,
      gold = 0xffffbe59,
      glass = 0x554eddda;
  Paint fill(int v) => Paint()..color = Color(v);
  void box(
    double x,
    double y,
    double w,
    double h,
    int color, [
    double radius = 4,
  ]) => c.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
    fill(color),
  );
  void oval(double x, double y, double w, double h, int color) => c.drawOval(
    Rect.fromCenter(center: Offset(x, y), width: w, height: h),
    fill(color),
  );
  void stroke(Path path, int color, [double width = 2]) => c.drawPath(
    path,
    fill(color)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round,
  );
  void line(
    double x,
    double y,
    double a,
    double b,
    int color, [
    double width = 2,
  ]) => stroke(
    Path()
      ..moveTo(x, y)
      ..lineTo(a, b),
    color,
    width,
  );
  void poly(List<double> points, int color) {
    final shape = Path()..moveTo(points.first, points[1]);
    for (int i = 2; i < points.length; i += 2) {
      shape.lineTo(points[i], points[i + 1]);
    }
    c.drawPath(shape..close(), fill(color));
  }

  void light(double x, double y, double size) {
    c.drawCircle(
      Offset(x, y),
      size,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xffffefa7), Color(0x80ffb04e), Color(0x00ff8634)],
        ).createShader(Rect.fromCircle(center: Offset(x, y), radius: size)),
    );
  }
}
