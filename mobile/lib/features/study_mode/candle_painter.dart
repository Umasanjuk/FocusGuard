part of 'scenes.dart';

extension _CandleScene on _Art {
  void candle() {
    final y = -106 + 78 * p;
    oval(0, 2, 132, 23, 0xffb47838);
    oval(0, -2, 122, 18, _Art.gold);
    box(-32, y, 64, -y, 0xffd88a35, 9);
    box(-32, y, 46, -y, 0xfff4bb51, 9);
    for (var i = 0; i < 4; i++) {
      box(
        -29 + i * 13.0,
        y,
        9,
        min(-y, 12 + 16 * (1 + sin(i * 5 + p * 6))),
        0xffffd476,
        6,
      );
    }
    oval(0, y, 64, 14, 0xffffde83);
    oval(0, y, 29, 7, 0xffdb8732);
    line(0, y, 2, y - 12, _Art.ink, 3);
    if (p < 1) {
      light(0, y - 19, 46 + 4 * sin(t * 6));
      c.drawPath(
        Path()
          ..moveTo(0, y - 7)
          ..quadraticBezierTo(-19, y - 15, 4 * sin(t * 5), y - 45)
          ..quadraticBezierTo(21, y - 15, 0, y - 7),
        fill(_Art.gold),
      );
      oval(1, y - 17, 10, 19, _Art.ivory);
    } else {
      stroke(
        Path()
          ..moveTo(2, y - 14)
          ..cubicTo(30, y - 48, -33, y - 61, 14, y - 92),
        0x99ffffff,
        3,
      );
    }
  }
}
