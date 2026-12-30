part of 'scenes.dart';

extension _LanternScene on _Art {
  void lantern() {
    for (int i = 0; i < 44; i++) {
      final x = random.nextDouble() * 360 - 180;
      final y = (random.nextDouble() * 200 + t * 100 / pi) % 200 - 170;
      line(x, y, x - 4, y + 10, 0x6092b4c9, 1);
    }
    stroke(
      Path()
        ..moveTo(-35, -101)
        ..cubicTo(-54, -168, 54, -168, 35, -101),
      0xff9caeac,
      4,
    );
    box(-52, -15, 104, 17, _Art.ink);
    box(-39, -105, 78, 92, 0x66399993, 24);
    light(0, -54, 20 + 75 * p + 2 * cos(t * 3));
    oval(0, -47, 14 + p * 16, 24 + p * 34, _Art.ivory);
    for (final sign in [-1.0, 1.0]) {
      line(44 * sign, -100, 44 * sign, -14, 0xffc88945, 6);
      line(-38 * sign, -97, 38 * sign, -14, _Art.ink, 3);
    }
    poly([-56, -95, -20, -128, 20, -128, 56, -95], 0xff895236);
    box(-55, -100, 110, 8, _Art.gold);
    box(-44, -9, 88 * p, 4, _Art.gold);
  }
}
