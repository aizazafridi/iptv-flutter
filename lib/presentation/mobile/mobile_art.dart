import 'package:flutter/material.dart';
import '../../domain/models.dart';
import '../../domain/iptv_provider.dart';
import '../../data/artwork_repository.dart';
import '../../data/tmdb_artwork_service.dart';
import '../../application/watch_history.dart';
import '../shared_artwork_image.dart';
import '../catalog_poster_artwork.dart';
import '../continue_watching_artwork.dart';
import '../stremora_theme.dart';
import 'mobile_layout.dart';

class MobileCard extends StatelessWidget {
  final IptvProvider provider;
  final ContentItem item;
  final WatchEntry? entry;
  final bool compactChannel;
  final VoidCallback tap, menu;
  const MobileCard({
    super.key,
    required this.provider,
    required this.item,
    this.entry,
    this.compactChannel = false,
    required this.tap,
    required this.menu,
  });
  @override
  Widget build(BuildContext context) {
    final e = entry;
    return LayoutBuilder(
      builder: (context, b) {
        final live = item.type == ContentType.live;
        return InkWell(
          onTap: tap,
          onLongPress: menu,
          borderRadius: BorderRadius.circular(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(context.skin.radius(9)),
                child: AspectRatio(
                  aspectRatio: compactChannel
                      ? 1
                      : e == null
                      ? 2 / 3
                      : 16 / 9,
                  child: ColoredBox(
                    color: context.skin.panel(0xff171f2b),
                    child: e != null
                        ? ContinueWatchingArtwork(
                            item: item,
                            episode: e.episode,
                            provider: provider,
                          )
                        : live
                        ? Center(
                            child: item.artwork == null
                                ? const Icon(Icons.live_tv)
                                : SharedArtworkImage(
                                    imageUrl: item.artwork.toString(),
                                    fit: BoxFit.contain,
                                  ),
                          )
                        : CatalogPosterArtwork(
                            provider: provider,
                            item: item,
                            posterPixels:
                                (b.maxWidth *
                                        MediaQuery.devicePixelRatioOf(context))
                                    .ceil(),
                          ),
                  ),
                ),
              ),
              if (e != null)
                LinearProgressIndicator(
                  minHeight: 3,
                  color: context.skin.accent,
                  value: e.duration.inSeconds <= 0
                      ? 0
                      : (e.position.inSeconds / e.duration.inSeconds).clamp(
                          0,
                          1,
                        ),
                ),
              const SizedBox(height: 5),
              Text(
                live ? item.name : watchingTitle(item),
                maxLines: e == null ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: MobileLayout.titleSize,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
              if (e != null)
                Text(
                  [
                    if (e.episode != null)
                      'S${e.episode!.season} E${e.episode!.number}',
                    e.remainingLabel,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.skin.secondaryText,
                    fontSize: 12,
                    height: 1.25,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class MobileHero extends StatefulWidget {
  final MediaDetails info;
  final VoidCallback? play, details;
  final bool resume, separateTitle;
  final Uri? logo;
  const MobileHero({
    super.key,
    required this.info,
    this.play,
    this.details,
    this.logo,
    this.resume = false,
    this.separateTitle = false,
  });
  @override
  State<MobileHero> createState() => _MobileHeroState();
}

class _MobileHeroState extends State<MobileHero> {
  late final art = load();
  Future<(Uri?, Uri?)> load() async {
    final service = TmdbArtworkService.configured;
    final info = widget.info;
    final rows = await Future.wait([
      service.detailsBackdrop(info).catchError((_) => null),
      widget.logo != null
          ? Future.value(widget.logo)
          : service.titleLogo(info).catchError((_) => null),
    ]);
    return (rows.first, rows.last);
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final media = MediaQuery.of(context);
    final rating = double.tryParse(info.rating) ?? info.item.rating ?? 0;
    final meta = [
      if (info.item.releaseYear != null)
        info.item.releaseYear.toString()
      else if (info.releaseDate.length >= 4)
        info.releaseDate.substring(0, 4),
      if (info.genre.trim().isNotEmpty) info.genre,
      if (rating >= .05 && rating <= 10) '★ ${rating.toStringAsFixed(1)}',
    ].join(' · ');
    final title = Text(
      watchingTitle(info.item),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontWeight: FontWeight.bold,
        color: Colors.white,
        fontSize: 23,
        height: 1.12,
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final l = MobileLayout(media, width: bounds.maxWidth);
        final cinema = l.expanded && bounds.maxWidth > l.hero * 1.85;
        return FutureBuilder(
          future: art,
          builder: (context, s) {
            final image = s.data?.$1 ?? info.backdrop;
            final logo = s.data?.$2 ?? widget.logo;
            final poster = info.artwork ?? info.item.artwork;
            Widget fallback() => poster == null
                ? const Center(
                    child: Icon(
                      Icons.movie_outlined,
                      size: 48,
                      color: Colors.white38,
                    ),
                  )
                : SharedArtworkImage(
                    imageUrl: poster.toString(),
                    fit: BoxFit.contain,
                    posterPixels: 420,
                    alignment: Alignment.topCenter,
                  );
            return Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(
                    color: l.expanded
                        ? context.skin.surface
                        : const Color(0xff121720),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FractionallySizedBox(
                        widthFactor: cinema ? .74 : 1,
                        heightFactor: 1,
                        child: image == null
                            ? fallback()
                            : SharedArtworkImage(
                                imageUrl: image.toString(),
                                kind: ArtworkKind.backdrop,
                                fit: BoxFit.cover,
                                alignment: const Alignment(0, -.35),
                                errorWidget: (_, _, _) => fallback(),
                              ),
                      ),
                    ),
                  ),
                ),
                if (cinema)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            context.skin.surface,
                            context.skin.surface.withValues(alpha: 0),
                          ],
                          stops: const [.265, .72],
                        ),
                      ),
                    ),
                  ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Color(0x88000000),
                          Color(0xf5000000),
                        ],
                        stops: [.08, .55, 1],
                      ),
                    ),
                  ),
                ),
                Container(
                  constraints: BoxConstraints(minHeight: l.hero),
                  width: double.infinity,
                  padding: EdgeInsets.fromLTRB(
                    l.pad,
                    widget.details != null && l.expanded ? 16 : 64,
                    cinema ? bounds.maxWidth * .44 : l.pad,
                    16,
                  ),
                  alignment: Alignment.bottomLeft,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (logo != null)
                        Semantics(
                          label: info.item.name,
                          child: SharedArtworkImage(
                            imageUrl: logo.toString(),
                            kind: ArtworkKind.logo,
                            height: 46,
                            width: 240,
                            fit: BoxFit.contain,
                            alignment: Alignment.centerLeft,
                            placeholder: (_, _) => title,
                            errorWidget: (_, _, _) => title,
                          ),
                        )
                      else if (!widget.separateTitle)
                        title,
                      if (meta.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
                            meta,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      if (widget.details != null &&
                          info.synopsis.isNotEmpty &&
                          (!l.expanded ||
                              (l.hero >= 275 && l.text.scale(14) <= 18)))
                        Text(
                          info.synopsis,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      if (widget.details != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Wrap(
                            spacing: 10,
                            children: [
                              FilledButton.icon(
                                onPressed: widget.play,
                                icon: const Icon(Icons.play_arrow),
                                label: Text(widget.resume ? 'Resume' : 'Play'),
                              ),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  backgroundColor: Colors.white12,
                                ),
                                onPressed: widget.details,
                                icon: const Icon(Icons.info_outline),
                                label: const Text('Details'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
