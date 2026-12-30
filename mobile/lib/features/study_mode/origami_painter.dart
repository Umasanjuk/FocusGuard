part of 'scenes.dart';

extension _OrigamiScene on _Art {
  void origami() {
    final lift = 65 * p;
    c.save();
    c.translate(0, -23 - 23 * p + 3 * sin(t));
    poly([-101, -3, -12, -21 - lift, 22, -1, 2, 19], 0xffe6c3ad);
    poly([-101, -3, -12, -21 - lift, -32, -2], _Art.ivory);
    poly([-32, -2, -98 + 44 * p, -5 - 68 * p, 10, 12], 0xffcc8c78);
    poly([0, 16, 79, -28 - 54 * p, 25, 10], 0xffffe8d7);
    poly([79, -28 - 54 * p, 57, -10 - 49 * p, 99, -9 - 57 * p], 0xffba6a58);
    poly([-38, -3, 0, 21, 64, -1, 16, -30], 0xffdf9584);
    poly([-19, 1, 33, -6, 2, -12 - lift + 6 * sin(t * 2)], 0xfffff7e4);
    line(-19, 1, 2, -12 - lift + 6 * sin(t * 2), 0xffc59380, 1);
    c.restore();
  }
}
