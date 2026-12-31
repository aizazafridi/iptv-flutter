import 'dart:async';
import 'mobile_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../../application/category_locks.dart';
import '../../application/my_list.dart';
import '../../data/last_live_channel.dart';
import '../../data/locked_provider.dart';
import '../../domain/iptv_provider.dart';
import '../../domain/models.dart';
import '../title_access.dart';
import '../my_list_button.dart';
import '../shared_artwork_image.dart';
import '../stremora_theme.dart';
import '../player_screen.dart';
import '../live_favourite_dialogs.dart';
import '../live_group_manager.dart';
import '../../application/live_favourite_groups.dart';
import '../../playback/playback_engine.dart';

part 'tablet_live.dart';
part 'tablet_channels.dart';
part 'tablet_guide.dart';

/// The visible phone list, in its existing display order. Keep its source
/// for clearing a search in View all without another catalog request.
class PhoneChannels {
  final List<ContentItem> rows;
  final List<ContentItem>? source;
  final Map<String, Future<List<EpgProgramme>>>? programmes;
  final String label, filter, query;
  final Category? category;
  const PhoneChannels({
    required this.rows,
    required this.label,
    this.category,
    this.filter = 'All',
    this.query = '',
    this.source,
    this.programmes,
  });
  bool get saved => filter == 'Favorites' || filter.startsWith('group:');
  String get groupId => filter.startsWith('group:')
      ? filter.substring(6)
      : LiveFavouriteGroups.all;
}

class MobileLive extends StatefulWidget {
  final Future<void> Function(ContentItem, PhoneChannels)? onPhoneTune;
  final PhoneChannels? initialList;
  final IptvProvider provider;
  final Future<void> Function(ContentItem)? tune;
  final bool tablet;
  final ContentItem? initialChannel;
  final PlaybackEngine Function()? engineFactory;
  final bool guide, active;
  final ContentItem? playing;
  final Future<List<EpgProgramme>>? playingGuide;
  const MobileLive({
    super.key,
    required this.provider,
    required this.tune,
    this.onPhoneTune,
    this.initialList,
    this.playing,
    this.playingGuide,
    this.active = true,
    this.guide = false,
  }) : tablet = false,
       initialChannel = null,
       engineFactory = null;
  const MobileLive._tablet({
    super.key,
    required this.provider,
    this.guide = false,
    this.initialChannel,
    this.engineFactory,
  }) : tablet = true,
       onPhoneTune = null,
       initialList = null,
       active = true,
       playing = null,
       playingGuide = null,
       tune = null;
  @override
  State<MobileLive> createState() => _MobileLiveState();
}

class _MobileLiveState extends State<MobileLive> {
  late final p = widget.provider;
  late final locks = CategoryLocks.forProvider(p);
  late final favorites = MyList.forProvider(p);
  late final last = LastLiveChannel.forProvider(p);
  final guides = <String, Future<List<EpgProgramme>>>{};
  final lanes = [Future<void>.value(), Future<void>.value()];
  int lane = 0;
  int day = 0;
  final timeline = ValueNotifier<double>(initialOffset());
  static double initialOffset() {
    final now = DateTime.now();
    return (now.difference(DateTime(now.year, now.month, now.day)).inMinutes -
                20)
            .clamp(0, 1440) *
        3.0;
  }

