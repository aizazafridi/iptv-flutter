part of '../player_screen.dart';

/// One ordered sequence drives both transport buttons and the strip. Opening
/// the controls never resolves a stream or requests a channel catalog.
class _PhoneNavigation extends ValueNotifier<PhoneChannels?> {
  final _MobilePlayerState owner;
  _PlayerScreenState get player => owner.p;
  final MyList? saved;
  _PhoneNavigation(this.owner)
    : saved = owner.p.widget.provider == null
          ? null
          : MyList.forProvider(owner.p.widget.provider!),
      super(owner.p.widget.phoneChannels) {
    saved?.addListener(refreshMembership);
  }
  int revision = 0, membershipRevision = 0;
  bool busy = false, closed = false;
  Future<void> tail = Future.value();
  ContentItem? target;

  @override
  void dispose() {
    closed = true;
    saved?.removeListener(refreshMembership);
    super.dispose();
  }

  Future<void> refreshMembership() async {
    final list = value;
    if (list == null || !list.saved || saved == null) return;
    final version = ++membershipRevision;
    try {
      final groups = saved!.groups;
      final rows = await liveZapChannels(
        provider: player.widget.provider,
        categoryId: 'favorites',
        groupId: list.groupId,
        load: () async => list.rows,
      );
      if (closed || version != membershipRevision || list != value) return;
      final source = groups.exists(list.groupId) ? rows : <ContentItem>[];
      final filtered = list.query.isEmpty
          ? source
          : source
                .where((c) => c.name.toLowerCase().contains(list.query))
                .toList();
      value = PhoneChannels(
        rows: filtered,
        programmes: list.programmes,
        source: source,
        filter: list.filter,
        query: list.query,
        label: list.query.isNotEmpty
            ? 'Search · My List'
            : list.filter == 'Favorites' || !groups.exists(list.groupId)
            ? 'My List'
            : groups.name(list.groupId),
      );
    } catch (_) {
      // A storage failure must not affect the playing stream.
    }
  }

  Future<void> step(int direction) async {
    if (closed) return;
    if (value == null) {
      // Context-free launches only load a list when the user requests a zap.
      final load = player.widget.loadChannels;
      if (load == null || busy) return;
      busy = true;
      owner.revealPhoneControls();
      try {
        final id = (player.liveChannel ?? player.widget.item)?.categoryId;
        final rows = await liveZapChannels(
          provider: player.widget.provider,
          load: load,
          categoryId: id,
        );
        if (closed || value != null) return;
        value = PhoneChannels(
          rows: rows,
          label: id == null ? 'All Channels' : player.widget.channelCategory,
        );
      } catch (_) {
        return;
      } finally {
        if (!closed) {
          busy = false;
          owner.schedule();
        }
      }
    }
    final rows = value!.rows;
    if (rows.isEmpty) return;
    final id = (target ?? player.liveChannel ?? player.widget.item)?.id;
    final index = rows.indexWhere((c) => c.id == id);
    final start = index < 0 ? (direction > 0 ? -1 : 0) : index;
    for (var i = 1; i <= rows.length; i++) {
      final next = rows[(start + i * direction) % rows.length];
      if (next.id != id) {
        await select(next);
        return;
      }
    }
  }

  Future<bool> select(ContentItem item, {PhoneChannels? sequence}) {
    if (closed) return Future.value(false);
    final ticket = ++revision;
    bool wanted() => !closed && ticket == revision;
    target = item;
    busy = true;
    owner.revealPhoneControls();
    // Serialize engine changes. Drop queued taps and superseded resolutions
    // before the existing player stops recording or replaces its stream.
    final result = tail.then((_) async {
      if (!wanted()) return false;
      try {
        final same = (player.liveChannel ?? player.widget.item)?.id == item.id;
        final ok =
            same || await player.switchLiveChannel(item, stillWanted: wanted);
        if (!wanted()) return false;
        if (ok && sequence != null) value = sequence;
        if (!ok) failure();
        return ok;
      } catch (_) {
        if (wanted()) failure();
        return false;
      } finally {
        if (wanted()) {
          target = null;
          busy = false;
          owner.revealPhoneControls();
        }
      }
    });
    tail = result.then<void>((_) {});
    return result;
  }

