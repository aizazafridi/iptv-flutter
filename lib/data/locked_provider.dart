import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import '../application/category_locks.dart';

/// Enforces locks in the API boundary, including search and playback entry points.
class LockedProvider
    implements
        IptvProvider,
        StartupCatalogProvider,
        EpgProvider,
        CatchUpProvider,
        StreamLimitProvider {
  @override
  int? get maxConcurrentStreams => delegate is StreamLimitProvider
      ? (delegate as StreamLimitProvider).maxConcurrentStreams
      : null;
  final IptvProvider delegate;
  final CategoryLocks locks;
  final Map<ContentType, Future<List<ContentItem>>> _catalogs = {};
  LockedProvider(this.delegate, this.locks);
  @override
  String get displayName => delegate.displayName;
  @override
  Set<ContentType> get supportedTypes => delegate.supportedTypes;
  @override
  Future<Account> connect() async {
    await locks.load();
    return delegate.connect();
  }

  @override
  Future<List<Category>> getCategories(ContentType type) async {
    await locks.load();
    return (await delegate.getCategories(type))
        .where(
          (category) =>
              !locks.hidden(category) && locks.allowsCategory(category),
        )
        .toList();
  }

  @override
  Future<List<ContentItem>> getItems(Category category) async {
    await locks.load();
    if (!locks.allowsCategory(category) ||
        (locks.isLocked(category) && !locks.visitingCategory(category)) ||
        locks.hidden(category)) {
      throw const ProviderException(
        'This category is locked. Enter its password to access it.',
      );
    }
    return (await delegate.getItems(
      category,
    )).where((item) => !locks.titleHidden(item)).toList();
  }

  @override
  Future<List<ContentItem>> getAllItems(ContentType type) async =>
      locks.visibleItems(await delegate.getAllItems(type));
  @override
  Future<List<ContentItem>> startupCatalog(
    ContentType type,
    Duration budget,
  ) async {
    final raw = delegate;
    if (raw is! StartupCatalogProvider) return getAllItems(type);
    final rows = await (raw as StartupCatalogProvider).startupCatalog(
      type,
      budget,
    );
    return locks.visibleItems(rows);
  }

  Future<List<ContentItem>> visibleSavedItems(
    List<ContentItem> items, {
    bool excludeConfiguredLocks = false,
  }) async {
    await locks.load();
    final resolved = <ContentItem>[];
    final unavailable = <ContentType>{};
    for (final item in items) {
      var categoryId = item.categoryId;
      if (categoryId == null &&
          (locks.hasLocks(item.type) ||
              locks.hasHidden(item.type) ||
              locks.kidsProfile)) {
        if (unavailable.contains(item.type)) continue;
        try {
          final catalog = await _catalogs.putIfAbsent(
            item.type,
            () => delegate.getAllItems(item.type),
          );
          categoryId = catalog
              .where((entry) => entry.id == item.id)
              .firstOrNull
              ?.categoryId;
        } catch (_) {
          _catalogs.remove(item.type);
          unavailable.add(item.type);
          continue;
        }
        if (categoryId == null) continue;
      }
      resolved.add(
        ContentItem(
          id: item.id,
          name: item.name,
          type: item.type,
          artwork: item.artwork,
          extension: item.extension,
          addedAt: item.addedAt,
          categoryId: categoryId,
        ),
      );
    }
    return locks.visibleItems(
      resolved,
      excludeConfiguredLocks: excludeConfiguredLocks,
    );
  }

  Future<void> _checkItem(ContentItem item) async {
    await locks.load();
    if (!locks.allowsItem(item)) {
      throw const ProviderException(
        'This title is not allowed in this Kids profile.',
      );
    }
    if (locks.titleHidden(item)) {
      throw const ProviderException('This title is hidden.');
    }
    if (locks.titleLocked(item) && !locks.visitingItem(item)) {
      throw const ProviderException('This title is PIN protected.');
    }
    if (item.categoryId != null &&
        locks.hidden(Category(item.categoryId!, '', item.type))) {
      throw const ProviderException('This category is hidden.');
    }
    if (item.categoryId == null &&
        !locks.hasLocks(item.type) &&
        !locks.hasHidden(item.type)) {
      return;
    }
    var categoryId = item.categoryId;
    if (categoryId == null) {
      final catalog = await delegate.getAllItems(item.type);
      categoryId = catalog
          .where((entry) => entry.id == item.id)
          .firstOrNull
          ?.categoryId;
    }
    final category = Category(categoryId ?? '', '', item.type);
    if (categoryId == null ||
        (locks.isLocked(category) &&
            !locks.visitingCategory(category) &&
            !locks.visitingItem(item)) ||
        locks.hidden(category)) {
      throw const ProviderException(
        'This title belongs to a locked category. Unlock the category first.',
      );
    }
  }

  @override
  Future<MediaDetails> getMovieDetails(ContentItem movie) async {
    await _checkItem(movie);
    return delegate.getMovieDetails(movie);
  }

  @override
  Future<SeriesDetails> getSeriesDetails(ContentItem series) async {
    await _checkItem(series);
    return delegate.getSeriesDetails(series);
  }

  @override
  Future<PlaybackSource> resolvePlayback(
    ContentItem item, {
    Episode? episode,
  }) async {
    await _checkItem(item);
    return delegate.resolvePlayback(item, episode: episode);
  }

  @override
  Future<List<EpgProgramme>> getEpg(ContentItem channel) async {
    await _checkItem(channel);
    final provider = delegate;
    if (provider is! EpgProvider) return [];
    return (provider as EpgProvider).getEpg(channel);
  }

  @override
  Future<bool> supportsCatchUp(ContentItem channel) async {
    await _checkItem(channel);
    final provider = delegate;
    return provider is CatchUpProvider
        ? (provider as CatchUpProvider).supportsCatchUp(channel)
        : false;
  }

  @override
  Future<List<EpgProgramme>> getCatchUp(ContentItem channel) async {
    await _checkItem(channel);
    final provider = delegate;
    return provider is CatchUpProvider
        ? (provider as CatchUpProvider).getCatchUp(channel)
        : [];
  }

  @override
  Future<PlaybackSource> resolveCatchUp(
    ContentItem channel,
    EpgProgramme programme,
  ) async {
    await _checkItem(channel);
    final provider = delegate;
    if (provider is! CatchUpProvider) {
      throw const ProviderException(
        'Catch-up is not supported by this provider.',
      );
    }
    return (provider as CatchUpProvider).resolveCatchUp(channel, programme);
  }

  @override
  void dispose() => delegate.dispose();
}
