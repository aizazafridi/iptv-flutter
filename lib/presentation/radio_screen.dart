import '../core/device/device_classifier.dart';
import 'stremora_theme.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../application/browsing_mode.dart';
import '../application/radio_library.dart';
import '../application/radio_playback_service.dart';
import '../data/radio_repository.dart';
import 'shared_artwork_image.dart';

part 'mobile/mobile_radio.dart';

const _categories = [
  'All Radio',
  'Pakistan',
  'India',
  'Punjabi',
  'English',
  'News & Talk',
  'Music',
  'International',
  'Favorites',
  'Recently Played',
];

class RadioScreen extends StatefulWidget {
  final String scope;
  final VoidCallback onBack, onNavigation;
  const RadioScreen({
    super.key,
    required this.scope,
    required this.onBack,
    required this.onNavigation,
  });
  @override
  State<RadioScreen> createState() => RadioScreenState();
}

class RadioScreenState extends State<RadioScreen> {
  final repository = RadioRepository.instance;
  final playback = RadioPlaybackService.instance;
  late final library = RadioLibrary(widget.scope);
  final searchFocus = FocusNode(), firstStationFocus = FocusNode();
  List<RadioStation> stations = [];
  String category = 'All Radio', error = '';
  String internationalCode = 'CA';
  bool loading = true, loadingMore = false, stale = false, hasMore = false;
  int offset = 0, generation = 0;

  void focusEntry() {
    if (stations.isNotEmpty) {
      firstStationFocus.requestFocus();
    } else {
      searchFocus.requestFocus();
    }
  }

  @override
  void initState() {
    super.initState();
    playback.addListener(changed);
    unawaited(initialize());
  }

  Future<void> initialize() async {
    try {
      await library.load();
      category = _categories.contains(library.preferredCategory)
          ? library.preferredCategory
          : 'All Radio';
    } catch (_) {
      error = 'Radio favorites could not be loaded.';
    }
    await load();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    playback.removeListener(changed);
    searchFocus.dispose();
    firstStationFocus.dispose();
    super.dispose();
  }

  Future<RadioPage> request(int pageOffset, int limit) => switch (category) {
    'Pakistan' => repository.country('PK', offset: pageOffset, limit: limit),
    'India' => repository.country('IN', offset: pageOffset, limit: limit),
    'Punjabi' => repository.category(
      'punjabi',
      offset: pageOffset,
      limit: limit,
    ),
    'English' => repository.category(
      'english',
      field: 'language',
      offset: pageOffset,
      limit: limit,
    ),
    'News & Talk' => repository.category(
      'news',
      offset: pageOffset,
      limit: limit,
    ),
    'Music' => repository.category('music', offset: pageOffset, limit: limit),
    'International' => repository.search(
      {'countrycode': internationalCode},
      offset: pageOffset,
      limit: limit,
    ),
    _ => repository.search({}, offset: pageOffset, limit: limit),
  };

