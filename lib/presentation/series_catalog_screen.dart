import '../core/device/device_classifier.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'catalog_background.dart';
import 'hero_backdrop.dart';
import 'stremora_theme.dart';
import 'catalog_layout.dart';
import 'poster_focus_preview.dart';
import 'artwork_retry.dart';
import '../data/locked_provider.dart';
import '../data/artwork_repository.dart';
import 'shared_artwork_image.dart';
import 'history_removal.dart';
import '../application/browsing_mode.dart';
import 'lite_media_list.dart';
import 'catalog_categories_drawer.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../application/category_locks.dart';
import '../application/recent_catalog_cache.dart';
import '../application/recent_items.dart';
import '../application/watch_history.dart';
import '../application/my_list.dart';
import '../data/tmdb_artwork_service.dart';
import '../data/tmdb_cast_service.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'activation_text_field.dart';
import 'catalog_poster_artwork.dart';
import 'continue_watching_artwork.dart';
import 'details_screen.dart';
import 'media_horizontal_rail.dart';
import 'search_screen.dart';
import 'smooth_page_route.dart';
import 'title_access.dart';

/// Embedded in the existing dashboard so its navigation rail stays available.
class SeriesCatalogScreen extends StatefulWidget {
  final bool active;
  final ContentType type;
  final IptvProvider provider;
  final VoidCallback onNavigation, onSettings;
  final List<Widget> headerActions;
  const SeriesCatalogScreen({
    super.key,
    required this.provider,
    this.type = ContentType.series,
    this.active = true,
    required this.onNavigation,
    required this.onSettings,
    this.headerActions = const [],
  });
  @override
  State<SeriesCatalogScreen> createState() => SeriesCatalogScreenState();
}

class SeriesCatalogScreenState extends State<SeriesCatalogScreen> {
  bool get movies => widget.type == ContentType.movies;
  String get catalogName => movies ? 'Movies' : 'Series';
  String get catalogLower => movies ? 'movies' : 'series';
  late final history = WatchHistory.forProvider(widget.provider);
  late final myList = MyList.forProvider(widget.provider);
  List<ContentItem> savedTitles = [];
  int savedRevision = 0;
  late final locks = CategoryLocks.forProvider(widget.provider);
  final posterPreview = PosterPreviewController();
  final page = ScrollController();
  final gridScroll = ScrollController();
  final gridSelected = FocusNode(debugLabel: 'catalog restored title');
  bool restoreGridSelection = false, restoreLiteSelection = false;
  String? restoredGridTitle;
  final gridQueryController = TextEditingController();
  final categoriesFocus = FocusNode(debugLabel: 'catalog categories');
  final searchFocus = FocusNode(debugLabel: 'series catalog search');
  final detailsFocus = FocusNode(debugLabel: 'series featured details');
  final gridSearch = FocusNode(debugLabel: 'series grid search');
  final gridSortMenu = GlobalKey<PopupMenuButtonState<String>>();
  final gridSort = FocusNode(debugLabel: 'catalog grid sort');
  final gridCatalog = FocusNode(debugLabel: 'catalog grid catalog');
  final footerFocus = FocusNode(debugLabel: 'series catalog all series');
  bool focusOnReady = false;
  final gridFirst = FocusNode(debugLabel: 'series grid first poster');
  final gridNodes = <String, FocusNode>{};
  int gridNavigation = 0;
  final categoryData = <String, Future<List<ContentItem>>>{};
  final detailData = <String, Future<SeriesDetails>>{};
  final _rowKeys = <String, GlobalKey<_CatalogSectionState>>{};
  final emptyRows = <String>{};
  List<Category> categories = [];
  VoidCallback? endCategoryVisit;

  @override
  void didUpdateWidget(SeriesCatalogScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The dashboard keeps inactive tabs mounted in an IndexedStack.
    if (oldWidget.active &&
        !widget.active &&
        filter != null &&
        locks.configured(Category(filter!, '', widget.type))) {
      leaveCategory();
      grid = false;
      filter = null;
      gridItems = null;
      selectedTitle = null;
      query = '';
      gridQueryController.clear();
    }
  }

  void leaveCategory() {
    endCategoryVisit?.call();
    endCategoryVisit = null;
    if (filter != null) categoryData.remove('grid:$filter');
  }

  // Only explicit category visits may show protected entries. Featured
  // previews and shared rails always use the restricted catalogue.
  Future<List<ContentItem>> gridCategory(String id) {
    final category = categories.firstWhere((c) => c.id == id);
    if (locks.configured(category) && !locks.visitingCategory(category)) {
      return Future.value([]);
    }
    if (!locks.configured(category) && !locks.hasProtectedTitles(widget.type)) {
      return loadCategory(category);
    }
    return categoryData.putIfAbsent('grid:$id', () async {
      try {
        final rows = await widget.provider.getItems(category);
        final seen = <String>{};
        return rows
            .where(
              (item) =>
                  item.type == widget.type &&
                  locks.allowsItem(item) &&
                  !locks.titleHidden(item) &&
                  (item.categoryId == null || item.categoryId == id) &&
                  seen.add(item.id),
            )
            .toList();
      } catch (_) {
        categoryData.remove('grid:$id');
        rethrow;
      }
    });
  }

  List<ContentItem> seed = [];
  List<ContentItem> topRated = [];
  List<WatchEntry> watching = [];
  final ambient = AmbientArtwork();
  ContentItem? featured;
  Timer? featuredTimer;
  Timer? featuredFocusTimer;

