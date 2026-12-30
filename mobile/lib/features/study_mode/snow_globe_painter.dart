part of 'scenes.dart';

extension _SnowglobeScene on _Art {
  void globe() {
    final sphere = Path()
      ..addOval(Rect.fromCircle(center: const Offset(0, -78), radius: 70));
    c.drawPath(sphere, fill(0x553991ac));
    c.save();
    c.clipPath(sphere);
    for (final x in [-32.0, 0.0, 29.0]) {
      final y = x.abs() - 116;
      poly([x, y, x - 24, -27, x + 24, -27], 0xff225047);
      poly([x, y, x - 12, y + 32, x + 12, y + 32], _Art.ivory);
    }
    oval(0, -12, 166, 50 + 29 * p, 0xffd6efee);
    for (int i = 0; i < 82; i++) {
      final x = random.nextDouble() * 140 - 70;
      final y = (random.nextDouble() * 140 + t * 70 / pi) % 140;
      oval(x + 4 * sin(t + i), y - 148, 3, 3, 0xcdffffff);
    }
    c.restore();
    stroke(sphere, 0x99e3ffff, 3);
    stroke(
      Path()
        ..moveTo(-52, -96)
        ..quadraticBezierTo(-45, -120, -26, -126),
      0xafffffff,
      5,
    );
    poly([-44, -28, 44, -28, 57, 0, -57, 0], 0xff965637);
    box(-56, -9, 112, 8, _Art.gold);
  }
}
