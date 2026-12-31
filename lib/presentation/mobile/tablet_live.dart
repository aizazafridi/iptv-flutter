part of 'mobile_live.dart';

class TabletLive extends MobileLive {
  const TabletLive({
    super.key,
    required super.provider,
    super.guide,
    super.initialChannel,
    super.engineFactory,
  }) : super._tablet();

  @override
  State<MobileLive> createState() => _TabletLiveState();
}

class _TabletLiveState extends _MobileLiveState {
  late bool inGuide = widget.guide;
  bool searching = false, resolving = false;
  Widget? player;
  ContentItem? current, failed;
  VoidCallback? initialVisit;
  late final binding = TabletPlayerBinding(
    back: back,
    browse: switchTab,
    changed: (item) {
      if (!mounted || current?.id == item.id) return;
      initialVisit?.call();
      initialVisit = null;
      setState(() => current = item);
    },
  );
  final searchFocus = FocusNode();
  final storage = PageStorageBucket();
  bool get myListActive =>
      category == null &&
      (filter == 'Favorites' || filter.startsWith('group:'));

  @override
  void refreshList() {
    if (myListActive &&
        filter.startsWith('group:') &&
        !favorites.groups.exists(filter.substring(6))) {
      filter = 'Favorites';
    }
    super.refreshList();
  }

  List<ContentItem>? sourceRows;
  List<ContentItem> matches = [];
  String? matchedQuery;
  List<ContentItem> filtered(List<ContentItem> rows) {
    if (!identical(rows, sourceRows) || matchedQuery != query) {
      sourceRows = rows;
      matchedQuery = query;
      matches = query.isEmpty
          ? rows
          : rows.where((c) => c.name.toLowerCase().contains(query)).toList();
    }
    return matches;
  }

  void retryCategories() => setState(() => categoryData = null);
  void retryGuide(ContentItem c) => setState(() {
    guides.remove(c.id);
    failedGuides.remove(c.id);
    missing.remove(c.id);
    resolved.remove(c.id);
  });

  // Keep only IDs for the selected date. The bounded guide cache can evict
  // whole schedules while the user browses a large category.
  final missing = <String>{};
  final resolved = <String, List<EpgProgramme>>{};
  void noteSchedule(String id, List<EpgProgramme> rows) {
    if (!failedGuides.contains(id) && onDay(rows).isEmpty) {
      missing.add(id);
    } else {
      missing.remove(id);
    }
  }

  @override
  Future<List<EpgProgramme>> guide(ContentItem channel) {
    final cached = guides[channel.id];
    final task = super.guide(channel);
    if (cached == null) {
      task.then((rows) {
        if (!mounted || guides[channel.id] != task) return;
        resolved.removeWhere((id, _) => !guides.containsKey(id));
        resolved[channel.id] = rows;
        final wasMissing = missing.contains(channel.id);
        noteSchedule(channel.id, rows);
        if (inGuide &&
            wasMissing != missing.contains(channel.id) &&
            missing.length >= matches.length - 1) {
          setState(() {});
        }
      });
    }
    return task;
  }

  void selectDay(int value) => setState(() {
    if (day != value) {
      day = value;
      missing.clear();
      resolved.forEach(noteSchedule);
    }
    timeline.value = value == 0 ? _MobileLiveState.initialOffset() : 0;
  });

