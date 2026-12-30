part of 'scenes.dart';

extension _CabinScene on _Art {
  void cabin() {
    for (final x in [-101.0, 96.0, 121.0]) {
      line(x, 0, x, -60, 0xff533e32, 6);
      for (var j = 0; j < 3; j++) {
        final y = -92 + j * 19.0;
        poly([x, y, x - 23, y + 44, x + 23, y + 44], 0xff254c43);
      }
    }
    box(-78, -8, 156, 12, 0xff423935);
    for (int i = 0; i < 10; i++) {
      final y = -14 - i * 7.0;
      box(-66, y, 132, 7, i <= p * 15 ? 0xff935533 : 0x3352352a);
      if (i <= p * 15) {
        line(-61, y + 1, 60, y + 1, 0xffce8951, 1);
      }
    }
    if (p > .45) {
      box(-14, -52, 28, 48, 0xff4d382e);
      oval(7, -27, 4, 4, _Art.gold);
    }
    if (p > .6) {
      box(34, -123, 14, 42, 0xff884735);
      poly([-81, -70, 0, -136, 81, -70], 0xff532f2b);
      line(-81, -70, 0, -136, 0xffdd8951, 7);
      line(81, -70, 0, -136, 0xffdd8951, 7);
    }
    if (p > .75) {
      for (final x in [-39.0, 39.0]) {
        light(x, -42, 30);
        box(x - 12, -55, 24, 26, _Art.gold);
        line(x, -55, x, -29, _Art.ink);
        line(x - 12, -42, x + 12, -42, _Art.ink);
      }
    }
    if (p > .9) {
      for (int i = 0; i < 4; i++) {
        oval(41 + sin(t + i) * 6, -126 - i * 7.0, 10 + i * 4, 9, 0x88ffffff);
      }
    }
  }
}
