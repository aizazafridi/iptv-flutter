import 'stremora_theme.dart';
import '../data/artwork_repository.dart';
import 'shared_artwork_image.dart';
import 'package:flutter/material.dart';
import '../data/tmdb_artwork_service.dart';
import '../domain/models.dart';

class ContinueWatchingArtwork extends StatefulWidget {
  final ContentItem item;
  final TmdbArtworkService? service;
  final ValueChanged<Future<Object?>>? onInitialLoad;
  const ContinueWatchingArtwork({
    super.key,
    required this.item,
    this.service,
    this.onInitialLoad,
  });
  @override
  State<ContinueWatchingArtwork> createState() =>
      _ContinueWatchingArtworkState();
}

class _ContinueWatchingArtworkState extends State<ContinueWatchingArtwork> {
  late Future<Uri?> backdrop = load();
  @override
  void initState() {
    super.initState();
    widget.onInitialLoad?.call(backdrop);
  }

  Future<Uri?> load() =>
      (widget.service ?? TmdbArtworkService.configured).backdrop(widget.item);
  @override
  void didUpdateWidget(covariant ContinueWatchingArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.type != widget.item.type ||
        oldWidget.item.name != widget.item.name ||
        oldWidget.service != widget.service) {
      backdrop = load();
    }
  }

  Widget poster() => Builder(
    builder: (context) => ColoredBox(
      color: context.skin.canvas(0xff101722),
      child: widget.item.artwork == null
          ? Center(
              child: Icon(
                Icons.movie_outlined,
                color: context.skin.disabledText,
              ),
            )
          : SharedArtworkImage(
              kind: ArtworkKind.episode,
              imageUrl: widget.item.artwork.toString(),
              fit: BoxFit.cover,
              errorWidget: (context, _, _) => Center(
                child: Icon(
                  Icons.movie_outlined,
                  color: context.skin.disabledText,
                ),
              ),
            ),
    ),
  );
  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: FutureBuilder<Uri?>(
      future: backdrop,
      builder: (context, snapshot) {
        final uri = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done) {
          return ColoredBox(color: context.skin.canvas(0xff101722));
        }
        if (uri == null) return poster();
        return SharedArtworkImage(
          kind: ArtworkKind.episode,
          imageUrl: uri.toString(),
          fit: BoxFit.cover,
          placeholder: (context, _) =>
              ColoredBox(color: context.skin.canvas(0xff101722)),
          errorWidget: (_, _, _) => poster(),
        );
      },
    ),
  );
}
