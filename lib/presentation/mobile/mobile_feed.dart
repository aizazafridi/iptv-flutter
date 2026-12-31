part of '../dashboard.dart';

class _Feed extends StatefulWidget {
  final _MobileShellState host;
  final ContentType? type;
  const _Feed({required this.host, this.type});
  @override
  State<_Feed> createState() => _FeedState();
}

class _FeedState extends State<_Feed> {
  late final host = widget.host;
  late final provider = host.provider;
  late final type = widget.type;
  late final types = [
    for (final t in [ContentType.movies, ContentType.series])
      if ((type == null || type == t) && provider.supportedTypes.contains(t)) t,
  ];
  late Future<void> ready = load();
  late Future<List<WatchEntry>> history = host.loadHistory();
  final order = CategoryOrder();
  final cached = <String, Future<List<ContentItem>>>{};
  List<ContentItem> favorites = [];
  List<Category> categories = [];
  Map<ContentType, List<ContentItem>> recent = {};
  Future<MediaDetails>? featured;
  Set<ContentType> fallback = {};
  (ContentType, String)? featuredKey;
  int version = 0;
  @override
  void initState() {
    super.initState();
    if (type == null) {
      host.startup?.track(ready);
      host.startup?.track(history);
    }
    host.history.addListener(progress);
    host.list.addListener(refreshSaved);
    host.parental.addListener(reset);
  }

  @override
  void dispose() {
    version++;
    host.history.removeListener(progress);
    host.list.removeListener(refreshSaved);
    host.parental.removeListener(reset);
    super.dispose();
  }

  void progress() {
    if (mounted) {
      setState(() {
        history = host.loadHistory();
      });
    }
  }

  int savedVersion = 0;
  bool homeReady = false;
  bool savedFailed = false;
  final failed = <ContentType>{};

  Future<void> refreshSaved() async {
    if (!mounted || (!homeReady && recent.isEmpty && types.isNotEmpty)) return;
    final ticket = ++savedVersion;
    final policy = version;
    try {
      final fav = await savedItems();
      if (!mounted || policy != version || ticket != savedVersion) return;
      setState(() {
        favorites = fav;
        savedFailed = false;
        if (type == null) selectFeature();
      });
    } catch (error) {
      if (!mounted || policy != version || ticket != savedVersion) return;
      debugPrint('Mobile My List failed (${error.runtimeType})');
      setState(() => savedFailed = true);
    }
  }

  void changed() {
    if (mounted) {
      setState(() {
        ready = load();
      });
    }
  }

  void reset() {
    cached.clear();
    progress();
    changed();
  }

  Future<List<ContentItem>> allowed(List<ContentItem> items) =>
      host.parental.visibleItems(items, excludeConfiguredLocks: true);
  Future<List<ContentItem>> savedItems() async {
    final saved = <ContentItem>[];
    for (final t in types) {
      saved.addAll(await host.list.items(t));
    }
    return allowed(await host.visible(saved));
  }

  Future<(List<ContentItem>, bool)> recentRow(
    ContentType t,
    bool refresh,
  ) async {
    final rows = await RecentCatalogCache.load(provider, t, refresh: refresh);
    if (rows.isNotEmpty) return (await allowed(rows), false);
    final catalog = await RecentCatalogCache.loadAll(provider, t);
    return ((await allowed(catalog)).take(20).toList(), true);
  }

  Future<void> loadHomeRow(
    ContentType t,
    int ticket, {
    bool refresh = false,
  }) async {
    if (failed.contains(t)) setState(() => failed.remove(t));
    try {
      final (items, useFallback) = await recentRow(t, refresh);
      if (!mounted || ticket != version) return;
      setState(() {
        recent[t] = items;
        if (useFallback) fallback.add(t);
        selectFeature();
      });
    } catch (error) {
      if (!mounted || ticket != version) return;
      debugPrint('Mobile ${t.label} feed failed (${error.runtimeType})');
      setState(() {
        failed.add(t);
        selectFeature();
      });
    }
  }

