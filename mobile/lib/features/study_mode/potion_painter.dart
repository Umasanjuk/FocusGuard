part of 'scenes.dart';

extension _PotionScene on _Art {
  void potion() {
    final flask = Path()
      ..moveTo(-17, -126)
      ..lineTo(-17, -94)
      ..cubicTo(-98, -18, -35, 0, 0, 0)
      ..cubicTo(35, 0, 98, -18, 17, -94)
      ..lineTo(17, -126)
      ..close();
    c.drawPath(flask, fill(_Art.glass));
    c.save();
    c.clipPath(flask);
    final y = -12 - 82 * p;
    box(-69, y, 138, 110, 0xff895abd);
    oval(0, y, 110, 11, 0xffdbaaff);
    light(0, -18, 18 + p * 32);
    for (int i = 0; i < 16; i++) {
      final x = random.nextDouble() * 80 - 40;
      final dy = (random.nextDouble() + t / (2 * pi)) % 1;
      oval(x + sin(t + i) * 3, y * dy, 4, 4, 0xaafff7df);
    }
    c.restore();
    stroke(flask, 0xffa7e3e1, 3);
    box(-24, -133, 48, 10, 0xffb3dcda);
    box(-14, -146, 28, 16, 0xffc68953);
    stroke(
      Path()
        ..moveTo(-26, -74)
        ..quadraticBezierTo(-45, -46, -37, -33),
      0xaaffffff,
      5,
    );
  }
}
