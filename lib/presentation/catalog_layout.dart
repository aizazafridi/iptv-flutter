import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import '../domain/models.dart';

/// Display-only suffixes. Leave ambiguous bare years and unknown tags intact.
class CatalogLabel {
  final String title, metadata;
  const CatalogLabel(this.title, this.metadata);

  static final _suffix = RegExp(
    r'(?:\(([^()]+)\)|\[([^\[\]]+)\]|\s+[|·–-]\s*([^|·–()\[\]-]+)|\s+(4K|8K|UHD|FHD|HD|SD|2160p|1080p|720p|480p))\s*$',
    caseSensitive: false,
  );
  static final _quality = RegExp(
    r'^(4K|8K|UHD|FHD|HD|SD|2160p|1080p|720p|480p)$',
    caseSensitive: false,
  );
  static final _year = RegExp(r'^(19|20)\d{2}$');
  static final _language = RegExp(
    r'^(English|Hindi|Urdu|Punjabi|Tamil|Telugu|Malayalam|Kannada|Bengali|Marathi|Gujarati|Arabic|French|Spanish|Portuguese|German|Italian|Russian|Turkish|Korean|Japanese|Chinese|Mandarin|Cantonese|Persian|Dutch|Polish|Swedish|Thai|Indonesian|Vietnamese|Tagalog)( dubbed)?$',
    caseSensitive: false,
  );

  factory CatalogLabel.from(ContentItem item, {String? displayName}) {
    var name = (displayName ?? item.name).trim();
    String? year, language, resolution;
    while (true) {
      final match = _suffix.firstMatch(name);
      if (match == null || match.start == 0) break;
      final tag = (match[1] ?? match[2] ?? match[3] ?? match[4]!).trim();
      if (_year.hasMatch(tag) && year == null) {
        year = tag;
      } else if (_language.hasMatch(tag) && language == null) {
        language = tag;
      } else if (_quality.hasMatch(tag) && resolution == null) {
        resolution = tag;
      } else {
        break;
      }
      name = name.substring(0, match.start).trimRight();
    }
    return CatalogLabel(
      name,
      [
        ?(item.releaseYear?.toString() ?? year),
        ?language,
        ?resolution,
      ].join(' · '),
    );
  }
}

/// All dimensions are logical pixels. A slot includes its own focus gutter.
class CatalogLayout {
  static const header = 56.0;
  static const zoom = 1.035;
  final Size size;
  final TextScaler text;
  final bool reserveRating;
  final bool? television;
  final bool desktop;
  CatalogLayout(
    this.size,
    this.text, {
    this.reserveRating = false,
    this.television,
    this.desktop = false,
  });
  late final scale = (size.height / 1080).clamp(.6, 2.0);
  late final margin = 20 * scale;
  late final bottom = 34 * scale;
  late final hero = math.min(
    size.height * .335,
    math.max(0.0, size.height - header - bottom - heading - _minimumRow),
  );
  late final headingFont = 28 * scale;
  late final heading = text.scale(headingFont) * 1.25 + 20 * scale;
  late final titleFont = 23 * scale;
  late final metaFont = 19 * scale;
  late final lineHeight = (text.scale(titleFont) * 1.25).ceilToDouble();
  late final titleHeight = (text.scale(titleFont) * 1.30).ceilToDouble() * 2;
  late final metaHeight = (text.scale(metaFont) * 1.28).ceilToDouble();
  late final gap = 22 * scale;
  late final inset = 5 * scale;
  late final available = size.width - 2 * margin;
  // The caller has already removed the navigation rail and safe insets.
  // Use the existing large-screen fallback only without a TV classification.
  late final bool tvPosters =
      size.width >= size.height &&
      (television ?? (!desktop && available >= 1080));
  late final posterRatio = tvPosters ? 2 / 3 : 3 / 4;
  late final int columns = _columns();
  int _columns() {
    if (size.width < size.height) {
      return size.width < 600 ? 3 : (available / 140).round().clamp(5, 6);
    }
    if (tvPosters) return 6;
    if (desktop && available >= 840) {
      return (available / (246 * scale)).floor().clamp(7, 9);
    }
    return (available / 125).round().clamp(available < 500 ? 3 : 5, 6);
  }

  late final sectionHeight = size.height - header - hero - bottom;
  late final rowRoom = sectionHeight - heading;
  late final posterSlot = available / columns;
  // Each slot owns half the gutter on both sides. On very wide TVs
  // reserve enough room even when the complete bordered card scales up.
  late final _widthLimit = tvPosters
      ? (posterSlot - scale) / zoom - 2 * inset
      : 255 * scale;
  late final poster = math.max(
    1.0,
    math.min(
      math.min(posterSlot - gap, _widthLimit),
      maxImageWidth(rowRoom.floorToDouble()),
    ),
  );

  // Preserve the previous minimum hero clearance and 16:9 resume slot
  // independently of the portrait aspect ratio and column count.
  late final _clearance =
      17 * scale + lineHeight * 2 + (reserveRating ? metaHeight : 0);
  late final _minimumRow = ((120 + _clearance) * zoom + 4 * scale)
      .ceilToDouble();
  late final _resumeColumns = (available / (205 * scale)).round().clamp(1, 8);
  late final _resumeBase = math
      .min(
        available / _resumeColumns - gap,
        ((rowRoom - 4 * scale) / zoom - _clearance) * 2 / 3,
      )
      .clamp(1.0, 220 * scale);
  late final landscape = math.min(available - gap, _resumeBase * 1.7);

  double extras(bool resume) =>
      2 * inset +
      7 * scale +
      (resume ? lineHeight : titleHeight) +
      (reserveRating ? metaHeight : 0) +
      (resume ? metaHeight + 9 * scale : 0);
  double maxImageWidth(double room, {bool resume = false}) =>
      ((room - 4 * scale) / zoom - extras(resume)) *
      (resume ? 16 / 9 : posterRatio);
  double cardHeight(double width, {bool resume = false}) =>
      ((width / (resume ? 16 / 9 : posterRatio) + extras(resume)) * zoom +
              4 * scale)
          .ceilToDouble();
  double rowHeight(bool resume) =>
      heading + cardHeight(resume ? landscape : poster, resume: resume);
}
