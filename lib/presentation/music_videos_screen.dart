import '../core/device/device_classifier.dart';
import 'stremora_theme.dart';
import 'package:flutter/services.dart';
import 'media_horizontal_rail.dart';
import 'package:flutter/material.dart';
import '../data/music_repository.dart';
import '../application/music_library.dart';
import '../application/browsing_mode.dart';
import 'shared_artwork_image.dart';
import 'trailer_screen.dart';

part 'mobile/mobile_music.dart';

const musicCategories = <String, String>{
  'Trending': '',
  'Latest Releases': 'music videos',
  'Pakistani Hits': 'Pakistani official music videos',
  'Bollywood Hits': 'Hindi Bollywood songs',
  'Punjabi Music': 'Punjabi music videos',
  'English Pop': 'English pop music videos',
  'Rock': 'rock music videos',
  'Hip-Hop': 'hip hop music videos',
  'Classical': 'classical music',
  'Romantic': 'romantic songs',
  'Sufi': 'Sufi music',
  'Qawwali': 'Qawwali',
  'Devotional': 'devotional music',
  'Electronic': 'electronic music videos',
};

class MusicVideosScreen extends StatefulWidget {
  final String scope;
  final VoidCallback? onNavigation, onBack;
  const MusicVideosScreen({
    super.key,
    required this.scope,
    this.onNavigation,
    this.onBack,
  });
  @override
  State<MusicVideosScreen> createState() => MusicVideosScreenState();
}

class MusicVideosScreenState extends State<MusicVideosScreen> {
  final homeRow = GlobalKey<_MusicHomeRowState>();
  void focusEntry() {
    if (category == 'All Music' && homeRow.currentState != null) {
      homeRow.currentState!.focusEntry();
    } else if (rail.currentState != null) {
      rail.currentState!.focusCurrent();
    } else {
      searchFocus.requestFocus();
    }
  }

  Future<void> openSearch() async {
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Search Music Videos'),
        content: TextField(
          controller: search,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, search.text),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    query = value.trim();
    channel = null;
    category = 'Search';
    await load();
  }