  Future<void> load({bool more = false}) async {
    if (more ? loadingMore || !hasMore : false) return;
    final ticket = more ? generation : ++generation;
    if (!more && (category == 'Favorites' || category == 'Recently Played')) {
      setState(() {
        stations = category == 'Favorites' ? library.favorites : library.recent;
        loading = false;
        error = '';
        hasMore = false;
      });
      return;
    }
    setState(() {
      if (more) {
        loadingMore = true;
      } else {
        loading = true;
        error = '';
        offset = 0;
      }
    });
    try {
      final page = await request(more ? offset : 0, 50);
      if (!mounted || ticket != generation) return;
      setState(() {
        stations = more ? [...stations, ...page.stations] : page.stations;
        offset = stations.length;
        hasMore = page.hasMore;
        stale = page.stale;
        loading = loadingMore = false;
      });
    } catch (e) {
      if (!mounted || ticket != generation) return;
      setState(() {
        loading = loadingMore = false;
        error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> selectCategory(String value) async {
    if (value == category) return;
    setState(() => category = value);
    library.preferredCategory = value;
    unawaited(library.save());
    await load();
    if (mounted) focusEntry();
  }

  Future<void> search() async {
    final controller = TextEditingController();
    final query = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Search Radio'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Station, country, language, or genre',
          ),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || query == null || query.isEmpty) return;
    final ticket = ++generation;
    setState(() {
      category = 'Search';
      loading = true;
      error = '';
    });
    try {
      final page = await repository.searchText(query, limit: 60);
      if (!mounted || ticket != generation) return;
      setState(() {
        stations = page.stations;
        loading = false;
        stale = page.stale;
        hasMore = false;
      });
      focusEntry();
    } catch (e) {
      if (mounted && ticket == generation) {
        setState(() {
          loading = false;
          error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> play(RadioStation station) async {
    if (playback.station?.id == station.id && playback.active) {
      await showRadioPlayer(context, library);
      return;
    }
    await playback.play(
      station,
      onStarted: (value) async {
        await library.played(value);
        if (mounted && category == 'Recently Played') {
          setState(() => stations = library.recent);
        }
      },
    );
  }

  Future<void> favorite(RadioStation station) async {
    await library.toggleFavorite(station);
    if (!mounted) return;
    setState(() {
      if (category == 'Favorites') stations = library.favorites;
    });
  }

  KeyEventResult stationKey(int index, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft &&
        index % (BrowsingModeSettings.instance.lite ? 1 : 4) == 0) {
      widget.onNavigation();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (TouchScope.of(context)) return touchRadio();
    final lite = BrowsingModeSettings.instance.lite;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 86),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Radio',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                OutlinedButton.icon(
                  focusNode: searchFocus,
                  onPressed: search,
                  icon: const Icon(Icons.search),
                  label: const Text('Search'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 42,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, index) {
                  final value = _categories[index];
                  return ChoiceChip(
                    label: Text(value),
                    selected: category == value,
                    onSelected: (_) => selectCategory(value),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            if (playback.station != null && playback.active)
              _NowPlayingBanner(
                library: library,
                onOpen: () => showRadioPlayer(context, library),
              ),
            if (playback.station != null && playback.active)
              const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  category,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (category == 'International') ...[
                  const SizedBox(width: 10),
                  PopupMenuButton<String>(
                    tooltip: 'International country',
                    onSelected: (value) {
                      setState(() => internationalCode = value);
                      unawaited(load());
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'CA', child: Text('Canada')),
                      PopupMenuItem(value: 'GB', child: Text('United Kingdom')),
                      PopupMenuItem(value: 'US', child: Text('United States')),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.public, size: 17),
                      label: Text(switch (internationalCode) {
                        'GB' => 'United Kingdom',
                        'US' => 'United States',
                        _ => 'Canada',
                      }),
                    ),
                  ),
                ],
                if (stale)
                  const Padding(
                    padding: EdgeInsets.only(left: 10),
                    child: Text(
                      'Cached results',
                      style: TextStyle(color: Colors.amber, fontSize: 12),
                    ),
                  ),
                const Spacer(),
                if (category == 'Recently Played' && stations.isNotEmpty)
                  TextButton(
                    onPressed: () async {
                      await library.clearRecent();
                      if (mounted) setState(() => stations = []);
                    },
                    child: const Text('Clear history'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : error.isNotEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(error, textAlign: TextAlign.center),
                          TextButton(
                            onPressed: load,
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    )
                  : stations.isEmpty
                  ? const Center(child: Text('No radio stations found.'))
                  : lite
                  ? ListView.builder(
                      itemCount: stations.length + (hasMore ? 1 : 0),
                      itemBuilder: (_, index) {
                        if (index == stations.length) {
                          return TextButton(
                            onPressed: () => load(more: true),
                            child: const Text('Load more'),
                          );
                        }
                        final station = stations[index];
                        return Focus(
                          onKeyEvent: (_, event) => stationKey(index, event),
                          child: ListTile(
                            focusNode: index == 0 ? firstStationFocus : null,
                            leading: const Icon(Icons.radio),
                            title: Text(station.name),
                            subtitle: Text(station.subtitle),
                            trailing: library.liked(station)
                                ? Icon(
                                    Icons.favorite,
                                    color: context.skin.accent,
                                  )
                                : null,
                            onTap: () => play(station),
                          ),
                        );
                      },
                    )
                  : GridView.builder(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            childAspectRatio: 1.45,
                            mainAxisSpacing: 14,
                            crossAxisSpacing: 14,
                          ),
                      itemCount: stations.length + (hasMore ? 1 : 0),
                      itemBuilder: (_, index) {
                        if (index == stations.length) {
                          return OutlinedButton(
                            onPressed: loadingMore
                                ? null
                                : () => load(more: true),
                            child: Text(loadingMore ? 'Loading…' : 'Load more'),
                          );
                        }
                        final station = stations[index];
                        return Focus(
                          onKeyEvent: (_, event) => stationKey(index, event),
                          child: _StationCard(
                            station: station,
                            focusNode: index == 0 ? firstStationFocus : null,
                            favorite: library.liked(station),
                            playing:
                                playback.station?.id == station.id &&
                                playback.active,
                            onTap: () => play(station),
                            onFavorite: () => favorite(station),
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

class _StationCard extends StatefulWidget {
  final RadioStation station;
  final bool favorite, playing;
  final VoidCallback onTap, onFavorite;
  final FocusNode? focusNode;
  const _StationCard({
    required this.station,
    required this.favorite,
    required this.playing,
    required this.onTap,
    required this.onFavorite,
    this.focusNode,
  });
  @override
  State<_StationCard> createState() => _StationCardState();
}

class _StationCardState extends State<_StationCard> {
  bool focused = false;
  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: focused ? context.skin.zoom(1.025) : 1,
    duration: context.skin.motion(120),
    child: Material(
      color: context.skin.panel(0xff1c2635),
      borderRadius: BorderRadius.circular(context.skin.radius(12)),
      child: InkWell(
        focusNode: widget.focusNode,
        onFocusChange: (value) => setState(() => focused = value),
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(context.skin.radius(12)),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(context.skin.radius(12)),
            border: Border.all(
              color: focused
                  ? context.skin.accent
                  : context.skin.ink(Colors.white12),
              width: focused ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(context.skin.radius(9)),
                child: SizedBox(
                  width: 82,
                  height: 82,
                  child: widget.station.logoUrl == null
                      ? ColoredBox(
                          color: context.skin.canvas(0xff111925),
                          child: Icon(Icons.radio, size: 38),
                        )
                      : SharedArtworkImage(
                          imageUrl: widget.station.logoUrl!,
                          fit: BoxFit.contain,
                          errorWidget: (_, _, _) => ColoredBox(
                            color: context.skin.canvas(0xff111925),
                            child: Icon(Icons.radio, size: 38),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.station.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      widget.station.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.skin.ink(Colors.white60),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        if (widget.playing)
                          Icon(
                            Icons.graphic_eq,
                            size: 17,
                            color: context.skin.accent,
                          ),
                        const Spacer(),
                        IconButton(
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onFavorite,
                          icon: Icon(
                            widget.favorite
                                ? Icons.favorite
                                : Icons.favorite_border,
                            color: widget.favorite
                                ? context.skin.accent
                                : context.skin.ink(Colors.white60),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String radioStateLabel(RadioPlaybackState state) => switch (state) {
  RadioPlaybackState.idle => 'Idle',
  RadioPlaybackState.connecting => 'Connecting…',
  RadioPlaybackState.buffering => 'Buffering…',
  RadioPlaybackState.playing => 'LIVE',
  RadioPlaybackState.paused => 'Paused',
  RadioPlaybackState.stopped => 'Stopped',
  RadioPlaybackState.reconnecting => 'Reconnecting…',
  RadioPlaybackState.error => 'Playback error',
};

class _NowPlayingBanner extends StatelessWidget {
  final RadioLibrary library;
  final VoidCallback onOpen;
  const _NowPlayingBanner({required this.library, required this.onOpen});
  @override
  Widget build(BuildContext context) {
    final service = RadioPlaybackService.instance;
    final station = service.station!;
    return Material(
      color: context.skin.panel(0xff18283c),
      borderRadius: BorderRadius.circular(context.skin.radius(12)),
      child: ListTile(
        onTap: onOpen,
        leading: CircleAvatar(
          backgroundColor: context.skin.active(const Color(0xff293b52)),
          child: Icon(Icons.radio, color: context.skin.accent),
        ),
        title: Text(station.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(radioStateLabel(service.state)),
        trailing: Wrap(
          children: [
            IconButton(
              onPressed: service.toggle,
              icon: Icon(service.playing ? Icons.pause : Icons.play_arrow),
            ),
            IconButton(onPressed: service.stop, icon: const Icon(Icons.stop)),
          ],
        ),
      ),
    );
  }
}

Future<void> showRadioPlayer(BuildContext context, RadioLibrary library) async {
  final service = RadioPlaybackService.instance;
  await showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final station = service.station;
        if (station == null) {
          return const AlertDialog(content: Text('Radio is stopped.'));
        }
        final remaining = service.sleepRemaining;
        return AlertDialog(
          title: const Text('Now Playing'),
          content: SizedBox(
            width: 580,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(context.skin.radius(14)),
                gradient: LinearGradient(
                  colors: [
                    context.skin.active(const Color(0xff213752)),
                    context.skin.canvas(0xff101721),
                  ],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.radio, size: 64, color: context.skin.accent),
                    const SizedBox(height: 12),
                    Text(
                      station.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      station.subtitle,
                      style: TextStyle(color: context.skin.secondaryText),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      radioStateLabel(service.state),
                      style: TextStyle(
                        color: service.playing
                            ? context.skin.accent
                            : context.skin.secondaryText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (service.error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          service.error,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                    if (remaining != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Sleep timer: ${remaining.inMinutes + 1} min',
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            if (service.state == RadioPlaybackState.error)
              TextButton(onPressed: service.retry, child: const Text('Retry')),
            TextButton.icon(
              autofocus: true,
              onPressed: service.toggle,
              icon: Icon(service.playing ? Icons.pause : Icons.play_arrow),
              label: Text(service.playing ? 'Pause' : 'Play'),
            ),
            TextButton.icon(
              onPressed: () async {
                await library.toggleFavorite(station);
                service.refresh();
              },
              icon: Icon(
                library.liked(station) ? Icons.favorite : Icons.favorite_border,
              ),
              label: Text(library.liked(station) ? 'Favorite' : 'Add Favorite'),
            ),
            PopupMenuButton<int>(
              tooltip: 'Sleep timer',
              onSelected: (minutes) => service.setSleepTimer(
                minutes == 0 ? null : Duration(minutes: minutes),
              ),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 0, child: Text('Sleep timer: Off')),
                PopupMenuItem(value: 15, child: Text('15 minutes')),
                PopupMenuItem(value: 30, child: Text('30 minutes')),
                PopupMenuItem(value: 60, child: Text('60 minutes')),
                PopupMenuItem(value: 90, child: Text('90 minutes')),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bedtime_outlined),
                    SizedBox(width: 6),
                    Text('Sleep'),
                  ],
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () async {
                await service.stop();
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.stop),
              label: const Text('Stop'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Back to Radio'),
            ),
          ],
        );
      },
    ),
  );
}

class RadioMiniPlayer extends StatelessWidget {
  final String scope;
  const RadioMiniPlayer({super.key, required this.scope});
  @override
  Widget build(BuildContext context) {
    final service = RadioPlaybackService.existing;
    if (service == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final station = service.station;
        if (station == null || !service.active) return const SizedBox.shrink();
        return Positioned(
          left: 14,
          right: 14,
          bottom: 10,
          child: Material(
            elevation: 12,
            color: context.skin.panel(0xff172437),
            borderRadius: BorderRadius.circular(context.skin.radius(12)),
            child: SizedBox(
              height: 66,
              child: ListTile(
                onTap: () async {
                  final library = RadioLibrary(scope);
                  await library.load();
                  if (context.mounted) await showRadioPlayer(context, library);
                },
                leading: CircleAvatar(
                  backgroundColor: context.skin.active(const Color(0xff283b53)),
                  child: Icon(Icons.radio, color: context.skin.accent),
                ),
                title: Text(
                  station.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(radioStateLabel(service.state)),
                trailing: Wrap(
                  children: [
                    IconButton(
                      onPressed: service.toggle,
                      icon: Icon(
                        service.playing ? Icons.pause : Icons.play_arrow,
                      ),
                    ),
                    IconButton(
                      onPressed: service.stop,
                      icon: const Icon(Icons.stop),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
