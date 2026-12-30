part of 'scenes.dart';

extension _PaperboatScene on _Art {
  void boat() {
    for (int j = 0; j < 5; j++) {
      final wave = Path()..moveTo(-170, 44);
      for (double x = -170; x < 175; x += 3) {
        wave.lineTo(x, -55 + j * 16 + 4 * sin(x / 15 + t + j));
      }
      wave.lineTo(170, 44);
      c.drawPath(
        wave,
        fill([0xff78aeab, 0xff609a9f, 0xff468597, 0xff306e83, 0xff26596c][j]),
      );
      if (j == 2) {
        c.save();
        c.translate(-109 + 218 * p, -34 + 4 * sin(t + p * 7));
        c.rotate(.07 * sin(t * 2));
        poly([-47, -22, 47, -22, 21, 12, -21, 12], 0xffd7b18b);
        poly([-29, -3, 1, -58, 30, -3], _Art.ivory);
        poly([1, -58, 30, -3, 1, -5], 0xffc8986a);
        poly([-47, -22, 0, -5, 47, -22, 20, 11, -20, 11], 0xffffe3be);
        line(0, -5, 20, 11, 0xffb88354, 1);
        c.restore();
      }
    }
  }
}
