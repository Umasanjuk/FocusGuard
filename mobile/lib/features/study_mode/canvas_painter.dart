part of 'scenes.dart';

extension _CanvasScene on _Art {
  void canvasArt() {
    for (final sign in [-1.0, 1.0]) {
      line(36 * sign, -130, 57 * sign, 8, 0xff8a5130, 9);
    }
    box(-9, -149, 18, 118, 0xffb77a45);
    box(-87, -132, 174, 113, _Art.ivory);
    box(-96, -23, 192, 9, 0xff99613c);
    final peak = Path()
      ..moveTo(-78, -48)
      ..lineTo(-34, -103)
      ..lineTo(12, -49)
      ..lineTo(40, -78)
      ..lineTo(78, -38);
    stroke(peak, 0xffb6a693, 1);
    c.save();
    c.clipRect(Rect.fromLTWH(-79, -124, p * 158, 96));
    box(-79, -124, 158, 96, 0xffffcc92, 0);
    oval(36, -98, 34, 34, 0xfff28654);
    c.drawPath(
      peak
        ..lineTo(78, -28)
        ..lineTo(-79, -28)
        ..close(),
      fill(0xff6e8895),
    );
    poly([-79, -28, -79, -63, 0, -32, 78, -57, 78, -28], 0xff427363);
    c.restore();
    final x = -79 + 158 * p, y = -71 + 33 * sin(t * 3);
    line(x, y, x + 38, y - 49, 0xff643828, 5);
    line(x, y, x + 9, y - 11, 0xffdd7851, 8);
  }
}