  Future<void> load({bool refresh = false}) async {
    final ticket = ++version;
    homeReady = false;
    await host.parental.load();
    if (!mounted || ticket != version) return;
    if (type == null) {
      // A slow or unavailable catalogue must not gate history or My List.
      setState(() {
        homeReady = true;
        failed.clear();
        savedFailed = false;
        favorites = [];
        recent = {};
        fallback = {};
        featuredKey = null;
        featured = null;
      });
      await Future.wait([
        refreshSaved(),
        for (final t in types) loadHomeRow(t, ticket, refresh: refresh),
      ]);
      return;
    }
    final data = <ContentType, List<ContentItem>>{};
    final missing = <ContentType>{};
    for (final t in types) {
      final (items, useFallback) = await recentRow(t, refresh);
      if (useFallback) missing.add(t);
      data[t] = items;
    }
    final fav = await savedItems();
    final groups = types.isEmpty
        ? <Category>[]
        : await provider.getCategories(type!);
    if (!mounted || ticket != version) return;
    fallback = missing;
    favorites = fav;
    recent = data;
    categories = groups;
    selectFeature(refresh: refresh);
  }

  void selectFeature({bool refresh = false}) {
    // Keep the original priority without fetching details for temporary heroes.
    ContentItem? first;
    for (final t in types) {
      if (!recent.containsKey(t) && !failed.contains(t)) return;
      first = recent[t]?.firstOrNull;
      if (first != null) break;
    }
    first ??= favorites.firstOrNull;
    final key = first == null ? null : (first.type, first.id);
    if (refresh || key != featuredKey) {
      featuredKey = key;
      featured = first == null ? null : details(first);
    }
  }

  Future<MediaDetails> details(ContentItem item) async {
    try {
      return item.type == ContentType.movies
          ? await provider.getMovieDetails(item)
          : (await provider.getSeriesDetails(item)).details;
    } catch (_) {
      return MediaDetails(item: item, synopsis: '');
    }
  }

  Future<void> category(Category c) async {
    final end = await requestCategoryAccess(context, provider, c);
    if (end == null) return;
    try {
      if (mounted) await grid(c.name, () => provider.getItems(c));
    } finally {
      end();
    }
  }

