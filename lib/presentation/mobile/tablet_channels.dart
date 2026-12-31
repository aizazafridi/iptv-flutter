part of 'mobile_live.dart';

class TabletListAction extends StatelessWidget {
  final IptvProvider provider;
  final ContentItem channel;
  final bool showLabel;
  const TabletListAction({
    super.key,
    required this.provider,
    required this.channel,
    this.showLabel = false,
  });

  @override
  Widget build(BuildContext context) {
    final list = MyList.forProvider(provider);
    return ListenableBuilder(
      listenable: list,
      builder: (ctx, _) {
        final saved = list.contains(channel);
        final label = saved ? 'Manage My List' : 'Add to My List';
        final icon = Icon(
          saved ? Icons.check_circle : Icons.add_circle_outline,
          color: saved ? ctx.skin.label : ctx.skin.secondaryText,
        );
        Future<void> edit() async {
          try {
            await showLiveFavouriteDialog(ctx, provider, channel, tablet: true);
          } catch (_) {
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text('Could not update My List. Please retry.'),
                ),
              );
            }
          }
        }

        if (showLabel) {
          return TextButton.icon(
            onPressed: edit,
            icon: icon,
            label: Text(label),
          );
        }
        return IconButton(tooltip: label, onPressed: edit, icon: icon);
      },
    );
  }
}

extension _TabletChannels on _TabletLiveState {
  static const labels = {
    'All': 'All Channels',
    'Favorites': 'My List',
    'Recent': 'Recently Watched',
  };
  String get selectedLabel =>
      category?.name ??
      labels[filter] ??
      favorites.groups.name(filter.substring(6));