  void failure() {
    ScaffoldMessenger.maybeOf(owner.context)?.showSnackBar(
      const SnackBar(content: Text('Could not switch channels. Please retry.')),
    );
  }
}

/// Display only information already requested by the channel browser.
class _PhoneChannelTitle extends StatelessWidget {
  final _PhoneNavigation navigation;
  final String id, title;
  const _PhoneChannelTitle({
    required this.navigation,
    required this.id,
    required this.title,
  });
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: navigation,
    builder: (context, list, _) => FutureBuilder(
      key: ValueKey(id),
      future: list?.programmes?[id],
      builder: (context, s) {
        final now = DateTime.now();
        final active = s.data?.where((e) => e.isCurrent(now)).firstOrNull;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white),
            ),
            if (active != null &&
                MediaQuery.textScalerOf(context).scale(14) < 20)
              Text(
                active.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
          ],
        );
      },
    ),
  );
}

class _PhoneCarousel extends StatelessWidget {
  final _PhoneNavigation navigation;
  final ContentItem channel;
  final bool shown;
  final VoidCallback? viewAll;
  final ValueChanged<bool> onInteraction;
  const _PhoneCarousel({
    super.key,
    required this.navigation,
    required this.channel,
    required this.shown,
    required this.viewAll,
    required this.onInteraction,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: navigation,
    builder: (context, list, _) {
      if (list == null ||
          list.rows.isEmpty ||
          list.rows.length == 1 && list.rows.first.id == channel.id) {
        return const SizedBox.shrink();
      }
      return LayoutBuilder(
        builder: (context, b) {
          final landscape = b.maxWidth > b.maxHeight;
          // The controls are centered in this safe area. In portrait, start at
          // the bottom of the centered 16:9 video whenever there is room.
          final available = b.maxHeight / 2 - 56 - 26;
          if (available < 48) return const SizedBox.shrink();
          final below = b.maxHeight / 2 - b.maxWidth * 9 / 32 - 56;
          final compact = landscape || below < 124;
          final height = compact
              ? available.clamp(48.0, 102.0)
              : below.clamp(124.0, 156.0);
          final bottom = compact ? 56.0 : 56 + below - height;
          return Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: bottom,
                height: height,
                child: IgnorePointer(
                  ignoring: !shown,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 140),
                    child: !shown
                        ? const SizedBox.shrink()
                        : _ChannelStrip(
                            list: list,
                            active: channel.id,
                            compact: compact,
                            select: navigation.select,
                            viewAll: viewAll,
                            onInteraction: onInteraction,
                          ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

class _ChannelStrip extends StatefulWidget {
  final PhoneChannels list;
  final String active;
  final bool compact;
  final ValueChanged<ContentItem> select;
  final VoidCallback? viewAll;
  final ValueChanged<bool> onInteraction;
  const _ChannelStrip({
    required this.list,
    required this.active,
    required this.compact,
    required this.select,
    required this.viewAll,
    required this.onInteraction,
  });
  @override
  State<_ChannelStrip> createState() => _ChannelStripState();
}

class _ChannelStripState extends State<_ChannelStrip> {
  final controller = ScrollController(keepScrollOffset: false);
  final pointers = <int>{};
  bool scrolling = false;
  double? lastWidth;
  double? lastExtent;
  String? lastActive;
  PhoneChannels? lastList;

  @override
  void dispose() {
    controller.dispose();
    if (scrolling || pointers.isNotEmpty) widget.onInteraction(false);
    super.dispose();
  }

  void pointerUp(PointerEvent e) {
    pointers.remove(e.pointer);
    widget.onInteraction(scrolling || pointers.isNotEmpty);
  }

  void follow(double width, double extent) {
    if (lastWidth == width &&
        lastExtent == extent &&
        lastActive == widget.active &&
        lastList == widget.list) {
      return;
    }
    lastWidth = width;
    lastExtent = extent;
    lastActive = widget.active;
    lastList = widget.list;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          scrolling ||
          pointers.isNotEmpty ||
          !controller.hasClients) {
        return;
      }
      final index = widget.list.rows.indexWhere((c) => c.id == widget.active);
      if (index < 0) return;
      final position = controller.position;
      final center =
          index * extent + extent / 2 - position.viewportDimension / 2;
      controller.jumpTo(center.clamp(0.0, position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    final label = Text(
      widget.list.label,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final all = widget.viewAll;
    final header = compact
        ? SizedBox(
            width: 112,
            child: Semantics(
              button: all != null,
              label: all == null
                  ? widget.list.label
                  : 'View all · ${widget.list.label}',
              child: InkWell(
                onTap: all,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: label),
                        if (all != null)
                          const Flexible(
                            child: Text(
                              'View all',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          )
        : SizedBox(
            height: 48,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(child: label),
                if (all != null)
                  TextButton(
                    onPressed: all,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    child: const Text('View all'),
                  ),
              ],
            ),
          );
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        pointers.add(e.pointer);
        widget.onInteraction(true);
      },
      onPointerUp: pointerUp,
      onPointerCancel: pointerUp,
      child: Material(
        color: Colors.black.withValues(alpha: compact ? .64 : .32),
        child: Flex(
          direction: compact ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(
              child: LayoutBuilder(
                builder: (context, b) {
                  final short =
                      b.maxHeight < 74 ||
                      MediaQuery.textScalerOf(context).scale(12) > 17;
                  final extent = short
                      ? 144.0
                      : compact
                      ? 98.0
                      : 114.0;
                  follow(b.maxWidth, extent);
                  return NotificationListener<ScrollNotification>(
                    onNotification: (event) {
                      if (event is ScrollStartNotification ||
                          event is ScrollEndNotification) {
                        scrolling = event is ScrollStartNotification;
                        widget.onInteraction(scrolling || pointers.isNotEmpty);
                      }
                      return false;
                    },
                    child: ListView.builder(
                      controller: controller,
                      scrollDirection: Axis.horizontal,
                      itemExtent: extent,
                      itemCount: widget.list.rows.length,
                      itemBuilder: (context, i) {
                        final item = widget.list.rows[i];
                        return _ChannelCard(
                          key: ValueKey('phone-channel-${item.id}'),
                          item: item,
                          selected: item.id == widget.active,
                          compact: compact,
                          short: short,
                          onTap: () => widget.select(item),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChannelCard extends StatelessWidget {
  final ContentItem item;
  final bool selected, compact, short;
  final VoidCallback onTap;
  const _ChannelCard({
    super.key,
    required this.item,
    required this.selected,
    required this.compact,
    required this.short,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final skin = context.skin;
    const missing = Icon(
      Icons.live_tv_rounded,
      size: 22,
      color: Colors.white60,
    );
    // Keep the logo slot stable while loading. Match the phone list's decode
    // width so even a short-lived overlay can reuse its in-memory image.
    final logo = SizedBox.expand(
      child: item.artwork == null
          ? missing
          : SharedArtworkImage(
              imageUrl: item.artwork.toString(),
              width: 42,
              reuseThumbnail: true,
              fit: BoxFit.contain,
              placeholder: (_, _) => missing,
              errorWidget: (_, _, _) => missing,
            ),
    );
    final name = Text(
      item.name,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: compact ? 11 : 12,
        height: 1.1,
        color: Colors.white,
      ),
    );
    final radius = BorderRadius.circular(skin.radius(10));
    return Semantics(
      button: true,
      selected: selected,
      label: item.name,
      value: selected ? 'Playing' : null,
      excludeSemantics: true,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 3 : 4),
        child: Material(
          color: selected
              ? Color.alphaBlend(
                  skin.accent.withValues(alpha: .25),
                  Colors.black,
                )
              : Colors.white10,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: selected ? skin.accent : Colors.white24,
              width: selected ? 2 : 1,
            ),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: const EdgeInsets.all(5),
                  child: short
                      ? Row(
                          children: [
                            SizedBox(width: 32, child: logo),
                            const SizedBox(width: 4),
                            Expanded(child: name),
                          ],
                        )
                      : Column(
                          children: [
                            Expanded(child: logo),
                            const SizedBox(height: 3),
                            name,
                          ],
                        ),
                ),
                if (selected)
                  const Positioned(
                    right: 3,
                    top: 3,
                    child: Icon(Icons.equalizer, size: 16, color: Colors.white),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
