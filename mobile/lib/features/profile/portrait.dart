import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import '../../shared/widgets/ui.dart';
import 'personal.dart';

class Portrait extends StatelessWidget {
  const Portrait(this.name, this.image, {super.key});
  final String name;
  final Uint8List? image;
  @override
  Widget build(BuildContext context) => Center(
    child: CircleAvatar(
      radius: 42,
      onForegroundImageError: image == null ? null : (_, _) {},
      foregroundImage: image == null ? null : MemoryImage(image!),
      child: Text(
        initials(name),
        style: Theme.of(context).textTheme.titleLarge,
      ),
    ),
  );
}

class CropPortrait extends StatefulWidget {
  const CropPortrait(this.source, {super.key});
  final Map<String, Object?> source;
  @override
  State<CropPortrait> createState() => _CropPortraitState();
}

class _CropPortraitState extends State<CropPortrait> {
  final boundary = GlobalKey();
  final controller = TransformationController();
  bool ready = false, busy = false;
  double? previous;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> crop() async {
    setState(() => busy = true);
    try {
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: 448 / box.size.width);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (mounted) Navigator.pop(context, data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    } catch (_) {
      if (mounted) {
        setState(() => busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not crop. Try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Position photo')),
    body: Body([
      const Text(
        'Drag to reposition and pinch to zoom. Only the circle will be shown.',
      ),
      space,
      LayoutBuilder(
        builder: (context, c) {
          final side = math.min(360.0, c.maxWidth);
          final ratio =
              (widget.source['width'] as int) /
              (widget.source['height'] as int);
          final w = side * math.max(1.0, ratio),
              h = side * math.max(1.0, 1 / ratio);
          if (previous != side) {
            previous = side;
            controller.value = Matrix4.translationValues(
              (side - w) / 2,
              (side - h) / 2,
              0,
            );
          }
          return Center(
            child: SizedBox.square(
              dimension: side,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    key: boundary,
                    child: InteractiveViewer(
                      constrained: false,
                      transformationController: controller,
                      maxScale: 5,
                      child: Image.memory(
                        widget.source['bytes'] as Uint8List,
                        width: w,
                        height: h,
                        fit: BoxFit.fill,
                        errorBuilder: (_, _, _) => const Center(
                          child: Text(
                            'Cannot decode photo. Go back and retake it.',
                          ),
                        ),
                        frameBuilder: (context, child, frame, sync) {
                          if (!ready && frame != null) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) setState(() => ready = true);
                            });
                          }
                          return child;
                        },
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _Mask(
                        Theme.of(
                          context,
                        ).colorScheme.scrim.withValues(alpha: .65),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
      space,
      AppButton(
        onPressed: ready && !busy ? crop : null,
        child: const Text('Use photo'),
      ),
      AppButton(
        variant: AppButtonVariant.text,
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ]),
  );
}

class _Mask extends CustomPainter {
  const _Mask(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect)
        ..addOval(rect),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Mask old) => old.color != color;
}
