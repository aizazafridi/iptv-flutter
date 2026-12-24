import 'dart:async';
import 'package:flutter/material.dart';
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

class MobileLive extends StatefulWidget {
  final IptvProvider provider;
  final Future<void> Function(ContentItem) tune;
  final bool guide, active;
  const MobileLive({
    super.key,
    required this.provider,
    required this.tune,
    this.active = true,
    this.guide = false,
  });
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
    if (widget.guide) {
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
    if (mounted && category == null && filter != 'All') reload();
  }

  void restrict() {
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
    final saved = filter == 'Favorites'
        ? await favorites.items(ContentType.live)
        : await last.recentChannels();
    if (p is LockedProvider) {
      return (p as LockedProvider).visibleSavedItems(
        saved,
        excludeConfiguredLocks: true,
      );
    }
    return locks.visibleItems(saved, excludeConfiguredLocks: true);
  }

  Future<List<EpgProgramme>> guide(ContentItem channel) =>
      guides.putIfAbsent(channel.id, () {
        final i = lane++ % lanes.length;
        final task = lanes[i].then((_) async {
          if (!mounted || p is! EpgProvider) return <EpgProgramme>[];
          try {
            return await (p as EpgProvider).getEpg(channel);
          } catch (_) {
            return <EpgProgramme>[];
          }
        });
        lanes[i] = task.then<void>((_) {});
        if (guides.length >= 80) guides.remove(guides.keys.first);
        return task;
      });
  Future<void> categories() async {
    try {
      final rows = await p.getCategories(ContentType.live);
      if (!mounted) return;
      final c = await showModalBottomSheet<Category>(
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
      category = c;
      reload();
    } catch (_) {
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
                    widget.tune(c);
                  },
                  child: const Text('Watch'),
                ),
              ),
              if (rows.isEmpty)
                const ListTile(title: Text('Schedule unavailable')),
              for (final e in rows)
                ExpansionTile(
                  title: Text(e.title),
                  subtitle: Text('${time(e.start)} – ${time(e.end)}'),
                  initiallyExpanded: e.isCurrent(DateTime.now()),
                  children: [ListTile(title: Text(e.description))],
                ),
            ],
          ),
        ),
      ),
    );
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
        onTap: () => widget.tune(c),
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
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (context, s) {
      final rows = s.data ?? [];
      final matches = query.isEmpty
          ? rows
          : rows.where((x) => x.name.toLowerCase().contains(query)).toList();
      return CustomScrollView(
        key: PageStorageKey((filter, category?.id)),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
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
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final f in ['All', 'Favorites', 'Recent'])
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ChoiceChip(
                        label: Text(f),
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
              itemBuilder: (_, i) => tile(
                matches[i],
                widget.guide && MediaQuery.sizeOf(context).width >= 680,
              ),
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