  @override
  void initState() {
    super.initState();
    favorites.load().catchError((Object _) {});
    final initial = widget.initialChannel;
    if (initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) play(initial);
      });
    }
  }

  @override
  void dispose() {
    initialVisit?.call();
    searchFocus.dispose();
    binding.dispose();
    super.dispose();
  }

  void switchTab(bool guide) {
    searchFocus.unfocus();
    binding.fullscreen.value = false;
    setState(() => inGuide = guide);
  }

  void back() {
    if (binding.fullscreen.value) {
      binding.fullscreen.value = false;
    } else if (searching) {
      setState(() => searching = false);
    } else if (inGuide && player != null) {
      switchTab(false);
    } else if (player != null) {
      binding.exit();
    } else {
      Navigator.maybePop(context);
    }
  }

  @override
  Future<void> play(ContentItem channel) async {
    if (resolving) return;
    switchTab(false);
    if (current?.id == channel.id) return;
    setState(() {
      resolving = true;
      failed = null;
    });
    VoidCallback? close;
    try {
      if (player != null) {
        if (!await binding.tune(channel) && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Channel unchanged'),
              action: SnackBarAction(
                label: 'Retry',
                onPressed: () => play(channel),
              ),
            ),
          );
        }
        return;
      }
      if (widget.initialChannel?.id != channel.id) {
        close = await requestTitleAccess(context, p, channel);
        if (close == null || !mounted) return;
      }
      final source = await p.resolvePlayback(channel);
      if (!mounted) return;
      initialVisit = close;
      close = null;
      current = channel;
      player = binding.attach(p, channel, source, widget.engineFactory);
    } catch (_) {
      failed = channel;
    } finally {
      close?.call();
      if (mounted) setState(() => resolving = false);
    }
  }

  void updateSearch(String text) {
    debounce?.cancel();
    debounce = Timer(Duration(milliseconds: text.isEmpty ? 0 : 250), () {
      setState(() => query = text.toLowerCase().trim());
    });
  }

  Widget navigation(bool compact) {
    final skin = context.skin;
    final tabs = Material(
      color: skin.secondarySurface,
      borderRadius: BorderRadius.circular(skin.radius(14)),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final tab in [false, true])
              Semantics(
                selected: tab == inGuide,
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(88, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(skin.radius(12)),
                    ),
                    backgroundColor: tab == inGuide ? skin.selected : null,
                    foregroundColor: tab == inGuide
                        ? skin.label
                        : skin.secondaryText,
                  ),
                  onPressed: () => switchTab(tab),
                  child: Text(
                    tab ? 'TV Guide' : 'Watch TV',
                    maxLines: 1,
                    style: TextStyle(
                      fontWeight: tab == inGuide
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            BackButton(onPressed: back),
            Expanded(
              child: searching
                  ? TextField(
                      controller: input,
                      focusNode: searchFocus,
                      autofocus: true,
                      onChanged: updateSearch,
                      decoration: InputDecoration(
                        hintText: 'Search channels',
                        isDense: true,
                        suffixIcon: IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            input.clear();
                            updateSearch('');
                          },
                        ),
                      ),
                    )
                  : Text(
                      'Live TV',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
            ),
            if (!compact) tabs,
            if (!compact && !searching) const Spacer(),
            IconButton(
              tooltip: searching ? 'Close search' : 'Search channels',
              icon: Badge(
                isLabelVisible: query.isNotEmpty && !searching,
                child: Icon(searching ? Icons.close : Icons.search),
              ),
              onPressed: () => setState(() => searching = !searching),
            ),
          ],
        ),
        if (compact)
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: tabs),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: binding.fullscreen,
    builder: (context, full, _) => Scaffold(
      backgroundColor: context.skin.background,
      body: SafeArea(
        child: PageStorage(
          bucket: storage,
          child: LayoutBuilder(
            builder: (context, b) {
              final compact =
                  b.maxWidth < 720 ||
                  MediaQuery.textScalerOf(context).scale(16) > 24;
              return Column(
                children: [
                  if (!full) navigation(compact),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => workspace(box, full),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );

  Widget workspace(BoxConstraints b, bool full) {
    final w = b.maxWidth, h = b.maxHeight;
    final window = MediaQuery.sizeOf(context);
    final landscape = window.width > window.height;
    final sidebar = landscape && w >= MobileLayout.expandedWidth && !inGuide;
    final rail = sidebar ? (w * .21).clamp(160.0, 240.0) : 0.0;
    final wide = sidebar && w >= 1100;
    final listWidth = wide ? (w - rail) * .4 : w - rail;
    final left = wide ? rail + listWidth : rail;
    final width = w - left;
    final minimal = h < 320 || w < 430 && h < 500;
    final infoHeight = (MediaQuery.textScalerOf(context).scale(15) * 5.5 + 32)
        .clamp(100.0, h < 400 ? 100.0 : 180.0);
    final space = wide ? h : (h * (sidebar ? .61 : .56)).clamp(0.0, h);
    final panel = minimal || inGuide
        ? 0.0
        : space.clamp(0.0, width * 9 / 16 + 48 + infoHeight);
    final beside =
        current != null && sidebar && !wide && width > 600 && panel < 400;
    final videoWidth = beside ? width * .62 : width;
    final videoHeight = beside
        ? panel
        : (panel - (current == null ? 0 : infoHeight)).clamp(
            0.0,
            videoWidth * 9 / 16 + 48,
          );
    final hidden = !full && (inGuide || minimal);
    return Stack(
      children: [
        if (!full && sidebar)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: rail,
            child: categorySidebar(),
          ),
        if (!full && !inGuide && current != null && !minimal)
          Positioned(
            left: beside ? left + videoWidth : left,
            right: 0,
            top: beside ? 0 : videoHeight,
            height: beside ? panel : panel - videoHeight,
            child: channelInfo(current!),
          ),
        if (!full)
          Positioned(
            left: rail,
            width: listWidth,
            top: wide ? 0 : panel,
            bottom: 0,
            child: Column(
              children: [
                if (minimal && !inGuide && player != null && h > 90)
                  TextButton.icon(
                    onPressed: () => binding.fullscreen.value = true,
                    icon: const Icon(Icons.fullscreen),
                    label: Text(
                      current!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (!sidebar && !inGuide && h > 140) categoryChips(),
                if (inGuide && h > 135) guideToolbar(),
                if (myListActive && h > 220) groupFilters(),
                Expanded(child: channelListView()),
              ],
            ),
          ),
        Positioned(
          key: const ValueKey('tablet-player'),
          left: full || hidden ? 0 : left,
          top: 0,
          width: full || hidden ? w : videoWidth,
          height: full || hidden ? h.clamp(80.0, double.infinity) : videoHeight,
          child: Offstage(
            offstage: hidden,
            child: ExcludeFocus(
              excluding: hidden,
              child: player ?? placeholder(),
            ),
          ),
        ),
      ],
    );
  }

  Widget placeholder() => ColoredBox(
    color: context.skin.surface,
    child: Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (resolving)
              const CircularProgressIndicator()
            else if (failed != null) ...[
              const Text('Could not open this channel.'),
              FilledButton(
                onPressed: () => play(failed!),
                child: const Text('Retry playback'),
              ),
            ] else ...[
              Icon(
                Icons.live_tv_outlined,
                size: 42,
                color: context.skin.mutedText,
              ),
              const SizedBox(height: 12),
              const Text(
                'Select a channel to start watching.',
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
