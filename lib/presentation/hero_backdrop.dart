import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../application/browsing_mode.dart';
import '../data/artwork_repository.dart';
import '../data/tmdb_artwork_service.dart';
import '../domain/models.dart';
import 'catalog_background.dart';
import 'stremora_theme.dart';

/// All measurements refer to the area inside the hero's padding and clip.
class HeroSizing {
  final Size area;
  final double dpr;
  final bool limited;
  const HeroSizing(this.area, this.dpr, {this.limited = false});

  // Give a normal landscape 70% of the hero. On particularly wide
  // layouts, ease back toward 65% to keep more of the image height.
  Size artwork(Size image) => Size(
    (2 * area.height * image.aspectRatio).clamp(
      area.width * .65,
      area.width * .70,
    ),
    area.height,
  );

  double crop(Size image) {
    final ratio = image.aspectRatio / artwork(image).aspectRatio;
    return 1 - math.min(ratio, 1 / ratio);
  }

  // Only switch to the feathered fallback if cover would leave less
  // than 36% of the source visible even in the narrower artwork area.
  BoxFit fit(Size image) => crop(image) > .64 ? BoxFit.contain : BoxFit.cover;

  String get variant {
    final span = math.max(area.width, area.height * 16 / 9) * dpr;
    if (span <= 1280) return 'w780';
    return limited || span <= 1920 ? 'w1280' : 'original';
  }

  int decodeWidth(Size image, {bool poster = false}) {
    final bounds = applyBoxFit(
      poster ? BoxFit.contain : fit(image),
      image,
      artwork(image),
    );
    final required =
        image.width * bounds.destination.width / bounds.source.width * dpr;
    final cap = switch (variant) {
      'w780' => 780,
      'w1280' => 1280,
      _ => 2560,
    };
    final maxHeight = limited ? 720 : cap * .625;
    return math
        .min(
          required.ceil(),
          math.min(
            image.width.toInt(),
            math.min(cap, (maxHeight * image.aspectRatio).floor()),
          ),
        )
        .clamp(1, cap);
  }

  Iterable<({String url, bool poster})> sources(
    MediaDetails info,
    HeroArtwork art,
  ) sync* {
    final seen = <String>{};
    for (final path in art.paths) {
      final url = 'https://image.tmdb.org/t/p/$variant$path';
      if (seen.add(url)) yield (url: url, poster: false);
    }
    final posters = <String>{};
    for (final source in [
      (info.backdrop, false),
      (info.artwork, true),
      (info.item.artwork, true),
      (
        art.poster == null
            ? null
            : Uri.https('image.tmdb.org', '/t/p/w500${art.poster}'),
        true,
      ),
    ]) {
      final uri = source.$1;
      if (uri == null ||
          !['https', 'http'].contains(uri.scheme) ||
          uri.host.isEmpty) {
        continue;
      }
      var url = uri.toString();
      if (uri.host == 'image.tmdb.org' && !uri.hasQuery) {
        final size = source.$2 ? 'w500' : variant;
        url = uri
            .replace(
              path: uri.path.replaceFirst(
                RegExp(r'^/t/p/(original|w\d+|h\d+)/'),
                '/t/p/$size/',
              ),
            )
            .toString();
      }
      // A provider may use its portrait poster as both fields. It can
      // still be fitted as a poster after failing the landscape check.
      if ((source.$2 ? posters : seen).add(url)) {
        yield (url: url, poster: source.$2);
      }
    }
  }
}

class HeroBackdrop extends StatelessWidget {
  final MediaDetails info;
  final AmbientArtwork? ambient;
  final ContentItem? next;
  final TmdbArtworkService? service;
  final Future<ui.ImmutableBuffer> Function(String)? readImage;
  const HeroBackdrop({
    super.key,
    required this.info,
    this.ambient,
    this.next,
    this.service,
    this.readImage,
  });

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final enabled =
        TickerMode.valuesOf(context).enabled &&
        !BrowsingModeSettings.instance.lite;
    return LayoutBuilder(
      builder: (context, bounds) {
        final size = bounds.biggest;
        if (!enabled || !size.isFinite || size.isEmpty) return const SizedBox();
        return _Frame(
          key: ValueKey((info.item.type, info.item.id, size, dpr)),
          hero: this,
          size: size,
          dpr: dpr,
        );
      },
    );
  }
}

class _Frame extends StatefulWidget {
  final HeroBackdrop hero;
  final Size size;
  final double dpr;
  const _Frame({
    required super.key,
    required this.hero,
    required this.size,
    required this.dpr,
  });
  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  static final _limited = _memoryClass();
  static Future<bool> _memoryClass() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await const MethodChannel(
            'streamora/artwork',
          ).invokeMethod<bool>('limitedMemory') ??
          true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  TmdbArtworkService get service =>
      widget.hero.service ?? TmdbArtworkService.configured;
  late HeroSizing sizing;
  ui.Image? image, fill;
  late Size artwork;
  late BoxFit fit;
  Timer? preload;
  String? demand;
  bool get active => mounted && !BrowsingModeSettings.instance.lite;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  void release() {
    if (demand != null) ArtworkRepository.release(demand!, this);
    demand = null;
  }

