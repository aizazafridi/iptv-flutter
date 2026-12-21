import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../data/artwork_repository.dart';
import '../data/continue_watching_sources.dart';
import '../data/tmdb_artwork_service.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'artwork_visibility.dart';
import 'catalog_background.dart';
import 'catalog_layout.dart';
import 'stremora_theme.dart';

String watchingTitle(ContentItem item) {
  var name = item.name.trim();
  // Strip only recognized provider labels. Preserve bare years and words
  // that could be part of a real title, e.g. "Johnny English".
  final prefix = RegExp(
    r'^(?:EN|ENG|HI|HIN|UR|URD|FR|ES|AR|4K|UHD|FHD|HD)\s*[:|]\s*',
  );
  final suffix = RegExp(
    r'\s*[\[(](?:19\d\d|20\d\d|4K|UHD|FHD|HD|SD|HEVC|HDR|x26[45]|dual audio|multi audio|web-dl|blu-?ray)[\])]\s*$',
    caseSensitive: false,
  );
  name = name.replaceFirst(prefix, '');
  while (name.isNotEmpty) {
    final cleaned = CatalogLabel.from(
      item,
      displayName: name,
    ).title.replaceFirst(suffix, '').trim();
    if (cleaned == name) break;
    name = cleaned;
  }
  return name.isEmpty ? item.name : name;
}

class ContinueWatchingArtwork extends StatefulWidget {
  final ContentItem item;
  final Episode? episode;
  final IptvProvider? provider;
  final TmdbArtworkService? service;
  final ValueChanged<Future<Object?>>? onInitialLoad;
  final Future<ui.ImmutableBuffer> Function(String)? readImage;
  const ContinueWatchingArtwork({
    super.key,
    required this.item,
    this.episode,
    this.provider,
    this.service,
    this.onInitialLoad,
    this.readImage,
  });
  @override
  State<ContinueWatchingArtwork> createState() =>
      _ContinueWatchingArtworkState();
}

class _ContinueWatchingArtworkState extends State<ContinueWatchingArtwork> {
  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: ColoredBox(
      color: context.skin.canvas(0xff101722),
      child: ArtworkVisibility(
        builder: (context, visible) {
          if (!visible || !TickerMode.valuesOf(context).enabled) {
            return const SizedBox();
          }
          final item = widget.item, episode = widget.episode;
          final dpr = MediaQuery.devicePixelRatioOf(context);
          return LayoutBuilder(
            builder: (context, bounds) {
              final pixels = (bounds.maxWidth * dpr).ceil().clamp(1, 780);
              return _Frame(
                key: ValueKey((
                  widget.provider,
                  widget.service,
                  item.type,
                  item.id,
                  item.name,
                  item.tmdbId,
                  item.artwork,
                  episode?.id,
                  episode?.season,
                  episode?.number,
                  episode?.artwork,
                  pixels,
                )),
                card: widget,
                pixels: pixels,
              );
            },
          );
        },
      ),
    ),
  );
}

class _Frame extends StatefulWidget {
  final ContinueWatchingArtwork card;
  final int pixels;
  const _Frame({required super.key, required this.card, required this.pixels});
  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  String? demand;
  ui.Image? image, fill;
  bool finished = false;

  @override
  void initState() {
    super.initState();
    final request = load();
    widget.card.onInitialLoad?.call(request);
  }

  void release() {
    if (demand != null) ArtworkRepository.release(demand!, this);
    demand = null;
  }

  @override
  void dispose() {
    release();
    image?.dispose();
    fill?.dispose();
    super.dispose();
  }

  Future<ui.ImmutableBuffer> read(String url) async {
    final reader = widget.card.readImage;
    if (reader != null) return reader(url);
    demand = url;
    ArtworkRepository.demand(url, this, ArtworkPriority.visible);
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
    final card = widget.card;
    final options = ContinueWatchingSources(
      item: card.item,
      episode: card.episode,
      provider: card.provider,
      title: watchingTitle(card.item),
      pixels: widget.pixels,
      service: card.service ?? TmdbArtworkService.configured,
      active: () => mounted,
    );
    ui.Image? poster;
    try {
      await for (final url in options.candidates()) {
        if (!mounted) return;
        ui.ImmutableBuffer? bytes;
        ui.ImageDescriptor? descriptor;
        ui.Codec? codec;
        try {
          bytes = await read(url);
          if (!mounted) return;
          descriptor = await ui.ImageDescriptor.encoded(bytes);
          if (!mounted) return;
          final w = descriptor.width, h = descriptor.height;
          if (w < 16 || h < 16) continue;
          final landscape = w > h;
          if (!landscape && poster != null) continue;
          final width = landscape
              ? widget.pixels
              : (widget.pixels * 9 / 16 * w / h).ceil();
          codec = await descriptor.instantiateCodec(
            targetWidth: width.clamp(1, w),
          );
          if (!mounted) return;
          final frame = (await codec.getNextFrame()).image;
          if (!mounted) {
            frame.dispose();
            return;
          }
          if (landscape) {
            image = frame;
            return;
          }
          // Hold a small portrait only until all landscape options are exhausted.
          poster = frame;
        } catch (_) {
          // Invalid URL, unavailable host, corrupt bytes or unsupported codec.
        } finally {
          codec?.dispose();
          descriptor?.dispose();
          bytes?.dispose();
        }
      }
    } catch (_) {
      // A late metadata failure should still show a previously decoded poster.
    } finally {
      if (mounted && image == null && poster != null) {
        image = poster;
        poster = null;
        try {
          final background = await blurredThumbnail(image!);
          if (mounted) {
            fill = background;
          } else {
            background.dispose();
          }
        } catch (_) {
          // The fitted poster remains usable without its background.
        }
      }
      poster?.dispose();
      if (mounted) setState(() => finished = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!finished) return const SizedBox();
    final source = image;
    if (source == null) {
      return Center(
        child: Icon(Icons.movie_outlined, color: context.skin.disabledText),
      );
    }
    if (source.width > source.height) {
      return RawImage(
        image: source,
        fit: BoxFit.cover,
        alignment: Alignment.center,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        if (fill != null)
          RawImage(
            image: fill,
            fit: BoxFit.cover,
            color: const Color(0x77000000),
            colorBlendMode: BlendMode.srcOver,
          ),
        Center(
          child: AspectRatio(
            aspectRatio: source.width / source.height,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                colors: [
                  Colors.transparent,
                  Colors.white,
                  Colors.white,
                  Colors.transparent,
                ],
                stops: [0, .08, .92, 1],
              ).createShader(rect),
              child: RawImage(image: source, fit: BoxFit.contain),
            ),
          ),
        ),
      ],
    );
  }
}
