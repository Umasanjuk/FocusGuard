part of 'scenes.dart';

extension _TeaScene on _Art {
  void tea() {
    oval(0, 1, 173, 19, 0xff724c37);
    oval(0, -3, 171, 17, 0xffc69762);
    stroke(
      Path()
        ..moveTo(49, -68)
        ..cubicTo(104, -83, 92, -16, 46, -25),
      _Art.ivory,
      10,
    );
    c.drawPath(
      Path()
        ..moveTo(-62, -76)
        ..quadraticBezierTo(-60, 0, -27, -5)
        ..lineTo(27, -5)
        ..quadraticBezierTo(60, 0, 62, -76)
        ..close(),
      fill(_Art.ivory),
    );
    oval(0, -76, 126, 30, 0xffdbbe97);
    final tint = Color.lerp(
      const Color(0xffd7c48a),
      const Color(0xff587536),
      p,
    )!;
    oval(0, -75, 114, 22, tint.toARGB32());
    for (int i = 0; i < 18; i++) {
      oval(42 * cos(i * 4 + t), -75 + 6 * sin(i * 4 + t), 4, 2, 0x80fffbdc);
    }
    for (int i = -1; i < 2; i++) {
      final x = i * 24.0;
      stroke(
        Path()
          ..moveTo(x, -95)
          ..cubicTo(x - 17, -115, x + 22 + sin(t) * 11, -128, x, -141 - 9 * p),
        0xaaffffff,
        3,
      );
    }
    line(-39, -32, 40, -32, 0xff668272, 3);
    oval(0, -44, 15, 9, 0xff668272);
  }
}
