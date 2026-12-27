import 'package:flutter/material.dart';

enum TouchWidth { compact, medium, expanded, large }

class MobileLayout {
  final Size window;
  static const mediumWidth = 600.0, expandedWidth = 840.0, largeWidth = 1200.0;
  static TouchWidth classify(Size window) {
    // Short landscape phones and shallow split windows need compact controls.
    if (window.width < mediumWidth || window.height < 500) {
      return TouchWidth.compact;
    }
    if (window.width < expandedWidth) return TouchWidth.medium;
    if (window.width < largeWidth) return TouchWidth.expanded;
    return TouchWidth.large;
  }

  TouchWidth get tier => classify(window);
  bool get dual => tier.index >= TouchWidth.expanded.index;
  bool get rail =>
      expanded &&
      window.height >= 560 &&
      window.height - keyboard.bottom >= 360;
  double get railWidth => dual ? (tier == TouchWidth.large ? 192 : 148) : 72;
  double get menuWidth => (window.width * .27).clamp(224, 320);
  static const fieldWidth = 640.0;
  double get controlSize => dual
      ? 60
      : expanded
      ? 54
      : target;
  int get resultColumns =>
      (size.width / (text.scale(16) > 22 ? 380 : 296)).floor().clamp(1, 5);

  final Size size;
  final TextScaler text;
  final EdgeInsets safe, keyboard;
  MobileLayout(MediaQueryData media, {double? width})
    : window = media.size,
      size = Size(width ?? media.size.width, media.size.height),
      text = media.textScaler,
      safe = media.padding,
      keyboard = media.viewInsets;
  bool get expanded => tier != TouchWidth.compact;
  bool get wide => size.width > size.height;
  double get pad => dual
      ? 24
      : size.width < 360
      ? 12
      : 16;
  static const gap = 10.0, target = 48.0, titleSize = 13.0;
  int get columns {
    if (!expanded) return wide ? (size.width / 140).round().clamp(4, 6) : 3;
    final available = size.width - pad * 2 + gap;
    final (minimum, target) = switch (tier) {
      TouchWidth.medium => (3, 4),
      TouchWidth.large => (5, 6),
      _ => (4, 5),
    };
    // Allow another column on exceptionally wide windows instead of scaling
    // the artwork indefinitely.
    final count = (available / 185).round().clamp(minimum, target);
    return available / count > 230 ? (available / 230).ceil() : count;
  }

  double get poster =>
      ((size.width - pad * 2 + gap) / columns - gap).clamp(48, 240);
  double get landscape => expanded
      ? ((size.width - pad * 2 + gap) /
                    (size.width / 280).round().clamp(2, 100) -
                gap)
            .clamp(150, 320)
      : ((size.width - pad * 2 - gap) / 2).clamp(100, 244);
  double get caption => (text.scale(titleSize) * 1.45).ceilToDouble() * 2 + 10;
  double get hero => expanded
      ? (size.width * .46).clamp(204, (window.height * .39).clamp(204, 420))
      : (size.width * (wide ? .41 : .82))
            .clamp(wide ? 224 : 280, 360)
            .toDouble();
}

/// Keep the Navigator mounted when a sheet or dialog crosses a breakpoint.
class TouchOverlays extends StatelessWidget {
  final Widget child;
  const TouchOverlays({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final tablet =
        MobileLayout.classify(MediaQuery.sizeOf(context)) != TouchWidth.compact;
    return Theme(
      data: !tablet
          ? base
          : base.copyWith(
              dialogTheme: base.dialogTheme.copyWith(
                constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
              ),
              bottomSheetTheme: base.bottomSheetTheme.copyWith(
                constraints: const BoxConstraints(
                  maxWidth: MobileLayout.fieldWidth,
                ),
              ),
              iconButtonTheme: const IconButtonThemeData(),
              materialTapTargetSize: MaterialTapTargetSize.padded,
            ),
      child: child,
    );
  }
}
