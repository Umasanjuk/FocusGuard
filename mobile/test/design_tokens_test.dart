import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:focusguard/features/wellbeing/charts.dart';

void main() {
  test('brand roles and opaque sheets use exact platform tokens', () {
    for (final b in Brightness.values) {
      final t = theme(b), dark = b == Brightness.dark;
      final c = t.extension<AppColors>()!;
      expect(t.colorScheme.primary, Color(dark ? 0xff818cf8 : 0xff4f46e5));
      expect(t.colorScheme.onPrimary, Color(dark ? 0xff0b1120 : 0xffffffff));
      expect(t.scaffoldBackgroundColor, Color(dark ? 0xff0b1120 : 0xfff8fafc));
      expect(c.textSecondary, Color(dark ? 0xffb6c4d8 : 0xff52627a));
      expect(c.accentStrong, Color(dark ? 0xff2dd4bf : 0xff0f766e));
      expect(t.bottomSheetTheme.modalBackgroundColor, c.surface);
      expect(
        t.textTheme.displaySmall!.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    }
  });
  test('donut repaints when only palette changes', () {
    final light = const AppColors(0).series;
    final ring = RingPainter(const [.5, .5], light, Colors.white);
    expect(
      RingPainter(
        const [.5, .5],
        List.of(light),
        Colors.white,
      ).shouldRepaint(ring),
      isFalse,
    );
    expect(
      RingPainter(
        const [.5, .5],
        const AppColors(1).series,
        Colors.white,
      ).shouldRepaint(ring),
      isTrue,
    );
  });

  for (final b in Brightness.values) {
    testWidgets('rendered action fill and donut separation in $b', (t) async {
      final key = GlobalKey();
      final c = theme(b).extension<AppColors>()!;
      await t.pumpWidget(
        MaterialApp(
          theme: theme(b),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: c.surface,
                  child: SizedBox(
                    width: 200,
                    height: 220,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppButton(onPressed: () {}, child: const Text('Start')),
                        const UsageRing([.5, .5], '50%', 'Half', diameter: 156),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await t.runAsync(() => boundary.toImage(pixelRatio: 3));
      final bytes = await t.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      Color pixel(int x, int y) {
        final i = 4 * (y * image!.width + x);
        return Color.fromARGB(
          255,
          bytes!.getUint8(i),
          bytes.getUint8(i + 1),
          bytes.getUint8(i + 2),
        );
      }

      expect(pixel(72, 81), c.primary);
      // Two half rings meet at 12 o’clock. At 3x the separator has opaque interior pixels.
      expect(pixel(300, 182), c.surface);
      expect(pixel(318, 182), c.series.first);
      expect(pixel(282, 182), c.series[1]);
      image!.dispose();
    });
  }
}