  Future<void> choose() async {
    final c = await showModalBottomSheet<Category>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView.builder(
          itemCount: categories.length,
          itemBuilder: (_, i) => ListTile(
            title: Text(categories[i].name),
            trailing: host.parental.configured(categories[i])
                ? const Icon(Icons.lock_outline)
                : null,
            onTap: () => Navigator.pop(context, categories[i]),
          ),
        ),
      ),
    );
    if (mounted && c != null) await category(c);
  }

  Future<void> allTitles(ContentType kind) => grid(
    kind.label,
    () => RecentCatalogCache.loadAll(provider, kind).then(allowed),
    catalog: kind,
  );

  Future<void> grid(
    String title,
    Future<List<ContentItem>> Function() source, {
    ContentType? catalog,
  }) async {
    final data = source().then(order.newestFirst);
    if (catalog != null && MobileLayout(MediaQuery.of(context)).expanded) {
      await host.push(_TabletCatalog(feed: this, kind: catalog, all: data));
      return;
    }
    await host.push(
      Scaffold(
        appBar: AppBar(title: Text(title)),
        body: gridBody(data),
      ),
    );
  }

  Widget gridBody(
    Future<List<ContentItem>> data, {
    String query = '',
    String? categoryId,
  }) => SafeArea(
    child: FutureBuilder(
      future: data,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (s.hasError) {
          return const Center(child: Text('Could not load titles.'));
        }
        final rows = s.data!;
        if (rows.isEmpty) {
          return Center(
            child: Text(
              query.isEmpty
                  ? 'No titles here yet'
                  : 'No titles match your search.',
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, b) {
            final l = MobileLayout(MediaQuery.of(context), width: b.maxWidth);
            return GridView.builder(
              key: ValueKey((categoryId, query)),
              padding: EdgeInsets.all(l.pad),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: l.columns,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                mainAxisExtent: l.poster * 1.5 + l.caption,
              ),
              itemCount: rows.length,
              itemBuilder: (_, i) => card(rows[i]),
            );
          },
        );
      },
    ),
  );

  Future<void> menu(ContentItem item, WatchEntry? e) async {
    await host.list.load();
    if (!mounted) return;
    final choice = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  item.type == ContentType.live ? 'Watch' : 'Details',
                ),
                onTap: () => Navigator.pop(context, 1),
              ),
              ListTile(
                title: Text(
                  host.list.contains(item)
                      ? 'Remove from My List'
                      : 'Add to My List',
                ),
                onTap: () => Navigator.pop(context, 2),
              ),
              if (e != null)
                ListTile(
                  title: const Text('Remove from Continue Watching'),
                  onTap: () => Navigator.pop(context, 3),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 1) await openCard(item, e);
    if (choice == 2) await host.list.toggle(item);
    if (choice == 3 && mounted) {
      await confirmHistoryRemoval(context, host.history, item);
    }
  }

  Future<void> openCard(ContentItem item, WatchEntry? entry) =>
      host.openItem(item, autoPlay: entry != null);

  Widget card(ContentItem item, [WatchEntry? entry]) => MobileCard(
    provider: provider,
    item: item,
    entry: entry,
    tap: () => openCard(item, entry),
    menu: () => menu(item, entry),
  );
  Widget row(
    MobileLayout l,
    String title,
    List<ContentItem> items, {
    List<WatchEntry>? entries,
    VoidCallback? all,
  }) {
    if (items.isEmpty) return const SizedBox.shrink();
    final width = entries == null ? l.poster : l.landscape;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(l.pad, 10, l.pad, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (all != null)
                TextButton(onPressed: all, child: const Text('View all')),
            ],
          ),
        ),
        SizedBox(
          height: entries == null
              ? width * 1.5 + l.caption
              : width * 9 / 16 +
                    l.caption +
                    (l.expanded
                        ? l.text.scale(12) * 2.6
                        : l.text.scale(13) * 1.5) +
                    4,
          child: ListView.separated(
            key: PageStorageKey((type, title)),
            padding: EdgeInsets.symmetric(horizontal: l.pad),
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) =>
                SizedBox(width: width, child: card(items[i], entries?[i])),
          ),
        ),
      ],
    );
  }

  Widget categoryRow(MobileLayout l, Category c) => FutureBuilder(
    future: cached.putIfAbsent(
      c.id,
      () => provider.getItems(c).then(allowed).then(order.newestFirst),
    ),
    builder: (_, s) {
      if (s.hasError) {
        return TextButton(
          onPressed: () => setState(() {
            cached.remove(c.id);
          }),
          child: Text('Retry ${c.name}'),
        );
      }
      if (!s.hasData) {
        return SizedBox(
          height: l.poster * 1.5,
          child: const Center(child: CircularProgressIndicator()),
        );
      }
      return row(l, c.name, s.data!.take(18).toList(), all: () => category(c));
    },
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      final l = MobileLayout(MediaQuery.of(context), width: b.maxWidth);
      return FutureBuilder(
        future: ready,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done && !homeReady) {
            return const Center(child: CircularProgressIndicator());
          }
          if (s.hasError) {
            return Center(
              child: FilledButton(
                onPressed: reset,
                child: const Text('Unable to load · Retry'),
              ),
            );
          }
          final sections = <Widget Function()>[
            if (type != null && types.isNotEmpty)
              () => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: l.pad),
                child: Row(
                  children: [
                    ActionChip(
                      label: Text('All ${type!.label}'),
                      onPressed: () => allTitles(type!),
                    ),
                    const SizedBox(width: 8),
                    ActionChip(
                      label: const Text('Categories ▾'),
                      onPressed: choose,
                    ),
                    const SizedBox(width: 8),
                    ActionChip(
                      label: const Text('Watchlist'),
                      onPressed: () => grid('Watchlist', () async => favorites),
                    ),
                  ],
                ),
              ),
            if (featured != null)
              () => FutureBuilder(
                future: featured,
                builder: (_, snap) {
                  final info = snap.data;
                  if (info == null) return SizedBox(height: l.hero);
                  return FutureBuilder(
                    future: history,
                    builder: (_, h) => MobileHero(
                      key: ValueKey((info.item.type, info.item.id)),
                      info: info,
                      resume:
                          h.data?.any(
                            (e) =>
                                e.item.id == info.item.id &&
                                e.item.type == info.item.type,
                          ) ??
                          false,
                      play: () => host.openItem(info.item, autoPlay: true),
                      details: () => host.openItem(info.item),
                    ),
                  );
                },
              ),
            () => FutureBuilder(
              future: history,
              builder: (_, h) {
                final entries =
                    h.data
                        ?.where((e) => type == null || type == e.item.type)
                        .toList() ??
                    [];
                return row(
                  l,
                  'Continue Watching',
                  entries.map((e) => e.item).toList(),
                  entries: entries,
                );
              },
            ),
            for (final t in types)
              if (failed.contains(t))
                () => TextButton(
                  onPressed: () => loadHomeRow(t, version),
                  child: Text('Retry ${t.label}'),
                )
              else if (!recent.containsKey(t))
                () => const LinearProgressIndicator()
              else
                () => row(
                  l,
                  fallback.contains(t) ? t.label : 'Recently Added ${t.label}',
                  recent[t]!,
                  all: () => allTitles(t),
                ),
            () => row(l, 'My List', favorites),
            if (savedFailed)
              () => TextButton(
                onPressed: refreshSaved,
                child: const Text('Retry My List'),
              ),
            if (type != null)
              () => row(
                l,
                'Top Rated',
                recent.values
                    .expand((list) => list)
                    .where((x) => (x.rating ?? 0) > 0)
                    .toList()
                  ..sort((a, b) => b.rating!.compareTo(a.rating!)),
              ),
            for (final c in categories)
              if (!host.parental.configured(c)) () => categoryRow(l, c),
            if (featured == null &&
                categories.isEmpty &&
                !savedFailed &&
                recent.length == types.length &&
                s.connectionState == ConnectionState.done)
              () => const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No titles available'),
              ),
          ];
          return RefreshIndicator(
            onRefresh: () async {
              cached.clear();
              progress();
              final updated = load(refresh: true);
              setState(() {
                ready = updated;
              });
              await updated.catchError((_) {});
            },
            child: ListView.builder(
              key: PageStorageKey('feed-$type'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 16),
              itemCount: sections.length,
              itemBuilder: (_, i) => sections[i](),
            ),
          );
        },
      );
    },
  );
}