  Widget groupFilters() => ListenableBuilder(
    listenable: favorites,
    builder: (ctx, _) {
      final groups = favorites.groups;
      Widget chip(String key, String label) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text(label),
          selected: filter == key,
          onSelected: (_) => choose(key),
        ),
      );
      return Material(
        color: ctx.skin.surface,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Manage Groups',
              icon: const Icon(Icons.folder_open_outlined),
              onPressed: () async {
                try {
                  await openLiveGroupManager(ctx, p, tablet: true);
                } catch (_) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Could not open My List groups. Please retry.',
                        ),
                      ),
                    );
                  }
                }
              },
            ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    chip('Favorites', 'All saved'),
                    for (final g in groups.groups)
                      chip('group:${g.id}', g.name),
                    chip('group:${LiveFavouriteGroups.ungrouped}', 'Ungrouped'),
                    TextButton.icon(
                      onPressed: () => showLiveGroupName(ctx, groups),
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('Create New Group'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  void choose(String key) {
    release?.call();
    release = null;
    category = null;
    filter = key;
    reload();
  }

  Widget categorySidebar({BuildContext? sheet, StateSetter? updateSheet}) {
    void select(VoidCallback callback) {
      if (sheet != null) Navigator.pop(sheet);
      callback();
    }

    Widget option(String title, bool selected, VoidCallback action) => Material(
      color: selected ? context.skin.selected : Colors.transparent,
      child: ListTile(
        selected: selected,
        selectedColor: context.skin.label,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        title: Text(title),
        trailing: selected ? const Icon(Icons.check, size: 18) : null,
        onTap: () => select(action),
      ),
    );
    return ColoredBox(
      color: context.skin.sidebar,
      child: FutureBuilder(
        future: loadCategories(),
        builder: (context, s) {
          final rows = s.data ?? [];
          final fixed = [
            for (final entry in labels.entries)
              option(
                entry.value,
                entry.key == 'Favorites'
                    ? myListActive
                    : category == null && filter == entry.key,
                () => choose(entry.key),
              ),
            const Divider(height: 1),
            if (s.hasError)
              TextButton(
                onPressed: () {
                  retryCategories();
                  updateSheet?.call(() {});
                },
                child: const Text('Retry categories'),
              )
            else if (!s.hasData)
              const LinearProgressIndicator(),
          ];
          return ListView.builder(
            primary: false,
            key: const PageStorageKey('tablet-categories'),
            itemCount: fixed.length + rows.length,
            itemBuilder: (_, i) {
              if (i < fixed.length) return fixed[i];
              final c = rows[i - fixed.length];
              return option(c.name, category?.id == c.id, () => categories(c));
            },
          );
        },
      ),
    );
  }

  void showCategories() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(ctx).height * .65,
        child: StatefulBuilder(
          builder: (_, update) =>
              categorySidebar(sheet: ctx, updateSheet: update),
        ),
      ),
    ),
  );

  Widget categoryChips() => Row(
    children: [
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              for (final f in labels.keys)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(f == 'Favorites' ? 'My List' : f),
                    selected: f == 'Favorites'
                        ? myListActive
                        : category == null && filter == f,
                    onSelected: (_) => choose(f),
                  ),
                ),
            ],
          ),
        ),
      ),
      ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .4,
        ),
        child: TextButton.icon(
          onPressed: showCategories,
          icon: const Icon(Icons.expand_more),
          label: Text(
            category != null ? selectedLabel : 'Categories',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ],
  );

  Widget logo(ContentItem c, {double size = 42}) {
    final missing = Icon(Icons.live_tv_outlined, color: context.skin.mutedText);
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.skin.secondarySurface,
        borderRadius: BorderRadius.circular(context.skin.radius(8)),
      ),
      child: c.artwork == null
          ? missing
          : SharedArtworkImage(
              imageUrl: c.artwork.toString(),
              fit: BoxFit.contain,
              placeholder: (_, _) => missing,
              errorWidget: (_, _, _) => missing,
            ),
    );
  }

  Widget channelInfo(ContentItem c) => Material(
    color: context.skin.surface,
    child: FutureBuilder(
      key: ValueKey(c.id),
      future: guide(c),
      builder: (context, s) {
        final now = DateTime.now();
        final programmes = s.data ?? [];
        final airing = programmes.where((e) => e.isCurrent(now)).firstOrNull;
        final upcoming = programmes
            .where((e) => e.start.isAfter(now))
            .firstOrNull;
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  logo(c),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.name,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        FutureBuilder(
                          future: loadCategories(),
                          builder: (context, s) {
                            final name = s.data
                                ?.where((e) => e.id == c.categoryId)
                                .firstOrNull
                                ?.name;
                            return Text(
                              ['LIVE', ?name].join(' · '),
                              style: TextStyle(
                                color: context.skin.label,
                                fontSize: 12,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  TabletListAction(
                    provider: p,
                    channel: c,
                    showLabel:
                        MediaQuery.sizeOf(context).width >= 600 &&
                        MediaQuery.textScalerOf(context).scale(14) < 20 &&
                        !(MediaQuery.orientationOf(context) ==
                                Orientation.landscape &&
                            MediaQuery.sizeOf(context).width < 1100),
                  ),
                  IconButton(
                    tooltip: 'Channel information',
                    icon: const Icon(Icons.info_outline),
                    onPressed: () => agenda(c, programmes),
                  ),
                ],
              ),
              if (airing != null) ...[
                Text(airing.title),
                LinearProgressIndicator(
                  value:
                      (now.difference(airing.start).inMilliseconds /
                              airing.end
                                  .difference(airing.start)
                                  .inMilliseconds)
                          .clamp(0, 1),
                  minHeight: 3,
                ),
              ],
              if (upcoming != null)
                Text(
                  'Next · ${time(upcoming.start)}  ${upcoming.title}',
                  style: TextStyle(color: context.skin.secondaryText),
                ),
            ],
          ),
        );
      },
    ),
  );

  Widget channelListView() => FutureBuilder(
    future: data,
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (s.hasError) {
        return Center(
          child: TextButton(
            onPressed: reload,
            child: const Text('Retry channels'),
          ),
        );
      }
      final rows = s.data ?? [];
      final matches = filtered(rows);
      if (matches.isEmpty) {
        return Center(
          child: SingleChildScrollView(
            child: Text(
              query.isNotEmpty
                  ? 'No channels match your search.'
                  : myListActive
                  ? filter == 'Favorites'
                        ? 'My List is empty. Use + to add a channel.'
                        : 'No channels in this group.'
                  : 'No channels found',
              textAlign: TextAlign.center,
            ),
          ),
        );
      }
      final list = ListView.builder(
        key: PageStorageKey((inGuide, filter, category?.id, query)),
        primary: false,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        scrollCacheExtent: const ScrollCacheExtent.pixels(120),
        itemCount: matches.length,
        itemBuilder: (_, i) {
          final c = matches[i];
          return FutureBuilder(
            key: ValueKey(c.id),
            future: guide(c),
            builder: (context, s) {
              final now = DateTime.now();
              final items = s.data ?? [];
              if (inGuide) {
                return programmeRow(
                  c,
                  items,
                  s.connectionState != ConnectionState.done,
                  now,
                );
              }
              final title = items
                  .where((e) => e.isCurrent(now))
                  .firstOrNull
                  ?.title;
              return channelRow(c, title, items);
            },
          );
        },
      );
      if (!inGuide) return list;
      return LayoutBuilder(
        builder: (_, b) => Column(
          children: [
            if (b.maxHeight > 150) guideHeader(matches),
            Expanded(child: list),
          ],
        ),
      );
    },
  );

  Widget channelRow(
    ContentItem c,
    String? title,
    List<EpgProgramme> items, {
    bool fixed = false,
  }) {
    final playing = c.id == current?.id;
    final skin = context.skin;
    return Semantics(
      selected: playing,
      child: Material(
        color: playing ? skin.selected : skin.background,
        child: InkWell(
          onTap: () => play(c),
          onLongPress: () => agenda(c, items),
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  width: 3,
                  color: playing ? skin.accent : Colors.transparent,
                ),
                bottom: BorderSide(color: skin.divider, width: .5),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  if (playing)
                    Icon(
                      Icons.equalizer,
                      semanticLabel: 'Playing',
                      color: skin.label,
                      size: 20,
                    ),
                  logo(c, size: fixed ? 32 : 42),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: Tooltip(
                            message: c.name,
                            child: Text(
                              c.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: playing ? skin.label : skin.text,
                              ),
                            ),
                          ),
                        ),
                        if (title != null)
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: skin.secondaryText,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!fixed)
                    TabletListAction(
                      provider: p,
                      channel: c,
                      showLabel:
                          box.maxWidth >=
                          340 + MediaQuery.textScalerOf(context).scale(14) * 11,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
