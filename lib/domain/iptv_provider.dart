import 'models.dart';

/// Optional capability, keeping alternative IPTV integrations independent.
abstract interface class EpgProvider {
  Future<List<EpgProgramme>> getEpg(ContentItem channel);
}

/// UI and application services depend on this contract, never provider JSON.
abstract interface class IptvProvider {
  String get displayName;
  Set<ContentType> get supportedTypes;
  Future<Account> connect();
  Future<List<Category>> getCategories(ContentType type);
  Future<List<ContentItem>> getItems(Category category);

  /// Return the full catalog for cross-category search.
  Future<List<ContentItem>> getAllItems(ContentType type);
  Future<MediaDetails> getMovieDetails(ContentItem movie);
  Future<SeriesDetails> getSeriesDetails(ContentItem series);
  Future<PlaybackSource> resolvePlayback(ContentItem item, {Episode? episode});
  void dispose();
}

/// Providers that can stop a speculative full feed at the profile deadline.
abstract interface class StartupCatalogProvider {
  Future<List<ContentItem>> startupCatalog(ContentType type, Duration budget);
}

/// Only these immutable-by-convention IDs cross the feed worker boundary.
typedef RecentVisibility = ({
  Set<String> excludedTitles,
  Set<String> excludedCategories,
  Set<String>? allowedCategories,
  bool requireCategory,
});

abstract interface class RecentFeedProvider {
  Future<List<ContentItem>> recentFeed(
    ContentType type,
    Duration budget,
    RecentVisibility visibility,
  );
}

/// Optional archive capability; other provider implementations remain independent.
abstract interface class CatchUpProvider {
  Future<bool> supportsCatchUp(ContentItem channel);
  Future<List<EpgProgramme>> getCatchUp(ContentItem channel);
  Future<PlaybackSource> resolveCatchUp(
    ContentItem channel,
    EpgProgramme programme,
  );
}

/// Provider-advertised simultaneous stream limit. Null means unknown/unlimited.
abstract interface class StreamLimitProvider {
  int? get maxConcurrentStreams;
}
