import 'package:flutter/material.dart';

class VideoDisplay {
  final String ratio;
  final double zoom;
  final Offset pan;
  const VideoDisplay({
    this.ratio = 'Fill',
    this.zoom = 1,
    this.pan = Offset.zero,
  });
  static const liveDefault = VideoDisplay(ratio: '16:9');
  static const ratios = ['Original', '16:9', '4:3', '21:9', 'Stretch', 'Fill'];
  double? get aspectRatio => switch (ratio) {
    '16:9' => 16 / 9,
    '4:3' => 4 / 3,
    '21:9' => 21 / 9,
    _ => null,
  };
  BoxFit get fit => switch (ratio) {
    'Stretch' => BoxFit.fill,
    'Fill' => BoxFit.cover,
    _ => BoxFit.contain,
  };
}

/// Resize the existing texture in Flutter as soon as the display mode changes.
/// The decoder always fills its box and never needs to reopen the stream.
class VideoViewport extends StatelessWidget {
  final VideoDisplay display;
  final Size? videoSize;
  final Widget child;
  const VideoViewport({
    super.key,
    required this.display,
    required this.videoSize,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final size = videoSize;
    final ratio = display.aspectRatio;
    final source = size != null && !size.isEmpty && size.isFinite
        ? size
        : const Size(16, 9);
    final frame = ratio == null
        ? source
        : Size(source.height * ratio, source.height);
    return ColoredBox(
      color: Colors.black,
      child: ClipRect(
        child: FractionalTranslation(
          translation: display.pan,
          child: Transform.scale(
            scale: display.zoom,
            child: FittedBox(
              fit: display.fit,
              child: SizedBox.fromSize(size: frame, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

abstract interface class VideoDisplayEngine {
  VideoDisplay get videoDisplay;
  void setVideoDisplay(VideoDisplay display);
}