  @override
  void dispose() {
    preload?.cancel();
    release();
    image?.dispose();
    fill?.dispose();
    super.dispose();
  }

  Future<ui.ImmutableBuffer> read(String url) async {
    final reader = widget.hero.readImage;
    if (reader != null) return reader(url);
    demand = url;
    ArtworkRepository.demand(url, this, ArtworkPriority.backdrop);
    try {
      final file = await ArtworkRepository.instance
          .getSingleFile(url)
          .timeout(const Duration(seconds: 5));
      return await ui.ImmutableBuffer.fromFilePath(file.path);
    } finally {
      release();
    }
  }

  Future<void> load() async {
    final info = widget.hero.info;
    final limited = await _limited;
    if (!active) return;
    sizing = HeroSizing(widget.size, widget.dpr, limited: limited);
    final art = await service
        .heroArtwork(info)
        .timeout(
          const Duration(seconds: 4),
          onTimeout: () => const HeroArtwork(),
        );
    for (final source in sizing.sources(info, art)) {
      if (!active) return;
      ui.ImmutableBuffer? bytes;
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      ui.Image? decoded, background;
      try {
        bytes = await read(source.url);
        if (!active) return;
        descriptor = await ui.ImageDescriptor.encoded(bytes);
        final size = Size(
          descriptor.width.toDouble(),
          descriptor.height.toDouble(),
        );
        if (!active) return;
        if (size.shortestSide < 32 ||
            (!source.poster &&
                (size.width <= size.height ||
                    size.width < 160 ||
                    size.height < 90))) {
          continue;
        }
        artwork = sizing.artwork(size);
        fit = source.poster ? BoxFit.contain : sizing.fit(size);
        codec = await descriptor.instantiateCodec(
          targetWidth: sizing.decodeWidth(size, poster: source.poster),
        );
        if (!active) return;
        decoded = (await codec.getNextFrame()).image;
        if (!active) return;
        if (fit == BoxFit.contain) {
          background = await blurredThumbnail(decoded);
          if (!active) return;
        }
        setState(() {
          image = decoded;
          fill = background;
        });
        decoded = background = null;
        preload = Timer(const Duration(milliseconds: 850), warmNext);
        return;
      } catch (_) {
        // A failed transport, header or frame advances to the next source.
      } finally {
        background?.dispose();
        decoded?.dispose();
        codec?.dispose();
        descriptor?.dispose();
        bytes?.dispose();
      }
    }
  }

  // One adjacent title, disk only. Do not fetch speculative originals.
  Future<void> warmNext() async {
    final item = widget.hero.next;
    if (!active ||
        item == null ||
        item.id == widget.hero.info.item.id ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final art = await service.heroArtwork(
      MediaDetails(item: item, synopsis: '', tmdbId: item.tmdbId),
    );
    if (!mounted ||
        !active ||
        art.paths.isEmpty ||
        sizing.variant == 'original' ||
        widget.hero.next?.id != item.id ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final url =
        'https://image.tmdb.org/t/p/${sizing.variant}${art.paths.first}';
    demand = url;
    ArtworkRepository.demand(url, this, ArtworkPriority.nearVisible);
    try {
      await ArtworkRepository.instance.getSingleFile(url);
    } catch (_) {
      // A speculative download must never change the visible hero.
    } finally {
      release();
    }
  }

  // Only the exceptional fallback needs a mask. Apply it to the fitted
  // pixels themselves so their internal edges dissolve into the thumbnail.
  Widget fittedImage(ui.Image source) {
    final fitted = applyBoxFit(
      BoxFit.contain,
      Size(source.width.toDouble(), source.height.toDouble()),
      artwork,
    ).destination;
    final spansHeight = fitted.width < artwork.width;
    return Align(
      alignment: Alignment.centerRight,
      child: SizedBox.fromSize(
        size: fitted,
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) =>
              (spansHeight
                      ? const LinearGradient(
                          colors: [Colors.transparent, Colors.white],
                          stops: [0, .24],
                        )
                      : const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.white,
                            Colors.white,
                            Colors.transparent,
                          ],
                          stops: [0, .18, .82, 1],
                        ))
                  .createShader(rect),
          child: RawImage(image: source, fit: BoxFit.contain),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = image;
    if (source == null) return const SizedBox();
    final base = context.skin.background;
    final clear = base.withValues(alpha: 0);
    final layers = Align(
      alignment: Alignment.centerRight,
      child: SizedBox.fromSize(
        size: artwork,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (fit == BoxFit.cover)
              RawImage(
                image: source,
                fit: BoxFit.cover,
                // Bias vertical cropping slightly toward faces.
                alignment: const Alignment(0, -.22),
              )
            else ...[
              RawImage(
                image: fill,
                fit: BoxFit.cover,
                color: const Color(0x66000000),
                colorBlendMode: BlendMode.srcOver,
              ),
              fittedImage(source),
            ],
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    base,
                    base.withValues(alpha: .82),
                    base.withValues(alpha: .32),
                    clear,
                  ],
                  stops: const [0, .21, .44, .64],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [clear, base.withValues(alpha: .26)],
                  stops: const [.72, 1],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final ambient = widget.hero.ambient;
    return ambient == null ? layers : AmbientSource(ambient, child: layers);
  }
}