  ContentItem? adjacent;
  void focusTitle(ContentItem item, [ContentItem? next]) {
    selectedTitle = item.id;
    if (grid || BrowsingModeSettings.instance.lite) return;
    featuredFocusTimer?.cancel();
    featuredFocusTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted &&
          !grid &&
          selectedTitle == item.id &&
          featured?.id != item.id) {
        setState(() {
          featured = item;
          adjacent = next;
        });
      }
    });
  }

  bool loading = true, failed = false, grid = false;
  String? filter;
  String? viewAllOrigin;
  String liteSection = 'all';
  String? selectedTitle;
  Timer? liteSearchDelay;
  final categoryOrder = CategoryOrder();
  String query = '', sort = 'date';
  Future<List<ContentItem>>? gridItems;
  int generation = 0;
  late CatalogLayout layout;
  bool? television;
  Future<void> detectTelevision() async {
    try {
      final tv = await DeviceClassifier.tvCapability();
      if (mounted && tv != null) setState(() => television = tv);
    } on PlatformException {
      // Keep the viewport fallback if device identification is unavailable.
    } on MissingPluginException {
      // No platform bridge in widget tests.
    }
  }

  GlobalKey<_CatalogSectionState> _rowKey(String id) =>
      _rowKeys.putIfAbsent(id, () => GlobalKey<_CatalogSectionState>());
  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(detectTelevision());
    }
    ArtworkMetrics.record('catalog_open', values: {'type': widget.type.name});
    BrowsingModeSettings.instance.addListener(modeChanged);
    history.addListener(historyChanged);
    myList.addListener(myListChanged);
    locks.addListener(restrictionsChanged);
    unawaited(load());
    startFeaturedRotation();
  }

  void startFeaturedRotation() {
    featuredTimer?.cancel();
    if (BrowsingModeSettings.instance.lite) return;
    featuredTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted ||
          loading ||
          (selectedTitle != null) ||
          BrowsingModeSettings.instance.lite ||
          grid ||
          watching.length < 2 ||
          !TickerMode.valuesOf(context).enabled ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final index = watching.indexWhere(
        (entry) => entry.item.id == featured?.id,
      );
      setState(() {
        featured = watching[(index + 1) % watching.length].item;
        adjacent = watching[(index + 2) % watching.length].item;
      });
    });
  }

  @override
  void dispose() {
    leaveCategory();
    featuredFocusTimer?.cancel();
    ambient.dispose();
    posterPreview.dispose();
    liteSearchDelay?.cancel();
    BrowsingModeSettings.instance.removeListener(modeChanged);
    featuredTimer?.cancel();
    history.removeListener(historyChanged);
    myList.removeListener(myListChanged);
    locks.removeListener(restrictionsChanged);
    page.dispose();
    gridScroll.dispose();
    gridQueryController.dispose();
    for (final node in [
      categoriesFocus,
      searchFocus,
      detailsFocus,
      gridSearch,
      gridSort,
      gridCatalog,
      gridFirst,
      gridSelected,
      footerFocus,
      ...gridNodes.values,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  Future<List<ContentItem>> allowed(
    List<ContentItem> rows, {
    bool saved = true,
  }) async {
    final provider = widget.provider;
    final visible = saved && provider is LockedProvider
        ? await provider.visibleSavedItems(rows, excludeConfiguredLocks: true)
        : await locks.visibleItems(rows, excludeConfiguredLocks: true);
    final seen = <String>{};
    return visible
        .where(
          (item) =>
              item.type == widget.type &&
              !locks.titleConfigured(item) &&
              seen.add(item.id) &&
              (item.categoryId == null ||
                  !locks.configured(Category(item.categoryId!, '', item.type))),
        )
        .toList();
  }

  Future<List<ContentItem>> loadCategory(Category category) =>
      categoryData.putIfAbsent(category.id, () async {
        try {
          return await allowed(
            await widget.provider.getItems(category),
            saved: false,
          );
        } catch (_) {
          categoryData.remove(category.id);
          rethrow;
        }
      });
  Future<void> load() async {
    final clock = Stopwatch()..start();
    final version = ++generation;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      await locks.load();
      final available = (await widget.provider.getCategories(
        widget.type,
      )).where((c) => !locks.hidden(c) && locks.allowsCategory(c)).toList();
      final revision = historyRevision;
      final saved = await loadWatching();
      final listed = await allowed(await myList.items(widget.type));
      final recent = RecentCatalogCache.ready(widget.provider, widget.type);
      var initial = <ContentItem>[];
      if (recent != null) {
        try {
          initial = await allowed(recent, saved: false);
        } catch (_) {
          /* Fall back to category data. */
        }
      }
      if (initial.isEmpty && BrowsingModeSettings.instance.lite) {
        initial = await allItems();
      }
      if (initial.isEmpty && !BrowsingModeSettings.instance.lite) {
        for (final category in available) {
          if (locks.configured(category)) continue;
          initial = await loadCategory(category);
          if (initial.isNotEmpty) break;
        }
      }
      final rated =
          initial
              .where(
                (item) =>
                    item.rating != null &&
                    item.rating! >= 0 &&
                    item.rating! <= 10,
              )
              .toList()
            ..sort((a, b) => b.rating!.compareTo(a.rating!));
      final recentItems = recentlyAdded(initial);
      final recentIds = recentItems.take(8).map((item) => item.id).toSet();
      final alternatives = rated
          .where((item) => !recentIds.contains(item.id))
          .take(20)
          .toList();
      if (!mounted || version != generation) return;
      setState(() {
        categories = available;
        if (filter != null &&
            !available.any((category) => category.id == filter)) {
          filter = null;
          if (grid) gridItems = allItems();
        }
        if (revision == historyRevision) watching = saved;
        savedTitles = listed;
        seed = initial;
        adjacent = watching.length > 1
            ? watching[1].item
            : recentItems.skip(1).firstOrNull;
        topRated = alternatives.isNotEmpty
            ? alternatives
            : rated.take(20).toList();
        featured =
            watching.firstOrNull?.item ??
            rated.firstOrNull ??
            recentItems.firstOrNull ??
            initial.firstOrNull;
        loading = false;
      });
      ArtworkMetrics.record(
        'catalog_metadata_ready',
        values: {
          'type': widget.type.name,
          'elapsed_ms': clock.elapsedMilliseconds,
        },
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ArtworkMetrics.record(
            'catalog_usable_frame',
            values: {
              'type': widget.type.name,
              'elapsed_ms': clock.elapsedMilliseconds,
            },
          );
        }
      });
      if (focusOnReady) {
        focusOnReady = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) focusEntry();
        });
      }
    } catch (_) {
      if (mounted && version == generation) {
        setState(() {
          loading = false;
          failed = true;
        });
      }
    }
  }

  Future<List<WatchEntry>> loadWatching() async {
    final entries =
        (await history.entries())
            .where((e) => e.item.type == widget.type)
            .toList()
          ..sort((a, b) => b.updated.compareTo(a.updated));
    final visible = await allowed(entries.map((e) => e.item).toList());
    final ids = visible.map((e) => e.id).toSet(), seen = <String>{};
    return entries
        .where((e) => ids.contains(e.item.id) && seen.add(e.item.id))
        .toList();
  }

  int historyRevision = 0;
  Future<void> historyChanged() async {
    final revision = ++historyRevision;
    final entries = await loadWatching();
    if (mounted && revision == historyRevision) {
      setState(() {
        final wasWatching = watching.any(
          (entry) => entry.item.id == featured?.id,
        );
        watching = entries;
        if (entries.isNotEmpty) emptyRows.remove('continue');
        if (entries.isNotEmpty &&
            !entries.any((entry) => entry.item.id == featured?.id)) {
          featured = entries.first.item;
        } else if (entries.isEmpty && wasWatching) {
          featured = seed.firstOrNull;
        }
      });
    }
  }

  Future<void> myListChanged() async {
    final revision = ++savedRevision;
    final titles = await allowed(await myList.items(widget.type));
    if (!mounted || revision != savedRevision) return;
    setState(() {
      savedTitles = titles;
      emptyRows.remove('my-list');
    });
  }

  void restrictionsChanged() {
    leaveCategory();
    filter = null;
    grid = false;
    gridItems = null;
    categoryData.clear();
    detailData.clear();
    emptyRows.clear();
    unawaited(load());
  }

  void modeChanged() {
    if (!mounted) return;
    posterPreview.dismiss(restoreFocus: false);
    startFeaturedRotation();
    restoreLiteSelection = BrowsingModeSettings.instance.lite;
    if (!BrowsingModeSettings.instance.lite && selectedTitle != null) {
      grid = true;
      gridItems = filter == null ? allItems() : gridCategory(filter!);
      restoredGridTitle = selectedTitle;
      restoreGridSelection = true;
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) focusEntry();
    });
  }

  void focusEntry() {
    if (BrowsingModeSettings.instance.lite) {
      gridSearch.requestFocus();
      return;
    }
    if (loading) {
      focusOnReady = true;
      return;
    }
    if (!grid && page.hasClients) {
      unawaited(
        page
            .animateTo(
              0,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
            )
            .then((_) async {
              await WidgetsBinding.instance.endOfFrame;
              if (!mounted) return;
              if (featured != null && detailsFocus.context != null) {
                detailsFocus.requestFocus();
              } else {
                searchFocus.requestFocus();
              }
            }),
      );
      return;
    }

    if (grid) {
      gridSearch.requestFocus();
    } else if (featured != null) {
      detailsFocus.requestFocus();
    } else {
      searchFocus.requestFocus();
    }
  }

  bool handleBack() {
    if (grid && posterPreview.dismiss()) return true;
    if (!grid) {
      posterPreview.close();
      return false;
    }
    final origin = viewAllOrigin;
    viewAllOrigin = null;
    setState(() {
      leaveCategory();
      grid = false;
      filter = null;
      query = '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || grid || !widget.active) return;
      final index = origin == null
          ? -1
          : _sections.indexWhere((s) => s.id == origin);
      if (index >= 0) {
        unawaited(focusRow(index, _Section.previewLimit));
      } else {
        focusEntry();
      }
    });
    return true;
  }

  Future<SeriesDetails> loadDetails(ContentItem item) =>
      detailData.putIfAbsent(item.id, () async {
        try {
          return movies
              ? SeriesDetails(
                  await widget.provider.getMovieDetails(item),
                  const [],
                )
              : await widget.provider.getSeriesDetails(item);
        } catch (_) {
          detailData.remove(item.id);
          rethrow;
        }
      });

  Future<void> open(
    ContentItem item, {
    WatchEntry? resume,
    bool watch = false,
  }) async {
    posterPreview.dismiss(restoreFocus: false);
    selectedTitle = item.id;
    await withTitleAccess(
      context,
      widget.provider,
      item,
      () => openAuthorized(item, resume, watch),
    );
  }

  Future<void> openAuthorized(
    ContentItem item,
    WatchEntry? resume,
    bool watch,
  ) async {
    await Navigator.of(context).push(
      SmoothPageRoute<void>(
        builder: (_) => DetailsScreen(
          provider: widget.provider,
          item: item,
          autoPlay: watch,
          initialEpisode: resume?.episode,
          initialSeriesDetails: movies ? null : loadDetails(item),
          initialMovieDetails: movies
              ? loadDetails(item).then((value) => value.details)
              : null,
        ),
      ),
    );
    if (mounted) await historyChanged();
  }

  Future<List<ContentItem>> allItems() =>
      categoryData.putIfAbsent('__all__', () async {
        try {
          return await allowed(
            await RecentCatalogCache.loadAll(widget.provider, widget.type),
            saved: false,
          );
        } catch (_) {
          categoryData.remove('__all__');
          rethrow;
        }
      });
  Future<void> search() async {
    await Navigator.of(context).push(
      SmoothPageRoute<void>(
        builder: (_) => CatalogSearchScreen(
          provider: widget.provider,
          type: widget.type,
          initialCatalog: allItems(),
          onOpen: (item) => open(item),
        ),
      ),
    );
    if (mounted) searchFocus.requestFocus();
  }

  String get selectedCategoryName =>
      categories.where((c) => c.id == filter).firstOrNull?.name ??
      'All $catalogName';
  Future<void> chooseCategory() async {
    final result = await showCatalogCategoriesDrawer(
      context,
      categories: categories,
      allLabel: 'All $catalogName',
      selectedId: filter,
    );
    if (!mounted) return;
    if (result != null) {
      final id = result.id;
      if (id == null) {
        showGrid(null, preserveQuery: true);
      } else {
        final category = categories.where((c) => c.id == id).firstOrNull;
        if (category == null) return;
        await openCategory(category);
        if (!mounted) return;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) categoriesFocus.requestFocus();
    });
  }

  Future<void> openCategory(Category category, {bool fromRow = false}) async {
    final close = await requestCategoryAccess(
      context,
      widget.provider,
      category,
    );
    if (close == null) return;
    if (!mounted ||
        !widget.active ||
        !categories.any((c) => c.id == category.id)) {
      close();
      return;
    }
    leaveCategory();
    endCategoryVisit = close;
    if (fromRow) sort = 'date';
    showGrid(category.id, preserveQuery: !fromRow);
    if (fromRow) viewAllOrigin = 'category:${category.id}';
  }

  void showGrid(String? categoryId, {bool preserveQuery = false}) {
    viewAllOrigin = null;
    if (categoryId == null) leaveCategory();
    if (!preserveQuery) gridQueryController.clear();
    setState(() {
      grid = true;
      filter = categoryId;
      if (!preserveQuery) query = '';
      gridItems = categoryId == null ? allItems() : gridCategory(categoryId);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) gridSearch.requestFocus();
    });
  }

  List<_Section> get _sections {
    final rows = <_Section>[];
    if (watching.isNotEmpty) {
      rows.add(
        _Section(
          'continue',
          'Continue Watching',
          () async => watching.map((e) => e.item).toList(),
          landscape: true,
        ),
      );
    }
    if (savedTitles.isNotEmpty) {
      rows.add(_Section('my-list', 'My List', () async => savedTitles));
    }
    if (featured != null) {
      rows.add(
        _Section(
          'recent',
          'Recently Added',
          () => RecentCatalogCache.load(widget.provider, widget.type),
        ),
      );
    }
    if (topRated.isNotEmpty) {
      rows.add(_Section('rated', 'Top Rated', () async => topRated));
    }
    for (final category in categories) {
      if (locks.configured(category)) continue;
      rows.add(
        _Section(
          'category:${category.id}',
          category.name,
          () => loadCategory(category).then(categoryOrder.newestFirst),
          onViewAll: () => openCategory(category, fromRow: true),
        ),
      );
    }
    return rows.where((r) => !emptyRows.contains(r.id)).toList();
  }

  Future<void> focusRow(int index, [int preferred = 0]) async {
    final rows = _sections;
    if (index < 0) {
      focusEntry();
      return;
    }
    if (index >= rows.length) {
      if (page.hasClients) {
        await page.animateTo(
          page.position.maxScrollExtent,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) footerFocus.requestFocus();
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    final key = _rowKey(rows[index].id);
    if (key.currentState == null && page.hasClients) {
      await page.animateTo(
        (index * layout.sectionHeight).clamp(0, page.position.maxScrollExtent),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await key.currentState?.focus(preferred);
  }

  KeyEventResult headerKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      focusEntry();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
        searchFocus.hasFocus) {
      widget.onNavigation();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget header() => SizedBox(
    height: CatalogLayout.header,
    child: FittedBox(
      alignment: Alignment.centerRight,
      fit: BoxFit.scaleDown,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, e) => headerKey(e),
        child: Row(
          children: [
            IconButton(
              focusNode: searchFocus,
              tooltip: 'Search $catalogLower',
              onPressed: search,
              icon: const Icon(Icons.search),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .3,
              ),
              child: TextButton.icon(
                focusNode: categoriesFocus,
                onPressed: chooseCategory,
                icon: const Icon(Icons.filter_list, size: 20),
                label: Text(
                  'Categories: $selectedCategoryName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            TextButton(
              onPressed: () => showGrid(null),
              child: Text('All $catalogName'),
            ),
            ...widget.headerActions,
            if (widget.headerActions.isEmpty)
              IconButton(
                tooltip: 'Settings',
                onPressed: widget.onSettings,
                icon: const Icon(Icons.settings_outlined),
              ),
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    if (BrowsingModeSettings.instance.lite) return liteCatalog();
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, bounds) {
          layout = CatalogLayout(
            bounds.biggest,
            MediaQuery.textScalerOf(context),
            television: television,
            desktop: const {
              TargetPlatform.windows,
              TargetPlatform.linux,
              TargetPlatform.macOS,
            }.contains(defaultTargetPlatform),
          );
          return buildCatalog();
        },
      ),
    );
  }

  Widget buildCatalog() {
    final scale = layout.scale;
    final rows = grid ? const <_Section>[] : _sections;
    return CatalogBackground(
      ambient: ambient,
      child: DefaultTextStyle(
        style: TextStyle(fontFamily: 'Roboto', color: context.skin.text),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            layout.margin,
            0,
            layout.margin,
            layout.bottom,
          ),
          child: loading
              ? SeriesCatalogSkeleton(label: 'Loading $catalogLower catalog')
              : failed
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Unable to load $catalogLower'),
                      TextButton(
                        autofocus: true,
                        onPressed: () {
                          categoryData.clear();
                          unawaited(load());
                        },
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : grid
              ? Column(
                  children: [
                    header(),
                    gridControls(),
                    Expanded(child: gridBody()),
                  ],
                )
              : featured == null
              ? Column(
                  children: [
                    header(),
                    Expanded(
                      child: Center(child: Text('No $catalogLower available')),
                    ),
                  ],
                )
              : catalogRows(
                  ListView.builder(
                    key: PageStorageKey('${widget.type.name}-catalog-scroll'),
                    controller: page,
                    scrollCacheExtent: ScrollCacheExtent.pixels(
                      layout.rowHeight(false),
                    ),
                    itemCount: rows.length + 1,
                    findChildIndexCallback: (key) {
                      if (key is ValueKey<String> &&
                          key.value.startsWith('series-section:')) {
                        final index = rows.indexWhere(
                          (row) => 'series-section:${row.id}' == key.value,
                        );
                        return index < 0 ? null : index;
                      }
                      return null;
                    },
                    itemBuilder: (context, index) {
                      index += 2;
                      if (index == rows.length + 2) {
                        return SizedBox(
                          height: 64,
                          child: Focus(
                            canRequestFocus: false,
                            onKeyEvent: (_, event) {
                              if (event is KeyDownEvent &&
                                  event.logicalKey ==
                                      LogicalKeyboardKey.arrowUp) {
                                unawaited(focusRow(rows.length - 1));
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: TextButton(
                              focusNode: footerFocus,
                              onPressed: () => showGrid(null),
                              child: Text('Browse All $catalogName'),
                            ),
                          ),
                        );
                      }
                      final row = index - 2, section = rows[row];
                      return SizedBox(
                        key: ValueKey('series-section:${section.id}'),
                        height: layout.sectionHeight,
                        child: _CatalogSection(
                          key: _rowKey(section.id),
                          section: section,
                          layout: layout,
                          provider: widget.provider,
                          watching: watching,
                          onOpen: (item) => open(item),
                          onFocus: focusTitle,
                          onResume: (entry) =>
                              open(entry.item, watch: true, resume: entry),
                          onMove: (direction, current) =>
                              unawaited(focusRow(row + direction)),
                          onNavigation: widget.onNavigation,
                          onEmpty: () {
                            if (mounted) {
                              setState(() => emptyRows.add(section.id));
                            }
                          },
                        ),
                      );
                    },
                  ),
                  scale,
                ),
        ),
      ),
    );
  }

  Widget featuredPanel(double scale) {
    return SizedBox(
      height: layout.hero,
      child: _FeaturedHero(
        ambient: ambient,
        key: const ValueKey('series-featured-hero'),
        item: featured!,
        next: adjacent,
        scale: scale,
        details: loadDetails(featured!),
        detailsFocus: detailsFocus,
        onDetails: () => open(featured!),
        up: () => searchFocus.requestFocus(),
        down: () => grid ? gridSearch.requestFocus() : unawaited(focusRow(0)),
        left: widget.onNavigation,
      ),
    );
  }

  Widget catalogRows(Widget rows, double scale) => Column(
    children: [
      header(),
      featuredPanel(scale),
      Expanded(child: rows),
    ],
  );

  Widget liteCatalog() => ColoredBox(
    color: context.skin.canvas(0xff0d121b),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$catalogName \u00b7 LITE',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              ...widget.headerActions,
              if (widget.headerActions.isEmpty)
                IconButton(
                  tooltip: 'Settings',
                  onPressed: widget.onSettings,
                  icon: const Icon(Icons.settings_outlined),
                ),
            ],
          ),
          gridControls(),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                focusNode: categoriesFocus,
                onPressed: chooseCategory,
                icon: const Icon(Icons.filter_list, size: 18),
                label: Text('Categories: $selectedCategoryName'),
              ),
              for (final entry in {
                'all': 'All $catalogName',
                'continue': 'Continue Watching',
                'list': 'My List',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: liteSection == entry.key,
                  onSelected: (_) => setState(() => liteSection = entry.key),
                ),
            ],
          ),
          Expanded(
            child: FutureBuilder<List<ContentItem>>(
              key: ValueKey(filter),
              future: filter == null ? allItems() : gridCategory(filter!),
              builder: (context, snapshot) {
                if (snapshot.hasError || failed) {
                  return Center(
                    child: TextButton(
                      onPressed: () {
                        RecentCatalogCache.invalidate(widget.provider);
                        categoryData.clear();
                        unawaited(load());
                        setState(() {});
                      },
                      child: Text('Unable to load $catalogLower. Retry'),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  );
                }
                var items = snapshot.data!;
                final source = liteSection == 'continue'
                    ? watching.map((e) => e.item).toList()
                    : liteSection == 'list'
                    ? savedTitles
                    : sort == 'date'
                    ? categoryOrder.newestFirst(items)
                    : items;
                final allowedIds = items.map((item) => item.id).toSet();
                final terms = query.trim().toLowerCase().split(RegExp(r'\s+'));
                items = source
                    .where(
                      (item) =>
                          allowedIds.contains(item.id) &&
                          terms.every(item.name.toLowerCase().contains),
                    )
                    .toList();
                switch (sort) {
                  case 'az':
                    items.sort(
                      (a, b) =>
                          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
                    );
                  case 'za':
                    items.sort(
                      (a, b) =>
                          b.name.toLowerCase().compareTo(a.name.toLowerCase()),
                    );
                  case 'year':
                    items.sort(
                      (a, b) =>
                          (b.releaseYear ?? 0).compareTo(a.releaseYear ?? 0),
                    );
                  case 'rating':
                    items.sort(
                      (a, b) => (b.rating ?? -1).compareTo(a.rating ?? -1),
                    );
                }
                if (items.isEmpty) {
                  return const Center(child: Text('No matching titles.'));
                }
                final restore = restoreLiteSelection;
                restoreLiteSelection = false;
                return LiteMediaList(
                  title: liteSection == 'continue' ? watchingTitle : null,
                  onRemove: liteSection == 'continue'
                      ? (item) => confirmHistoryRemoval(context, history, item)
                      : null,
                  restoreFocus: restore,
                  key: ValueKey((filter, query, sort, liteSection)),
                  items: items,
                  selectedId: selectedTitle,
                  entryFocus: gridFirst,
                  up: gridSearch.requestFocus,
                  left: widget.onNavigation,
                  onFocus: (id) => selectedTitle = id,
                  onOpen: (item) => open(
                    item,
                    watch: liteSection == 'continue',
                    resume: watching
                        .where((e) => e.item.id == item.id)
                        .firstOrNull,
                  ),
                  subtitle: (item) {
                    final entry = watching
                        .where((e) => e.item.id == item.id)
                        .firstOrNull;
                    return entry == null
                        ? item.releaseYear?.toString() ?? ''
                        : '${entry.item.type != ContentType.series || entry.episode == null ? '' : 'S${entry.episode!.season} E${entry.episode!.number} \u00b7 '}${entry.remainingLabel}';
                  },
                  progress: (item) {
                    final entry = watching
                        .where((e) => e.item.id == item.id)
                        .firstOrNull;
                    return entry == null || entry.duration <= Duration.zero
                        ? null
                        : entry.position.inMilliseconds /
                              entry.duration.inMilliseconds;
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  void focusGridStart() {
    if (gridScroll.hasClients) gridScroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) gridFirst.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Widget gridControls() => Padding(
    key: const ValueKey('catalog-grid-controls'),
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      children: [
        Expanded(
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                  event.logicalKey == LogicalKeyboardKey.arrowRight) {
                gridSort.requestFocus();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: ActivationTextField(
              focusNode: gridSearch,
              controller: gridQueryController,
              onNavigateUp: () => searchFocus.requestFocus(),
              onNavigateDown: focusGridStart,
              decoration: InputDecoration(
                isDense: true,
                hintText: filter == null
                    ? 'Search all $catalogLower'
                    : 'Search $selectedCategoryName',
              ),
              onChanged: (value) {
                if (!BrowsingModeSettings.instance.lite) {
                  setState(() => query = value.toLowerCase());
                  return;
                }
                liteSearchDelay?.cancel();
                liteSearchDelay = Timer(const Duration(milliseconds: 200), () {
                  if (mounted) setState(() => query = value.toLowerCase());
                });
              },
            ),
          ),
        ),
        Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              gridSearch.requestFocus();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              gridCatalog.requestFocus();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              focusGridStart();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: PopupMenuButton<String>(
            key: gridSortMenu,
            tooltip: 'Sort $catalogLower',
            onSelected: (value) => setState(() => sort = value),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'provider', child: Text('Provider order')),
              PopupMenuItem(value: 'date', child: Text('Recently Added')),
              PopupMenuItem(value: 'az', child: Text('Title A-Z')),
              PopupMenuItem(value: 'za', child: Text('Title Z-A')),
              PopupMenuItem(
                value: 'year',
                child: Text('Release Year (when available)'),
              ),
              PopupMenuItem(
                value: 'rating',
                child: Text('Rating (when available)'),
              ),
            ],
            child: IconButton(
              focusNode: gridSort,
              icon: const Icon(Icons.sort),
              onPressed: () => gridSortMenu.currentState?.showButtonMenu(),
            ),
          ),
        ),
        Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              gridSort.requestFocus();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.arrowDown) {
              focusGridStart();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: TextButton(
            focusNode: gridCatalog,
            onPressed: BrowsingModeSettings.instance.lite
                ? widget.onNavigation
                : handleBack,
            child: const Text('Catalog'),
          ),
        ),
      ],
    ),
  );
  Widget gridBody() => FutureBuilder<List<ContentItem>>(
    key: ValueKey(filter),
    future: gridItems,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: TextButton(
            onPressed: () {
              categoryData.remove(filter ?? '__all__');
              categoryData.remove('grid:$filter');
              showGrid(filter);
            },
            child: const Text('Unable to load titles - Retry'),
          ),
        );
      }
      if (!snapshot.hasData) {
        return Center(child: Text('Loading $catalogLower catalog'));
      }
      final source = sort == 'date'
          ? categoryOrder.newestFirst(snapshot.data!)
          : snapshot.data!;
      final rows = query.isEmpty
          ? (sort == 'provider' || sort == 'date'
                ? source
                : List<ContentItem>.of(source))
          : source
                .where((item) => item.name.toLowerCase().contains(query))
                .toList();
      switch (sort) {
        case 'az':
          rows.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
        case 'za':
          rows.sort(
            (a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()),
          );
        case 'year':
          rows.sort(
            (a, b) => (b.releaseYear ?? 0).compareTo(a.releaseYear ?? 0),
          );
        case 'rating':
          rows.sort((a, b) => (b.rating ?? -1).compareTo(a.rating ?? -1));
      }
      if (rows.isEmpty) {
        return Center(child: Text('No $catalogLower available'));
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final columns = layout.columns;
          final tileHeight = layout
              .cardHeight(layout.poster)
              .clamp(1.0, constraints.maxHeight);
          final spacing = 8 * layout.scale;
          final selectedIndex = restoredGridTitle == null
              ? -1
              : rows.indexWhere((item) => item.id == restoredGridTitle);
          if (restoreGridSelection && selectedIndex >= 0) {
            restoreGridSelection = false;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !gridScroll.hasClients) return;
              gridScroll.jumpTo(
                ((selectedIndex ~/ columns) * (tileHeight + spacing)).clamp(
                  0,
                  gridScroll.position.maxScrollExtent,
                ),
              );
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && ModalRoute.of(context)?.isCurrent == true) {
                  (selectedIndex == 0 ? gridFirst : gridSelected)
                      .requestFocus();
                }
              });
              WidgetsBinding.instance.scheduleFrame();
            });
          }

          FocusNode nodeAt(int index) => index == 0
              ? gridFirst
              : index == selectedIndex
              ? gridSelected
              : gridNodes.putIfAbsent(
                  rows[index].id,
                  () => FocusNode(debugLabel: 'catalog grid ${rows[index].id}'),
                );
          Future<void> moveTo(int index) async {
            if (index < 0 || index >= rows.length) return;
            final ticket = ++gridNavigation;
            final signature = (filter, query, sort);
            final top = (index ~/ columns) * (tileHeight + spacing);
            final target = nodeAt(index);
            if (gridScroll.hasClients) {
              final position = gridScroll.position;
              final bottom = top + tileHeight;
              final offset =
                  top < position.pixels ||
                      tileHeight > position.viewportDimension
                  ? top
                  : bottom > position.pixels + position.viewportDimension
                  ? bottom - position.viewportDimension
                  : position.pixels;
              final destination = offset.clamp(0.0, position.maxScrollExtent);
              if ((destination - position.pixels).abs() > .5) {
                if (MediaQuery.disableAnimationsOf(context)) {
                  gridScroll.jumpTo(destination);
                } else {
                  await gridScroll.animateTo(
                    destination,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                  );
                }
              }
            }
            WidgetsBinding.instance.scheduleFrame();
            await WidgetsBinding.instance.endOfFrame;
            if (mounted &&
                grid &&
                ticket == gridNavigation &&
                signature == (filter, query, sort)) {
              target.requestFocus();
            }
          }

          return GridView.builder(
            controller: gridScroll,
            key: ValueKey((filter, query, sort)),
            padding: EdgeInsets.zero,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisExtent: tileHeight,
              mainAxisSpacing: spacing,
            ),
            itemCount: rows.length,
            itemBuilder: (_, index) => Focus(
              canRequestFocus: false,
              onKeyEvent: (_, event) {
                if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                  return KeyEventResult.ignored;
                }
                final key = event.logicalKey;
                if (key == LogicalKeyboardKey.arrowLeft) {
                  if (index % columns == 0) {
                    widget.onNavigation();
                  } else {
                    unawaited(moveTo(index - 1));
                  }
                } else if (key == LogicalKeyboardKey.arrowRight) {
                  if (index + 1 < rows.length) unawaited(moveTo(index + 1));
                } else if (key == LogicalKeyboardKey.arrowUp) {
                  if (index < columns) {
                    gridSearch.requestFocus();
                  } else {
                    unawaited(moveTo(index - columns));
                  }
                } else if (key == LogicalKeyboardKey.arrowDown) {
                  if (index ~/ columns < (rows.length - 1) ~/ columns) {
                    unawaited(
                      moveTo((index + columns).clamp(0, rows.length - 1)),
                    );
                  }
                } else {
                  return KeyEventResult.ignored;
                }
                return KeyEventResult.handled;
              },
              child: SeriesPosterCard(
                item: rows[index],
                layout: layout,
                provider: widget.provider,
                focusNode: nodeAt(index),
                inlineExpansion: false,
                onFocus: () => focusTitle(rows[index]),
                onOpen: () => open(rows[index]),
              ),
            ),
          );
        },
      );
    },
  );
}

