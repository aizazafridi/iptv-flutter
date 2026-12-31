import 'stremora_theme.dart';
import '../data/artwork_repository.dart';
import 'shared_artwork_image.dart';
import 'package:flutter/material.dart';
import '../data/tmdb_artwork_service.dart';
import '../domain/models.dart';

class EpisodeArtwork extends StatefulWidget {
  final MediaDetails info;
  final Episode episode;
  final Uri? backdrop;
  final TmdbArtworkService? service;
  final bool tablet;
  const EpisodeArtwork({
    super.key,
    required this.info,
    required this.episode,
    this.backdrop,
    this.service,
    this.tablet = false,
  });
  @override
  State<EpisodeArtwork> createState() => _EpisodeArtworkState();
}

class _EpisodeArtworkState extends State<EpisodeArtwork> {
  Future<Uri?>? still;
  @override
  void didUpdateWidget(covariant EpisodeArtwork old) {
    super.didUpdateWidget(old);
    if (old.info.item.id != widget.info.item.id ||
        old.episode.id != widget.episode.id ||
        old.service != widget.service) {
      still = null;
    }
  }

  Widget placeholder() => Builder(
    builder: (context) => ColoredBox(
      color: widget.tablet
          ? context.skin.placeholder
          : context.skin.panel(0xff151d28),
      child: widget.tablet
          ? null
          : Center(child: Icon(Icons.tv, color: context.skin.disabledText)),
    ),
  );
  Widget image(Uri uri, Widget Function() error) => SharedArtworkImage(
    kind: ArtworkKind.episode,
    reuseThumbnail: widget.tablet,
    imageUrl: uri.toString(),
    fit: BoxFit.cover,
    placeholder: (_, _) => placeholder(),
    errorWidget: (_, _, _) => error(),
  );
  Widget backdrop() => widget.backdrop == null
      ? placeholder()
      : image(widget.backdrop!, placeholder);
  Widget fallback() {
    return FutureBuilder<Uri?>(
      future: still ??= (widget.service ?? TmdbArtworkService.configured)
          .episodeStill(widget.info, widget.episode)
          .catchError((_) => null),
      builder: (_, snapshot) => snapshot.connectionState != ConnectionState.done
          ? placeholder()
          : snapshot.data == null
          ? backdrop()
          : image(snapshot.data!, backdrop),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.episode.artwork;
    if (provider == null ||
        (widget.tablet && provider == widget.info.backdrop)) {
      return fallback();
    }
    return image(provider, fallback);
  }
}
