import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'stremora_theme.dart';

/// Only samples a painted hero, never a URL or a second image stream.
class AmbientArtwork extends ValueNotifier<ui.Image?> {
  AmbientArtwork() : super(null);
  int _generation = 0;
  void clear() {
    _generation++;
    value?.dispose();
    value = null;
  }

  @override
  void dispose() {
    _generation++;
    value?.dispose();
    super.dispose();
  }

  Future<void> sample(RenderRepaintBoundary boundary) async {
    final ticket = ++_generation;
    try {
      final tiny = await boundary.toImage(pixelRatio: 48 / boundary.size.width);
      try {
        final next = await blurredThumbnail(tiny);
        if (ticket != _generation) {
          next.dispose();
          return;
        }
        value?.dispose();
        value = next;
      } finally {
        tiny.dispose();
      }
    } catch (_) {
      // Offstage or unavailable raster surfaces retain the normal background.
    }
  }
}

/// Rasterize the blur once at thumbnail resolution, never at TV resolution.
Future<ui.Image> blurredThumbnail(ui.Image image) async {
  final scale = 64 / math.max(image.width, image.height);
  final w = math.max(1, (image.width * scale).round());
  final h = math.max(1, (image.height * scale).round());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final bounds = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  canvas.saveLayer(
    bounds,
    Paint()
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: 4,
        sigmaY: 4,
        tileMode: TileMode.clamp,
      ),
  );
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    bounds,
    Paint()..filterQuality = FilterQuality.low,
  );
  canvas.restore();
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(w, h);
  } finally {
    picture.dispose();
  }
}

class AmbientSource extends StatefulWidget {
  final Widget child;
  final AmbientArtwork target;
  const AmbientSource(this.target, {required this.child, super.key});
  @override
  State<AmbientSource> createState() => _AmbientSourceState();
}

class _AmbientSourceState extends State<AmbientSource> {
  final boundary = GlobalKey();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !TickerMode.valuesOf(context).enabled) return;
      final box = boundary.currentContext?.findRenderObject();
      if (box is RenderRepaintBoundary && box.hasSize && !box.size.isEmpty) {
        widget.target.sample(box);
      }
    });
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(key: boundary, child: widget.child);
}

class CatalogBackground extends StatelessWidget {
  final AmbientArtwork ambient;
  final Widget child;
  const CatalogBackground({
    required this.ambient,
    required this.child,
    super.key,
  });
  @override
  Widget build(BuildContext context) {
    final skin = context.skin;
    final style = skin.prefs['backgroundStyle'];
    return DecoratedBox(
      decoration: skin.page(0xff0b1018),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: style != 'ambient'
                ? const SizedBox()
                : ValueListenableBuilder<ui.Image?>(
                    valueListenable: ambient,
                    builder: (context, image, _) => AnimatedSwitcher(
                      duration: skin.motion(160),
                      child: image == null
                          ? const SizedBox()
                          : _Sample(image, key: ObjectKey(image)),
                    ),
                  ),
          ),
          child,
        ],
      ),
    );
  }
}

class _Sample extends StatefulWidget {
  final ui.Image image;
  const _Sample(this.image, {super.key});
  @override
  State<_Sample> createState() => _SampleState();
}

class _SampleState extends State<_Sample> {
  late final image = widget.image.clone();
  @override
  void dispose() {
    image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: RawImage(
      image: image,
      fit: BoxFit.fill,
      color: context.skin.background.withValues(
        alpha: context.skin.light ? .90 : .83,
      ),
      colorBlendMode: BlendMode.srcOver,
    ),
  );
}