class _TabletCatalog extends StatefulWidget {
  final _FeedState feed;
  final ContentType kind;
  final Future<List<ContentItem>> all;
  const _TabletCatalog({
    required this.feed,
    required this.kind,
    required this.all,
  });

  @override
  State<_TabletCatalog> createState() => _TabletCatalogState();
}

class _TabletCatalogState extends State<_TabletCatalog> {
  final search = TextEditingController();
  Timer? debounce;
  Category? selected;
  VoidCallback? release;
  String query = '';
  late final feed = widget.feed;
  late Future<List<ContentItem>> source = widget.all;
  late Future<List<ContentItem>> results = source;
  List<Category>? categories;

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    release?.call();
    super.dispose();
  }

  void apply() {
    final term = search.text.trim().toLowerCase();
    setState(() {
      query = term;
      results = term.isEmpty
          ? source
          : source.then(
              (items) => items
                  .where((item) => item.name.toLowerCase().contains(term))
                  .toList(),
            );
    });
  }

  Future<void> chooseCategory() async {
    FocusScope.of(context).unfocus();
    try {
      final rows = categories ??= feed.type == widget.kind
          ? feed.categories
          : await feed.provider.getCategories(widget.kind);
      if (!mounted) return;
      final index = await showModalBottomSheet<int>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView.builder(
            itemCount: rows.length + 1,
            itemBuilder: (_, i) {
              final c = i == 0 ? null : rows[i - 1];
              final active = c?.id == selected?.id;
              return ListTile(
                title: Text(c?.name ?? 'All categories'),
                selected: active,
                leading: c != null && feed.host.parental.configured(c)
                    ? const Icon(Icons.lock_outline)
                    : null,
                trailing: active ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, i),
              );
            },
          ),
        ),
      );
      if (!mounted || index == null) return;
      final next = index == 0 ? null : rows[index - 1];
      if (next?.id == selected?.id) return;
      final close = next == null
          ? null
          : await requestCategoryAccess(context, feed.provider, next);
      if (!mounted) {
        close?.call();
        return;
      }
      if (next != null && close == null) return;
      release?.call();
      release = close;
      selected = next;
      source = next == null
          ? widget.all
          : feed.provider.getItems(next).then(feed.order.newestFirst);
      debounce?.cancel();
      apply();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not load categories. Please retry.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('All ${widget.kind.label}', overflow: TextOverflow.ellipsis),
      actions: [
        TextButton.icon(
          onPressed: chooseCategory,
          icon: const Icon(Icons.filter_list),
          label: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * .35,
            ),
            child: Text(
              selected?.name ?? 'Categories',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    ),
    body: Column(
      children: [
        SafeArea(
          top: false,
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              controller: search,
              textInputAction: TextInputAction.search,
              onChanged: (_) {
                debounce?.cancel();
                debounce = Timer(const Duration(milliseconds: 250), apply);
              },
              onSubmitted: (_) {
                debounce?.cancel();
                apply();
              },
              decoration: InputDecoration(
                hintText: 'Search ${widget.kind.label.toLowerCase()}',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: ValueListenableBuilder(
                  valueListenable: search,
                  builder: (_, value, _) => value.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            debounce?.cancel();
                            search.clear();
                            apply();
                          },
                        ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: feed.gridBody(results, query: query, categoryId: selected?.id),
        ),
      ],
    ),
  );
}