  late final library = MusicLibrary(widget.scope);
  final search = TextEditingController();
  final repo = MusicRepository.instance;
  final searchFocus = FocusNode();
  final rail = GlobalKey<MediaHorizontalRailState>();
  String? lastPlaying;
  List<MusicVideo> playQueue = [];
  List<MusicVideo> videos = [];
  String category = 'All Music', query = '', error = '';
  String? next, channel;
  bool busy = true, stale = false;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    initialize();
  }

  Future<void> initialize() async {
    try {
      await library.load();
      if (mounted) setState(() => busy = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Music preferences could not be loaded.';
        });
      }
    }
  }

  @override
  void dispose() {
    searchFocus.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    final ticket = ++generation;
    setState(() {
      busy = true;
      error = '';
      if (!more) videos = [];
    });
    try {
      if (category == 'All Music') {
        setState(() => busy = false);
        return;
      }
      if (category == 'My Favorites' || category == 'Recently Played') {
        setState(() {
          videos = List.of(
            category == 'My Favorites' ? library.favorites : library.recent,
          );
          next = null;
          busy = false;
        });
        return;
      }
      final page = await repo.browse(
        query: query.isNotEmpty ? query : musicCategories[category] ?? '',
        region: library.region,
        channel: channel,
        page: more ? next : null,
        latest: category == 'Latest Releases',
      );
      if (!mounted || ticket != generation) return;
      setState(() {
        videos = [if (more) ...videos, ...page.videos].fold<List<MusicVideo>>(
          [],
          (all, v) {
            if (!all.any((a) => a.id == v.id)) all.add(v);
            return all;
          },
        );
        next = page.next;
        stale = page.stale;
        busy = false;
      });
    } catch (e) {
      if (mounted && ticket == generation) {
        setState(() {
          busy = false;
          error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> persist(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Music preferences could not be saved.'),
          ),
        );
      }
    }
  }

  Future<void> details(MusicVideo v) async {
    final node = FocusManager.instance.primaryFocus;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(v.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!BrowsingModeSettings.instance.lite && v.image.isNotEmpty)
                    SizedBox(
                      height: 180,
                      child: SharedArtworkImage(
                        imageUrl: v.image,
                        fit: BoxFit.contain,
                      ),
                    ),
                  Text('${v.channel}\n${v.duration}  ${v.published}'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () async {
                lastPlaying = null;
                await openInAppTrailer(
                  context,
                  Uri.https('www.youtube.com', '/watch', {'v': v.id}),
                  title: v.title,
                  playlist: playQueue
                      .map((m) => m.id)
                      .where((id) => id != v.id)
                      .toList(),
                  onPlaying: (id) {
                    if (lastPlaying == id) return;
                    lastPlaying = id;
                    final item = [
                      v,
                      ...playQueue,
                    ].where((m) => m.id == id).firstOrNull;
                    if (item != null) persist(() => library.played(item));
                  },
                );
              },
              child: const Text('Play'),
            ),
            TextButton(
              onPressed: () async {
                await persist(() => library.favorite(v));
                if (context.mounted) update(() {});
              },
              child: Text(
                library.liked(v) ? 'Remove from Favorites' : 'Add to Favorites',
              ),
            ),
            if (v.channelId.isNotEmpty)
              TextButton(
                onPressed: () async {
                  await persist(() async {
                    if (library.channels.containsKey(v.channelId)) {
                      library.channels.remove(v.channelId);
                    } else {
                      library.channels[v.channelId] = v.channel;
                    }
                    await library.save();
                  });
                  if (context.mounted) update(() {});
                },
                child: Text(
                  library.channels.containsKey(v.channelId)
                      ? 'Unfollow Channel'
                      : 'Follow Channel',
                ),
              ),
            TextButton(
              onPressed: () {
                Navigator.pop(dialog);
                channel = v.channelId;
                query = '';
                category = 'More from ${v.channel}';
                load();
              },
              child: const Text('View Channel'),
            ),
            if (library.recent.any((r) => r.id == v.id))
              TextButton(
                onPressed: () async {
                  await persist(() async {
                    library.recent.removeWhere((r) => r.id == v.id);
                    await library.save();
                  });
                  if (context.mounted) update(() {});
                },
                child: const Text('Remove from History'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
    if (mounted) {
      if (category == 'My Favorites' || category == 'Recently Played') {
        await load();
      }
      setState(() {});
      if (node?.context != null) node!.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (TouchScope.of(context)) return touchMusic();
    final lite = BrowsingModeSettings.instance.lite;
    return Scaffold(
      backgroundColor: context.skin.canvas(0xff090d14),
      appBar: AppBar(
        title: const Text('Music Videos'),
        leading: BackButton(
          onPressed: widget.onBack ?? () => Navigator.maybePop(context),
        ),
        actions: [
          DropdownButton<String>(
            value: library.region,
            items: [
              for (final region in ['CA', 'US', 'PK', 'IN', 'GB'])
                DropdownMenuItem(value: region, child: Text(region)),
            ],
            onChanged: (value) async {
              if (value == null) return;
              library.region = value;
              await persist(library.save);
              if (mounted) load();
            },
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Focus(
              canRequestFocus: false,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowDown) {
                  focusEntry();
                  return KeyEventResult.handled;
                }
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                  widget.onNavigation?.call();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: OutlinedButton.icon(
                focusNode: searchFocus,
                onPressed: openSearch,
                icon: const Icon(Icons.search),
                label: Text(
                  query.isEmpty
                      ? 'Search songs, artists, music videos...'
                      : query,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final label in [
                    'All Music',
                    ...musicCategories.keys,
                    'My Favorites',
                    'Recently Played',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: category == label,
                        onSelected: (_) {
                          category = label;
                          query = '';
                          channel = null;
                          load();
                        },
                      ),
                    ),
                ],
              ),
            ),
            if (library.channels.isNotEmpty)
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    const Center(child: Text('My Channels: ')),
                    for (final entry in library.channels.entries)
                      TextButton(
                        onPressed: () {
                          channel = entry.key;
                          category = entry.value;
                          query = '';
                          load();
                        },
                        child: Text(entry.value),
                      ),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  category,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (stale)
              const Text('Showing saved results; they may be outdated.'),
            if (busy) const LinearProgressIndicator(),
            if (error.isNotEmpty)
              Row(
                children: [
                  Expanded(child: Text(error)),
                  TextButton(
                    onPressed: () => load(),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            if (category != 'All Music' &&
                !busy &&
                error.isEmpty &&
                videos.isEmpty)
              const Text('No music videos found.'),
            Expanded(
              child: category == 'All Music'
                  ? ListView.builder(
                      itemCount: 8,
                      itemBuilder: (_, i) {
                        final labels = [
                          'Trending',
                          'Latest Releases',
                          'Pakistani Hits',
                          'Bollywood Hits',
                          'Punjabi Music',
                          'English Pop',
                          'My Favorites',
                          'Recently Played',
                        ];
                        final label = labels[i];
                        return _MusicHomeRow(
                          key: i == 0
                              ? homeRow
                              : ValueKey('$label:${library.region}'),
                          onLeft: widget.onNavigation,
                          onUp: searchFocus.requestFocus,
                          label: label,
                          region: library.region,
                          saved: label == 'My Favorites'
                              ? library.favorites
                              : label == 'Recently Played'
                              ? library.recent
                              : null,
                          onOpen: details,
                          onBrowse: () {
                            category = label;
                            query = '';
                            channel = null;
                            load();
                          },
                          lite: lite,
                        );
                      },
                    )
                  : lite
                  ? ListView.builder(
                      itemCount: videos.length,
                      itemBuilder: (_, i) => ListTile(
                        title: Text(videos[i].title),
                        subtitle: Text(videos[i].channel),
                        onTap: () => details(videos[i]),
                      ),
                    )
                  : MediaHorizontalRail(
                      key: rail,
                      count: videos.length,
                      width: 240,
                      height: 220,
                      up: searchFocus.requestFocus,
                      down: () {},
                      onLeftBoundary:
                          widget.onNavigation ?? searchFocus.requestFocus,
                      itemBuilder: (i, node) {
                        final v = videos[i];
                        return TextButton(
                          focusNode: node,
                          style:
                              TextButton.styleFrom(
                                padding: const EdgeInsets.all(8),
                                foregroundColor: context.skin.text,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    context.skin.radius(8),
                                  ),
                                ),
                                backgroundColor: context.skin.panel(0xff202733),
                              ).copyWith(
                                side: WidgetStateProperty.resolveWith(
                                  (s) => BorderSide(
                                    color: s.contains(WidgetState.focused)
                                        ? context.skin.accent
                                        : Colors.transparent,
                                    width: 2,
                                  ),
                                ),
                              ),
                          onPressed: () => details(v),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: SharedArtworkImage(
                                  imageUrl: v.image,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Text(
                                '${library.liked(v) ? '? ' : ''}${v.title}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${v.channel} · ${v.duration}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            if (videos.isNotEmpty)
              TextButton(
                onPressed: () {
                  playQueue = List.of(videos);
                  details(videos.first);
                },
                child: const Text('Play All'),
              ),
            if (next != null)
              TextButton(
                onPressed: busy ? null : () => load(more: true),
                child: const Text('Load more'),
              ),
          ],
        ),
      ),
    );
  }
}

class _MusicHomeRow extends StatefulWidget {
  final String label, region;
  final List<MusicVideo>? saved;
  final bool lite;
  final void Function(MusicVideo) onOpen;
  final VoidCallback onBrowse;
  final VoidCallback? onLeft, onUp;
  const _MusicHomeRow({
    super.key,
    required this.label,
    required this.region,
    required this.saved,
    required this.onOpen,
    required this.onBrowse,
    this.onLeft,
    this.onUp,
    required this.lite,
  });
  @override
  State<_MusicHomeRow> createState() => _MusicHomeRowState();
}

class _MusicHomeRowState extends State<_MusicHomeRow> {
  final firstCard = FocusNode();
  final browseFocus = FocusNode();
  void focusEntry() =>
      (page?.videos.isNotEmpty == true || widget.saved?.isNotEmpty == true
              ? firstCard
              : browseFocus)
          .requestFocus();
  @override
  void dispose() {
    firstCard.dispose();
    browseFocus.dispose();
    super.dispose();
  }

  MusicPage? page;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (widget.saved != null) return;
    try {
      final result = await MusicRepository.instance.browse(
        query: musicCategories[widget.label] ?? '',
        region: widget.region,
        latest: widget.label == 'Latest Releases',
      );
      if (mounted) setState(() => page = result);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Collection unavailable. Select Browse to retry.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final videos = widget.saved ?? page?.videos ?? [];
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowLeft &&
            firstCard.hasFocus) {
          widget.onLeft?.call();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowUp &&
            firstCard.hasFocus) {
          widget.onUp?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: SizedBox(
          height: widget.lite ? 160 : 260,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      style: const TextStyle(fontSize: 20),
                    ),
                  ),
                  TextButton(
                    focusNode: browseFocus,
                    onPressed: widget.onBrowse,
                    child: const Text('Browse'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (error != null) Text(error!),
              if (page?.stale == true) const Text('Saved results'),
              if (videos.isEmpty)
                Text(
                  widget.saved != null
                      ? 'Nothing saved yet.'
                      : error == null
                      ? 'Loading...'
                      : '',
                ),
              Expanded(
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: videos.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final v = videos[i];
                    return SizedBox(
                      width: 230,
                      child: TextButton(
                        focusNode: i == 0 ? firstCard : null,
                        style:
                            TextButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  context.skin.radius(8),
                                ),
                              ),
                              foregroundColor: context.skin.text,
                            ).copyWith(
                              side: WidgetStateProperty.resolveWith(
                                (s) => BorderSide(
                                  color: s.contains(WidgetState.focused)
                                      ? context.skin.accent
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                            ),
                        onPressed: () => widget.onOpen(v),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!widget.lite)
                              Expanded(
                                child: SharedArtworkImage(
                                  imageUrl: v.image,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            Text(
                              v.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              v.channel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
