import 'package:flutter/material.dart';

class MobileLayout {
  final Size size;
  final TextScaler text;
  final EdgeInsets safe, keyboard;
  MobileLayout(MediaQueryData media, {double? width})
    : size = Size(width ?? media.size.width, media.size.height),
      text = media.textScaler,
      safe = media.padding,
      keyboard = media.viewInsets;
  bool get expanded => size.shortestSide >= 600;
  bool get wide => size.width > size.height;
  double get pad => size.width < 360 ? 12 : 16;
  static const gap = 10.0, target = 48.0, titleSize = 13.0;
  int get columns => expanded
      ? (wide
            ? (size.width / 165).round().clamp(5, 7)
            : (size.width / 150).round().clamp(4, 5))
      : wide
      ? (size.width / 140).round().clamp(4, 6)
      : 3;
  double get poster =>
      ((size.width - pad * 2 + gap) / columns - gap).clamp(48, 240);
  double get landscape => ((size.width - pad * 2 - gap) / 2).clamp(100, 244);
  double get caption => (text.scale(titleSize) * 1.45).ceilToDouble() * 2 + 10;
  double get hero => (size.width * (wide ? .41 : .82))
      .clamp(wide ? 224 : 280, expanded ? 410 : 360)
      .toDouble();
}