class _Section {
  final String id, title;
  final Future<List<ContentItem>> Function() load;
  final bool landscape;
  static const previewLimit = 18;
  final VoidCallback? onViewAll;
  const _Section(
    this.id,
    this.title,
    this.load, {
    this.landscape = false,
    this.onViewAll,
  });
}

class _CatalogSection extends StatefulWidget {
  final _Section section;
  final CatalogLayout layout;
  final IptvProvider provider;
  final List<WatchEntry> watching;
  final void Function(ContentItem) onOpen;
  final void Function(ContentItem, ContentItem?)? onFocus;
  final void Function(WatchEntry) onResume;
  final void Function(int, int) onMove;
  final VoidCallback onNavigation, onEmpty;
  const _CatalogSection({
    super.key,
    required this.section,
    required this.layout,
    required this.provider,
    required this.watching,
    required this.onOpen,
    required this.onResume,
    this.onFocus,
    required this.onMove,
    required this.onNavigation,
    required this.onEmpty,
  });
  @override
  State<_CatalogSection> createState() => _CatalogSectionState();
}

class _CatalogSectionState extends State<_CatalogSection>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => visited;
  late Future<List<ContentItem>> items = load();
  final rail = GlobalKey<MediaHorizontalRailState>();
  final sectionRevealKey = GlobalKey();
  bool visited = false;
  Future<List<ContentItem>> load() async {
    final rows = await widget.section.load();

    if (rows.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onEmpty();
      });
    }
    return rows;
  }

  @override
  void didUpdateWidget(covariant _CatalogSection old) {
    super.didUpdateWidget(old);
    if (widget.section.landscape || widget.section.id == 'my-list') {
      items = widget.section.load();
    }
  }

  final waiting = FocusNode(
    debugLabel: 'catalog pending row',
    skipTraversal: true,
  );
  int requestedIndex = 0;
  @override
  void dispose() {
    waiting.dispose();
    super.dispose();
  }

  KeyEventResult moveWhileLoading(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      widget.onNavigation();
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      widget.onMove(key == LogicalKeyboardKey.arrowDown ? 1 : -1, 0);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> focus(int preferred) async {
    if (!mounted) return;
    if (rail.currentState == null) {
      requestedIndex = preferred;
      waiting.requestFocus();
      if (waiting.context != null) {
        unawaited(Scrollable.ensureVisible(waiting.context!, alignment: 0.5));
      }
      return;
    }
    if (!visited) {
      visited = true;
      updateKeepAlive();
    }
    final state = rail.currentState;
    if (state != null) {
      final restore =
          state.controller.hasClients && state.controller.offset > .5;
      await state.focusAt(
        restore && preferred == 0 ? state.current : preferred,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      key: sectionRevealKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: widget.layout.heading,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              widget.section.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: widget.layout.headingFont,
                height: 1.2,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        SizedBox(
          height:
              (widget.layout.rowHeight(widget.section.landscape) -
                      widget.layout.heading)
                  .clamp(0.0, widget.layout.rowRoom),
          child: FutureBuilder<List<ContentItem>>(
            future: items,
            builder: (context, snapshot) {
              if (snapshot.hasError || !snapshot.hasData) {
                return Focus(
                  focusNode: waiting,
                  onKeyEvent: (node, event) {
                    if (snapshot.hasError &&
                        node.hasPrimaryFocus &&
                        event is KeyDownEvent &&
                        (event.logicalKey == LogicalKeyboardKey.select ||
                            event.logicalKey == LogicalKeyboardKey.enter)) {
                      setState(() {
                        items = load();
                      });
                      return KeyEventResult.handled;
                    }
                    return moveWhileLoading(node, event);
                  },
                  child: ListenableBuilder(
                    listenable: waiting,
                    builder: (context, _) => ColoredBox(
                      color: waiting.hasFocus
                          ? context.skin.active(const Color(0xff284f77))
                          : context.skin.panel(0xff151d28),
                      child: snapshot.hasError
                          ? TextButton(
                              onPressed: () => setState(() {
                                items = load();
                              }),
                              child: const Text(
                                'Unable to load titles - Retry',
                              ),
                            )
                          : Center(
                              child: Text('Loading ${widget.section.title}...'),
                            ),
                    ),
                  ),
                );
              }
              final rows = snapshot.data!;
              if (waiting.hasFocus) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted ||
                      ModalRoute.of(context)?.isCurrent == false ||
                      !TickerMode.valuesOf(context).enabled) {
                    return;
                  }
                  if (rows.isEmpty) {
                    widget.onMove(1, 0);
                  } else {
                    unawaited(focus(requestedIndex));
                  }
                });
              }
              final viewAll = rows.length > _Section.previewLimit
                  ? widget.section.onViewAll
                  : null;
              final count = viewAll == null
                  ? rows.length
                  : _Section.previewLimit;
              return MediaHorizontalRail(
                key: rail,
                verticalRevealKey: sectionRevealKey,
                count: count + (viewAll == null ? 0 : 1),
                fitFocusedRow: true,
                width: widget.section.landscape
                    ? widget.layout.landscape + widget.layout.gap
                    : widget.layout.posterSlot,
                height:
                    widget.layout.rowHeight(widget.section.landscape) -
                    widget.layout.heading,
                up: () => widget.onMove(-1, rail.currentState?.current ?? 0),
                down: () => widget.onMove(1, rail.currentState?.current ?? 0),
                onLeftBoundary: widget.onNavigation,
                itemBuilder: (index, node) {
                  if (index == count && viewAll != null) {
                    return _ViewAllCard(
                      layout: widget.layout,
                      node: node,
                      onPressed: viewAll,
                    );
                  }
                  final item = rows[index];
                  final entry = widget.watching
                      .where((e) => e.item.id == item.id)
                      .firstOrNull;
                  return SeriesPosterCard(
                    layout: widget.layout,
                    item: item,
                    provider: widget.provider,
                    focusNode: node,
                    inlineExpansion: false,
                    onFocus: () => widget.onFocus?.call(
                      item,
                      index + 1 < count ? rows[index + 1] : null,
                    ),
                    progress: widget.section.landscape ? entry : null,
                    onOpen: () => widget.section.landscape && entry != null
                        ? widget.onResume(entry)
                        : widget.onOpen(item),
                    onRemove: widget.section.landscape
                        ? () => confirmHistoryRemoval(
                            context,
                            WatchHistory.forProvider(widget.provider),
                            item,
                          )
                        : null,
                    onDetails: () => widget.onOpen(item),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ViewAllCard extends StatelessWidget {
  final CatalogLayout layout;
  final FocusNode node;
  final VoidCallback onPressed;
  const _ViewAllCard({
    required this.layout,
    required this.node,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: layout.titleHeight + 7 * layout.scale),
    child: Center(
      child: SizedBox(
        width: layout.poster,
        height: layout.poster / layout.posterRatio,
        child: TextButton(
          focusNode: node,
          onPressed: onPressed,
          style:
              TextButton.styleFrom(
                padding: EdgeInsets.all(layout.inset),
                backgroundColor: context.skin.panel(0xff171f2b),
                foregroundColor: context.skin.text,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(context.skin.radius(7)),
                ),
              ).copyWith(
                side: WidgetStateProperty.resolveWith(
                  (states) => BorderSide(
                    color: states.contains(WidgetState.focused)
                        ? context.skin.accent
                        : context.skin.subtleBorder,
                    width: context.skin.borderWidth,
                  ),
                ),
              ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.arrow_forward_rounded, size: layout.titleFont * 1.6),
                SizedBox(height: 8 * layout.scale),
                Text(
                  'View All',
                  style: TextStyle(
                    fontSize: layout.titleFont,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Shared poster treatment for catalog rows and the All Series grid.
class SeriesPosterCard extends StatelessWidget {
  final ContentItem item;
  final IptvProvider provider;
  final bool inlineExpansion;
  final CatalogLayout? layout;
  final FocusNode? focusNode;
  final WatchEntry? progress;
  final VoidCallback onOpen;
  final VoidCallback? onDetails, onFocus, onRemove;
  const SeriesPosterCard({
    this.inlineExpansion = true,
    this.layout,
    super.key,
    required this.item,
    required this.provider,
    this.focusNode,
    this.progress,
    required this.onOpen,
    this.onDetails,
    this.onRemove,
    this.onFocus,
  });
  @override
  Widget build(BuildContext context) => onRemove == null
      ? card(context)
      : HistoryRemoteAction(
          onOpen: onOpen,
          onRemove: onRemove!,
          child: card(context),
        );
  Widget card(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.contextMenu &&
          onDetails != null) {
        onDetails!();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: TextButton(
      focusNode: focusNode,
      // A button layer builder enables Material clipping by default. Only the
      // artwork should be clipped, never the progress bar or captions.
      clipBehavior: Clip.none,
      onFocusChange: (focused) {
        if (focused) onFocus?.call();
      },
      onPressed: onOpen,
      onLongPress: onRemove ?? onDetails,
      style:
          TextButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: context.skin.text,
            overlayColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(context.skin.cardRadius),
            ),
          ).copyWith(
            // The card paints and scales its own focus ring within its slot.
            side: const WidgetStatePropertyAll(BorderSide.none),
            backgroundBuilder: (_, _, child) =>
                child ?? const SizedBox.shrink(),
            backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final focused = Focus.of(context).hasFocus;
          final metrics =
              layout ??
              CatalogLayout(
                Size(
                  constraints.maxWidth,
                  (constraints.maxWidth / 220).clamp(.6, 1.0) * 1080,
                ),
                MediaQuery.textScalerOf(context),
                reserveRating:
                    inlineExpansion &&
                    item.type == ContentType.movies &&
                    item.rating != null,
              );
          final label = CatalogLabel.from(item);
          final resume = progress;
          final landscape = resume != null;
          final available = !landscape && layout != null
              ? metrics.poster
              : constraints.maxWidth - metrics.gap;
          final imageWidth = metrics
              .maxImageWidth(constraints.maxHeight, resume: landscape)
              .clamp(1.0, available < 1 ? 1.0 : available);
          final metadata = [
            if (inlineExpansion &&
                focused &&
                item.type == ContentType.movies &&
                item.rating != null)
              '\u2605 ${item.rating!.toStringAsFixed(1)}/10',
          ].join(' \u00b7 ');
          Widget secondary(String value) => SizedBox(
            height: metrics.metaHeight,
            child: value.isEmpty
                ? null
                : Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: metrics.metaFont,
                      height: 1.2,
                      color: context.skin.dim(0xffb4becc),
                    ),
                  ),
          );
          return Center(
            child: AnimatedScale(
              scale: focused && !landscape
                  ? context.skin.zoom(CatalogLayout.zoom)
                  : 1,
              duration: context.skin.motion(160),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                width: imageWidth + metrics.inset * 2,
                duration: context.skin.motion(160),
                padding: EdgeInsets.all(
                  metrics.inset - context.skin.borderWidth,
                ),
                decoration: BoxDecoration(
                  boxShadow: context.skin.shadow(focused),
                  color: focused
                      ? context.skin.active(const Color(0xff25364a))
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(context.skin.radius(10)),
                  border: Border.all(
                    color: focused ? context.skin.accent : Colors.transparent,
                    width: context.skin.borderWidth,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(
                      aspectRatio: landscape ? 16 / 9 : metrics.posterRatio,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          context.skin.radius(7),
                        ),
                        child: landscape
                            ? ContinueWatchingArtwork(
                                item: item,
                                episode: resume.episode,
                                provider: provider,
                              )
                            : CatalogPosterArtwork(
                                posterPixels:
                                    (imageWidth *
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            ))
                                        .ceil(),
                                item: item,
                                provider: provider,
                              ),
                      ),
                    ),
                    if (resume != null)
                      Padding(
                        padding: EdgeInsets.only(top: 5 * metrics.scale),
                        child: LinearProgressIndicator(
                          value: resume.duration.inMilliseconds > 0
                              ? (resume.position.inMilliseconds /
                                        resume.duration.inMilliseconds)
                                    .clamp(0, 1)
                              : 0,
                          color: context.skin.accent,
                          backgroundColor: context.skin.subtleBorder,
                          minHeight: 4 * metrics.scale,
                        ),
                      ),
                    SizedBox(height: 7 * metrics.scale),
                    SizedBox(
                      height: landscape
                          ? metrics.lineHeight
                          : metrics.titleHeight,
                      child: Text(
                        landscape ? watchingTitle(item) : label.title,
                        textAlign: TextAlign.left,
                        maxLines: landscape ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: metrics.titleFont,
                          height: 1.2,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (metrics.reserveRating || metadata.isNotEmpty)
                      secondary(metadata),
                    if (resume != null)
                      secondary(
                        [
                          'Resume',
                          if (item.type == ContentType.series &&
                              resume.episode != null)
                            'S${resume.episode!.season} E${resume.episode!.number}',
                          resume.remainingLabel,
                        ].join(' \u00b7 '),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

String catalogHeroMetadata(SeriesDetails details) {
  final info = details.details;
  final rating = double.tryParse(info.rating);
  return [
    TmdbCastService.configured.year(info) ?? '',
    info.genre.trim(),
    if (details.episodes.isNotEmpty)
      '${details.episodes.map((e) => e.season).toSet().length} Seasons',
    if (rating != null && rating.isFinite && rating >= .05 && rating <= 10)
      '\u2605 ${rating.toStringAsFixed(1)}',
  ].where((s) => s.isNotEmpty).join(' \u00b7 ');
}

class _FeaturedHero extends StatefulWidget {
  final AmbientArtwork ambient;
  final ContentItem? next;
  final ContentItem item;
  final Future<SeriesDetails> details;
  final FocusNode detailsFocus;
  final VoidCallback onDetails, up, down, left;
  final double scale;
  const _FeaturedHero({
    required this.ambient,
    required this.next,
    super.key,
    required this.item,
    required this.details,
    required this.detailsFocus,
    required this.onDetails,
    required this.up,
    required this.down,
    required this.left,
    required this.scale,
  });
  @override
  State<_FeaturedHero> createState() => _FeaturedHeroState();
}

class _FeaturedHeroState extends State<_FeaturedHero> {
  ArtworkRetryScope artworkRetries = ArtworkRetryScope();
  @override
  void dispose() {
    artworkRetries.dispose();
    super.dispose();
  }

  late Future<Uri?> logo = loadLogo();
  @override
  void didUpdateWidget(covariant _FeaturedHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      artworkRetries.dispose();
      artworkRetries = ArtworkRetryScope();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.ambient.clear();
      });
      logo = loadLogo();
    }
  }

  Future<Uri?> loadLogo() async {
    try {
      final info = (await widget.details).details;
      return await retryArtwork<Uri?>(
        scope: artworkRetries,
        load: () => TmdbArtworkService.configured.titleLogo(info),
        usable: (value) => value != null,
        active: () => mounted && widget.item.id == info.item.id,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: widget.detailsFocus,
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        widget.down();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        widget.up();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        widget.left();
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent &&
          [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.select,
          ].contains(event.logicalKey)) {
        widget.onDetails();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Padding(
      padding: EdgeInsets.only(bottom: 4 * widget.scale),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(context.skin.radius(12)),
        child: FutureBuilder<SeriesDetails>(
          key: ValueKey(widget.item.id),
          future: widget.details,
          builder: (context, snapshot) {
            final info = snapshot.data?.details;
            final metadata = snapshot.data == null
                ? ''
                : catalogHeroMetadata(snapshot.data!);
            return FutureBuilder<Uri?>(
              future: logo,
              builder: (context, images) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: context.skin.background),
                    if (info != null || snapshot.hasError)
                      HeroBackdrop(
                        info:
                            info ??
                            MediaDetails(item: widget.item, synopsis: ''),
                        next: widget.next,
                        ambient:
                            context.skin.prefs['backgroundStyle'] == 'ambient'
                            ? widget.ambient
                            : null,
                      ),
                    Padding(
                      padding: EdgeInsets.all(20 * widget.scale),
                      child: LayoutBuilder(
                        builder: (context, bounds) => Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            alignment: Alignment.centerLeft,
                            fit: BoxFit.scaleDown,
                            child: SizedBox(
                              width: bounds.maxWidth * .54,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (images.data != null)
                                    SharedArtworkImage(
                                      imageUrl: images.data.toString(),
                                      kind: ArtworkKind.logo,
                                      height: (60 * widget.scale).clamp(
                                        36.0,
                                        108.0,
                                      ),
                                      width: (320 * widget.scale).clamp(
                                        192.0,
                                        600.0,
                                      ),
                                      alignment: Alignment.centerLeft,
                                      fit: BoxFit.contain,
                                      errorWidget: (_, _, _) => Text(
                                        widget.item.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 34 * widget.scale,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    )
                                  else
                                    Text(
                                      widget.item.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 34 * widget.scale,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  if (metadata.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        metadata,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16 * widget.scale,
                                          color: context.skin.dim(0xffb4becc),
                                        ),
                                      ),
                                    ),
                                  if (info != null && info.synopsis.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 10),
                                      child: Text(
                                        info.synopsis,
                                        maxLines: widget.scale >= .9 ? 3 : 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 19 * widget.scale,
                                          height: 1.3,
                                          color: context.skin.dim(0xffb4becc),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    ),
  );
}

class SeriesCatalogSkeleton extends StatelessWidget {
  final String label;
  const SeriesCatalogSkeleton({
    super.key,
    this.label = 'Loading series catalog',
  });
  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 56),
        Container(height: 200, color: context.skin.panel(0xff151d28)),
        const SizedBox(height: 20),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: 6,
            separatorBuilder: (_, _) => const SizedBox(width: 18),
            itemBuilder: (_, _) =>
                Container(width: 130, color: context.skin.panel(0xff202a36)),
          ),
        ),
      ],
    ),
  );
}
