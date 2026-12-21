import 'dart:async';
import '../application/recent_catalog_cache.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'artwork_repository.dart';
import 'bounded_cache.dart';
import 'tmdb_artwork_service.dart';

typedef _Details = ({MediaDetails info, Episode? episode});
typedef _Key = (ContentType, String, String?);

/// Only the watched episode is retained. History and playback identities stay
/// untouched, and two different providers never share recovered metadata.
class ContinueWatchingSources {
  static final _saved = Expando<BoundedCache<_Key, Future<_Details>>>();
  static final _queue = ArtworkQueue(foregroundLimit: 2);
  final IptvProvider? provider;
  final ContentItem item;
  final Episode? episode;
  final TmdbArtworkService service;
  final String title;
  final int pixels;
  final bool Function() active;
  ContinueWatchingSources({
    required this.item,
    required this.title,
    required this.pixels,
    required this.service,
    required this.active,
    this.episode,
    this.provider,
  });

  Future<_Details?> _details() async {
    final p = provider;
    if (p == null || !active()) return null;
    final cache = _saved[p] ??= BoundedCache(32);
    final key = (item.type, item.id, episode?.id);
    try {
      return await (cache[key] ??= _queue.run<_Details>(
        '${identityHashCode(p)}:$key',
        () async {
          if (item.type == ContentType.movies) {
            return (
              info: await p
                  .getMovieDetails(item)
                  .timeout(const Duration(seconds: 4)),
              episode: null,
            );
          }
          final series = await p
              .getSeriesDetails(item)
              .timeout(const Duration(seconds: 4));
          final watched = episode;
          final match = watched == null
              ? null
              : series.episodes.where((e) => e.id == watched.id).firstOrNull ??
                    series.episodes
                        .where(
                          (e) =>
                              watched.number > 0 &&
                              e.season == watched.season &&
                              e.number == watched.number,
                        )
                        .firstOrNull;
          return (info: series.details, episode: match);
        },
        wanted: active,
        priority: () => ArtworkPriority.visible,
      )).timeout(const Duration(seconds: 4));
    } catch (_) {
      cache.remove(key);
      return null;
    }
  }

  String? thumbnail(Uri? uri, {bool still = false, bool poster = false}) {
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      return null;
    }
    if (uri.host != 'image.tmdb.org' || uri.hasQuery) return uri.toString();
    final size = still
        ? (pixels <= 185 ? 'w185' : 'w300')
        : poster
        ? (pixels <= 300 ? 'w185' : 'w342')
        : pixels <= 300
        ? 'w300'
        : 'w780';
    return uri
        .replace(
          path: uri.path.replaceFirst(
            RegExp(r'^/t/p/(original|w\d+|h\d+)/'),
            '/t/p/$size/',
          ),
        )
        .toString();
  }

  /// Advance only when the preceding candidate was missing or failed to decode.
  Stream<String> candidates() async* {
    final seen = <String>{};
    final p = provider;
    final recent = p == null
        ? null
        : RecentCatalogCache.ready(
            p,
            item.type,
          )?.where((row) => row.id == item.id).firstOrNull;
    final id = (item.tmdbId ?? 0) > 0 ? item.tmdbId : recent?.tmdbId;
    final needsDetails =
        id == null ||
        id <= 0 ||
        (episode != null && (episode!.number <= 0 || episode!.season < 0));
    final recovered = needsDetails ? await _details() : null;
    if (!active()) return;
    final metadata = recovered?.info;
    final watched =
        episode != null && episode!.number > 0 && episode!.season >= 0
        ? episode
        : recovered?.episode ?? episode;
    final year = item.releaseYear ?? recent?.releaseYear;
    final info = MediaDetails(
      item: ContentItem(id: item.id, name: title, type: item.type),
      synopsis: '',
      tmdbId: metadata?.tmdbId ?? metadata?.item.tmdbId ?? id,
      releaseDate: metadata?.releaseDate.isNotEmpty == true
          ? metadata!.releaseDate
          : year?.toString() ??
                service.client.year(MediaDetails(item: item, synopsis: '')) ??
                '',
    );
    if (item.type == ContentType.series &&
        watched != null &&
        watched.season >= 0 &&
        watched.number > 0) {
      try {
        final still = await service
            .episodeStill(info, watched)
            .timeout(const Duration(seconds: 4));
        final url = thumbnail(still, still: true);
        if (url != null && seen.add(url)) yield url;
      } catch (_) {
        // A missing season is independent of the series artwork.
      }
    }
    if (!active()) return;
    final art = await service
        .heroArtwork(info)
        .timeout(
          const Duration(seconds: 4),
          onTimeout: () => const HeroArtwork(),
        );
    for (final path in art.paths) {
      final url = thumbnail(Uri.https('image.tmdb.org', '/t/p/w780$path'));
      if (url != null && seen.add(url)) yield url;
    }
    if (!active()) return;
    final cached = thumbnail(await service.cachedBackdrop(item));
    if (cached != null && seen.add(cached)) yield cached;
    if (!active()) return;
    final fallback = needsDetails ? recovered : await _details();
    final details = fallback?.info;
    for (final uri in [
      if (item.type == ContentType.series) ...[
        fallback?.episode?.artwork,
        episode?.artwork,
      ],
      details?.backdrop,
      details?.artwork,
      details?.item.artwork,
      recent?.artwork,
      item.artwork,
    ]) {
      final url = thumbnail(
        uri,
        still: uri == episode?.artwork || uri == fallback?.episode?.artwork,
      );
      if (url != null && seen.add(url)) yield url;
    }
    if (!active()) return;
    if (art.poster != null) {
      final poster = thumbnail(
        Uri.https('image.tmdb.org', '/t/p/w342${art.poster}'),
        poster: true,
      );
      if (poster != null && seen.add(poster)) yield poster;
    }
    if (!active()) return;
    final cachedPoster = thumbnail(
      await service.cachedPoster(item),
      poster: true,
    );
    if (cachedPoster != null && seen.add(cachedPoster)) yield cachedPoster;
  }
}
