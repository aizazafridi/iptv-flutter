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
  List<ContentItem> favorites = [], live = [];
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
    if (type == null && provider.supportedTypes.contains(ContentType.live)) {
      LastLiveChannel.forProvider(provider).changes.addListener(refreshSaved);
    }
    host.parental.addListener(reset);
  }

  @override
  void dispose() {
    version++;
    host.history.removeListener(progress);
    host.list.removeListener(refreshSaved);
    if (type == null && provider.supportedTypes.contains(ContentType.live)) {
      LastLiveChannel.forProvider(
        provider,
      ).changes.removeListener(refreshSaved);
    }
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
  Future<void> refreshSaved() async {
    if (!mounted || recent.isEmpty && live.isEmpty && types.isNotEmpty) return;
    final ticket = ++savedVersion;
    final policy = version;
    try {
      final (fav, last) = await savedItems();
      if (!mounted || policy != version || ticket != savedVersion) return;
      setState(() {
        favorites = fav;
        live = last;
      });
    } catch (_) {
      // Keep the previous snapshot until the next provider refresh.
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
  Future<(List<ContentItem>, List<ContentItem>)> savedItems() async {
    final saved = <ContentItem>[];
    for (final t in types) {
      saved.addAll(await host.list.items(t));
    }
    final chans = <ContentItem>[];
    if (type == null && provider.supportedTypes.contains(ContentType.live)) {
      saved.addAll(await host.list.items(ContentType.live));
      chans.addAll(
        await LastLiveChannel.forProvider(provider).recentChannels(),
      );
    }
    final fav = await allowed(await host.visible(saved));
    final last = await allowed(await host.visible(chans));
    return (fav, last);
  }

  Future<void> load({bool refresh = false}) async {
    final ticket = ++version;
    await host.parental.load();
    final data = <ContentType, List<ContentItem>>{};
    final missing = <ContentType>{};
    for (final t in types) {
      final rows = await RecentCatalogCache.load(provider, t, refresh: refresh);
      if (rows.isEmpty) missing.add(t);
      data[t] = rows.isEmpty
          ? (await allowed(
              await RecentCatalogCache.loadAll(provider, t),
            )).take(20).toList()
          : await allowed(rows);
    }
    final (fav, last) = await savedItems();
    final groups = type == null || types.isEmpty
        ? <Category>[]
        : await provider.getCategories(type!);
    if (!mounted || ticket != version) return;
    fallback = missing;
    favorites = fav;
    live = last;
    recent = data;
    categories = groups;
    final first =
        data.values.expand((x) => x).firstOrNull ??
        fav.where((e) => e.type != ContentType.live).firstOrNull;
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

  Future<void> grid(
    String title,
    Future<List<ContentItem>> Function() source,
  ) async {
    final data = source().then(order.newestFirst);
    await host.push(
      Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: FutureBuilder(
            future: data,
            builder: (context, s) {
              if (s.hasError) {
                return const Center(child: Text('Could not load titles.'));
              }
              if (!s.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final rows = s.data!;
              if (rows.isEmpty) {
                return const Center(child: Text('No titles here yet'));
              }
              return LayoutBuilder(
                builder: (context, b) {
                  final l = MobileLayout(
                    MediaQuery.of(context),
                    width: b.maxWidth,
                  );
                  return GridView.builder(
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
        ),
      ),
    );
  }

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
    if (choice == 1) await host.openItem(item);
    if (choice == 2) await host.list.toggle(item);
    if (choice == 3 && mounted) {
      await confirmHistoryRemoval(context, host.history, item);
    }
  }

  Widget card(
    ContentItem item, [
    WatchEntry? entry,
    bool compactChannel = false,
  ]) => MobileCard(
    provider: provider,
    item: item,
    entry: entry,
    compactChannel: compactChannel,
    tap: () => host.openItem(item, autoPlay: entry != null),
    menu: () => menu(item, entry),
  );
  Widget row(
    MobileLayout l,
    String title,
    List<ContentItem> items, {
    List<WatchEntry>? entries,
    bool compactChannels = false,
    VoidCallback? all,
  }) {
    if (items.isEmpty) return const SizedBox.shrink();
    final width = compactChannels
        ? (l.poster * .8).clamp(64.0, 112.0)
        : entries == null
        ? l.poster
        : l.landscape;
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
              ? width * (compactChannels ? 1 : 1.5) + l.caption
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
            itemBuilder: (_, i) => SizedBox(
              width: width,
              child: card(items[i], entries?[i], compactChannels),
            ),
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
          if (s.hasError) {
            return Center(
              child: FilledButton(
                onPressed: reset,
                child: const Text('Unable to load · Retry'),
              ),
            );
          }
          if (s.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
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
                      onPressed: () => grid(
                        type!.label,
                        () => RecentCatalogCache.loadAll(
                          provider,
                          type!,
                        ).then(allowed),
                      ),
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
            if (type == null &&
                provider.supportedTypes.contains(ContentType.live)) ...[
              () => row(
                l,
                'Recently Watched Live TV Channels',
                live,
                compactChannels: true,
              ),
              () => SizedBox(
                height: 212,
                child: OnNowPanel(provider: provider, onOpen: host.openItem),
              ),
            ],
            for (final t in types)
              () => row(
                l,
                fallback.contains(t) ? t.label : 'Recently Added ${t.label}',
                recent[t]!,
                all: () => grid(
                  t.label,
                  () => RecentCatalogCache.loadAll(provider, t).then(allowed),
                ),
              ),
            () => row(l, 'My List', favorites),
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
            if (featured == null && categories.isEmpty)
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