  DateTime get midnight {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + day);
  }

  Timer? clock;
  String query = '', filter = 'All';
  final input = TextEditingController();
  Timer? debounce;
  Category? category;
  VoidCallback? release;
  late Future<List<ContentItem>> data = load();
  @override
  void initState() {
    super.initState();
    final initial = widget.initialList;
    if (initial != null) {
      category = initial.category;
      filter = initial.filter;
      query = initial.query;
      input.text = query;
      if (initial.programmes != null) guides.addAll(initial.programmes!);
      data = Future.value(initial.source ?? initial.rows);
    }
    if (widget.guide || widget.tablet) {
      clock = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted && widget.active) setState(() {});
      });
    }
    locks.addListener(restrict);
    favorites.addListener(refreshList);
    last.changes.addListener(refreshList);
  }

  @override
  void didUpdateWidget(MobileLive old) {
    super.didUpdateWidget(old);
    if (old.active &&
        !widget.active &&
        category != null &&
        locks.configured(category!)) {
      restrict();
    }
  }

  void refreshList() {
    if (mounted && category == null && filter != 'All' && filter != 'Search') {
      reload();
    }
  }

  void restrict() {
    categoryData = null;
    if (mounted) {
      release?.call();
      release = null;
      category = null;
      filter = 'All';
      reload();
    }
  }

  void reload() {
    setState(() {
      data = load();
    });
  }

  @override
  void dispose() {
    clock?.cancel();
    timeline.dispose();
    locks.removeListener(restrict);
    favorites.removeListener(refreshList);
    last.changes.removeListener(refreshList);
    release?.call();
    input.dispose();
    debounce?.cancel();
    super.dispose();
  }

  Future<List<ContentItem>> load() async {
    await locks.load();
    final c = category;
    if (c != null) return p.getItems(c);
    if (filter == 'All') {
      return locks.visibleItems(
        await p.getAllItems(ContentType.live),
        excludeConfiguredLocks: true,
      );
    }
    final saved = filter == 'Favorites' || filter.startsWith('group:')
        ? await favorites.items(ContentType.live)
        : await last.recentChannels();
    final items =
        filter.startsWith('group:') ||
            (widget.tablet || widget.onPhoneTune != null) &&
                filter == 'Favorites'
        ? favorites.groups.channels(
            filter.startsWith('group:')
                ? filter.substring(6)
                : LiveFavouriteGroups.all,
            saved,
          )
        : saved;
    if (p is LockedProvider) {
      return (p as LockedProvider).visibleSavedItems(
        items,
        excludeConfiguredLocks: true,
      );
    }
    return locks.visibleItems(items, excludeConfiguredLocks: true);
  }

  final failedGuides = <String>{};
  Future<List<EpgProgramme>> guide(ContentItem channel) =>
      channel.id == widget.playing?.id && widget.playingGuide != null
      ? widget.playingGuide!
      : guides.putIfAbsent(channel.id, () {
          final i = lane++ % lanes.length;
          final task = lanes[i].then((_) async {
            if (!mounted ||
                p is! EpgProvider ||
                widget.tablet && !guides.containsKey(channel.id)) {
              return <EpgProgramme>[];
            }
            try {
              final result = await (p as EpgProvider).getEpg(channel);
              failedGuides.remove(channel.id);
              return result;
            } catch (_) {
              if (widget.tablet && guides.containsKey(channel.id)) {
                failedGuides.add(channel.id);
              }
              return <EpgProgramme>[];
            }
          });
          lanes[i] = task.then<void>((_) {});
          if (guides.length >= 80) {
            failedGuides.remove(guides.keys.first);
            guides.remove(guides.keys.first);
          }
          return task;
        });
  Future<List<Category>>? categoryData;
  Future<List<Category>> loadCategories() =>
      categoryData ??= p.getCategories(ContentType.live);
  Future<void> categories([Category? chosen]) async {
    try {
      final rows =
          !widget.tablet &&
              MobileLayout.classify(MediaQuery.sizeOf(context)) ==
                  TouchWidth.compact
          ? await p.getCategories(ContentType.live)
          : await loadCategories();
      if (!mounted) return;
      final c =
          chosen ??
          await showModalBottomSheet<Category>(
            context: context,
            useSafeArea: true,
            builder: (context) => SafeArea(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text(rows[i].name),
                  onTap: () => Navigator.pop(context, rows[i]),
                ),
              ),
            ),
          );
      if (!mounted || c == null) return;
      final close = await requestCategoryAccess(context, p, c);
      if (close == null) return;
      if (!mounted) {
        close();
        return;
      }
      release?.call();
      release = close;
      if (widget.tablet || widget.onPhoneTune != null) filter = 'All';
      category = c;
      reload();
    } catch (_) {
      categoryData = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open channels')),
        );
      }
    }
  }

  String time(DateTime date) =>
      TimeOfDay.fromDateTime(date.toLocal()).format(context);
  List<EpgProgramme> onDay(List<EpgProgramme> list) {
    final start = midnight;
    final end = DateTime(start.year, start.month, start.day + 1);
    return list
        .where(
          (e) =>
              e.end.isAfter(start) &&
              e.start.isBefore(end) &&
              e.end.isAfter(e.start),
        )
        .toList();
  }

  Widget track(List<EpgProgramme> programs, ContentItem c, DateTime now) {
    final start = midnight;
    final end = DateTime(start.year, start.month, start.day + 1);
    final width = end.difference(start).inMinutes * 3.0;
    double x(DateTime t) =>
        (t.difference(start).inSeconds / 20).clamp(0.0, width);
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(16) * 3.9 + 36,
      child: _GuideTrack(
        offset: timeline,
        child: SizedBox(
          width: width,
          child: Stack(
            children: [
              for (final e in programs)
                Positioned(
                  left: x(e.start),
                  right: width - x(e.end),
                  top: 0,
                  bottom: 0,
                  child: Card(
                    color: e.isCurrent(now)
                        ? context.skin.accent.withValues(alpha: .2)
                        : null,
                    child: InkWell(
                      onTap: () => agenda(c, [e]),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Text(
                          '${time(e.start)}\n${e.title}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
              if (day == 0)
                Positioned(
                  left: x(now),
                  width: 2,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: ColoredBox(color: context.skin.accent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> agenda(ContentItem c, List<EpgProgramme> rows) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => FractionallySizedBox(
        heightFactor: .8,
        child: SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: Text(c.name),
                trailing: FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    play(c);
                  },
                  child: const Text('Watch'),
                ),
              ),
              if (widget.tablet)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TabletListAction(
                    provider: p,
                    channel: c,
                    showLabel: true,
                  ),
                ),
              if (rows.isEmpty)
                ListTile(
                  title: Text(
                    widget.tablet
                        ? 'No program information'
                        : 'Schedule unavailable',
                  ),
                ),
              for (final e in rows)
                ExpansionTile(
                  title: Text(e.title),
                  subtitle: Text('${time(e.start)} – ${time(e.end)}'),
                  initiallyExpanded:
                      (MobileLayout.classify(MediaQuery.sizeOf(ctx)) !=
                              TouchWidth.compact &&
                          rows.length == 1) ||
                      e.isCurrent(DateTime.now()),
                  children: [ListTile(title: Text(e.description))],
                ),
            ],
          ),
        ),
      ),
    );
  }

  PhoneChannels? phoneList;
  Future<void> play(ContentItem channel) {
    final list = phoneList;
    if (widget.onPhoneTune != null && list != null) {
      return widget.onPhoneTune!(channel, list);
    }
    return widget.tune!(channel);
  }

  Widget tile(ContentItem c, bool wide) => FutureBuilder(
    key: ValueKey(c.id),
    future: guide(c),
    builder: (context, s) {
      final all = s.data ?? [];
      final now = DateTime.now();
      final programs = widget.guide
          ? onDay(all)
          : all.where((e) => e.end.isAfter(now)).take(2).toList();
      final logo = c.artwork;
      final name = ListTile(
        selected: widget.playing?.id == c.id,
        selectedColor: context.skin.accent,
        selectedTileColor: context.skin.accent.withValues(alpha: .14),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        leading: logo == null
            ? const Icon(Icons.live_tv)
            : SizedBox(
                width: 42,
                child: SharedArtworkImage(
                  imageUrl: logo.toString(),
                  fit: BoxFit.contain,
                ),
              ),
        title: Text(c.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        onTap: () => play(c),
        onLongPress: () => agenda(c, programs),
        trailing: MyListButton(provider: p, item: c, compact: true),
        subtitle: wide
            ? null
            : Text(
                programs.isEmpty
                    ? 'Schedule unavailable'
                    : programs
                          .take(2)
                          .map(
                            (e) =>
                                "${e.isCurrent(now) ? 'Now ' : ''}${time(e.start)}  ${e.title}",
                          )
                          .join('\n'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
      );
      if (wide) {
        return Row(
          children: [
            SizedBox(width: 255, child: name),
            Expanded(
              child: programs.isEmpty
                  ? const Text('Schedule unavailable')
                  : track(programs, c, now),
            ),
          ],
        );
      }
      return Column(
        children: [
          name,
          if (widget.guide)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => agenda(c, programs),
                child: const Text('Schedule'),
              ),
            ),
        ],
      );
    },
  );
  Widget categoryPane() => FutureBuilder(
    future: loadCategories(),
    builder: (context, s) {
      if (s.hasError) {
        return Center(
          child: TextButton(
            onPressed: () => setState(() => categoryData = null),
            child: const Text('Retry categories'),
          ),
        );
      }
      final rows = s.data;
      if (rows == null) return const Center(child: CircularProgressIndicator());
      return ListView.builder(
        primary: false,
        key: const PageStorageKey('live-categories'),
        itemCount: rows.length,
        itemBuilder: (_, i) => ListTile(
          selected: category?.id == rows[i].id,
          selectedTileColor: context.skin.accent.withValues(alpha: .14),
          title: Text(
            rows[i].name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => categories(rows[i]),
        ),
      );
    },
  );

  Widget timelineHeader() {
    final start = midnight;
    final hours = DateTime(
      start.year,
      start.month,
      start.day + 1,
    ).difference(start).inHours;
    return Material(
      color: context.skin.surface,
      child: Row(
        children: [
          const SizedBox(
            width: 255,
            child: Padding(
              padding: EdgeInsets.only(left: 16),
              child: Text('Channels'),
            ),
          ),
          Expanded(
            child: _GuideTrack(
              offset: timeline,
              child: Row(
                children: [
                  for (int i = 0; i < hours; i++)
                    SizedBox(
                      width: 180,
                      child: Text(
                        time(start.add(Duration(hours: i))),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final layout = MobileLayout(MediaQuery.of(context));
      final timelineVisible =
          widget.guide &&
          (bounds.maxWidth >= 680 ||
              (layout.expanded && bounds.maxWidth >= 560));
      final side = !widget.guide && layout.dual && bounds.maxWidth >= 490;
      return Row(
        children: [
          SizedBox(
            width: side ? (bounds.maxWidth * .32).clamp(176, 260) : 0,
            child: side
                ? Material(color: context.skin.sidebar, child: categoryPane())
                : null,
          ),
          Expanded(child: channelList(timelineVisible, layout.expanded)),
        ],
      );
    },
  );

  Widget channelList(bool timelineVisible, bool tablet) => FutureBuilder(
    future: data,
    builder: (context, s) {
      final rows = s.data ?? [];
      final matches = query.isEmpty
          ? rows
          : rows.where((x) => x.name.toLowerCase().contains(query)).toList();
      final phone = widget.onPhoneTune != null && !tablet;
      if (phone) {
        final title =
            category?.name ??
            switch (filter) {
              'Favorites' => 'My List',
              'Recent' => 'Recently Watched',
              'All' => 'All Channels',
              'Search' => 'Search results',
              _ => favorites.groups.name(filter.substring(6)),
            };
        phoneList = PhoneChannels(
          rows: matches,
          programmes: guides,
          source: rows,
          category: category,
          filter: filter,
          query: query,
          label: query.isEmpty || filter == 'Search'
              ? title
              : 'Search · $title',
        );
      } else {
        phoneList = null;
      }
      return CustomScrollView(
        key: PageStorageKey((filter, category?.id)),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: tablet
                        ? MobileLayout.fieldWidth
                        : double.infinity,
                  ),
                  child: TextField(
                    controller: input,
                    decoration: InputDecoration(
                      hintText: 'Search channels',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          debounce?.cancel();
                          input.clear();
                          setState(() => query = '');
                        },
                      ),
                    ),
                    onChanged: (v) {
                      debounce?.cancel();
                      debounce = Timer(
                        const Duration(milliseconds: 250),
                        () => setState(() => query = v.toLowerCase().trim()),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final f in [
                    'All',
                    'Favorites',
                    'Recent',
                    if (phone && phoneList!.saved)
                      for (final g in favorites.groups.groups) 'group:${g.id}',
                    if (phone &&
                        phoneList!.saved &&
                        favorites.groups.groups.isNotEmpty)
                      'group:${LiveFavouriteGroups.ungrouped}',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ChoiceChip(
                        label: Text(
                          phone && f == 'Favorites'
                              ? 'My List'
                              : f.startsWith('group:')
                              ? favorites.groups.name(f.substring(6))
                              : f,
                        ),
                        selected: category == null && filter == f,
                        onSelected: (_) {
                          release?.call();
                          release = null;
                          category = null;
                          filter = f;
                          reload();
                        },
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: ActionChip(
                      label: Text(category?.name ?? 'Categories ▾'),
                      onPressed: categories,
                    ),
                  ),
                  if (widget.guide)
                    DropdownButton<int>(
                      value: day,
                      items: [
                        for (int i = -1; i <= 6; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text(
                              i == 0
                                  ? 'Today'
                                  : MaterialLocalizations.of(
                                      context,
                                    ).formatShortDate(
                                      DateTime.now().add(Duration(days: i)),
                                    ),
                            ),
                          ),
                      ],
                      onChanged: (i) => setState(() {
                        day = i!;
                        timeline.value = day == 0 ? initialOffset() : 0;
                      }),
                    ),
                ],
              ),
            ),
          ),
          if (timelineVisible && tablet)
            PinnedHeaderSliver(
              child: SizedBox(
                height: MediaQuery.textScalerOf(context).scale(16) * 1.5 + 24,
                child: timelineHeader(),
              ),
            ),
          if (s.connectionState != ConnectionState.done)
            const SliverToBoxAdapter(child: LinearProgressIndicator())
          else if (s.hasError)
            SliverToBoxAdapter(
              child: TextButton(
                onPressed: reload,
                child: const Text('Retry channels'),
              ),
            )
          else if (matches.isEmpty)
            const SliverToBoxAdapter(
              child: ListTile(title: Text('No channels found')),
            )
          else
            SliverList.builder(
              itemCount: matches.length,
              itemBuilder: (_, i) => tile(matches[i], timelineVisible),
            ),
        ],
      );
    },
  );
}

/// Share the time axis while each lazily mounted channel owns its scroll position.
class _GuideTrack extends StatefulWidget {
  final ValueNotifier<double> offset;
  final Widget child;
  const _GuideTrack({required this.offset, required this.child});
  @override
  State<_GuideTrack> createState() => _GuideTrackState();
}

class _GuideTrackState extends State<_GuideTrack> {
  late final controller = ScrollController(
    initialScrollOffset: widget.offset.value,
    keepScrollOffset: false,
  );
  bool following = false;
  @override
  void initState() {
    super.initState();
    widget.offset.addListener(follow);
    controller.addListener(publish);
  }

  void publish() {
    if (!following && controller.hasClients) {
      widget.offset.value = controller.offset;
    }
  }

  void follow() {
    if (!controller.hasClients || !controller.position.hasContentDimensions) {
      return;
    }
    final target = widget.offset.value.clamp(
      0.0,
      controller.position.maxScrollExtent,
    );
    if ((controller.offset - target).abs() < .5) return;
    following = true;
    controller.jumpTo(target);
    following = false;
  }

  @override
  void dispose() {
    widget.offset.removeListener(follow);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: controller,
    scrollDirection: Axis.horizontal,
    physics: const ClampingScrollPhysics(),
    child: widget.child,
  );
}
