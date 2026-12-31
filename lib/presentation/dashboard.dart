import 'stremora_theme.dart';
import 'music_videos_screen.dart';
import 'radio_screen.dart';
import '../application/radio_playback_service.dart';
import 'live_multiview_screen.dart';
import 'trailer_notifications.dart';
import '../data/trailers_repository.dart';
import 'trailers_screen.dart';
import 'companion_route_observer.dart';
import '../application/phone_companion_catalog.dart';
import '../application/phone_companion_server.dart';
import 'phone_companion_panel.dart';
import 'history_removal.dart';
import '../data/artwork_repository.dart';
import 'shared_artwork_image.dart';
import '../application/browsing_mode.dart';
import 'lite_media_list.dart';
import 'continue_watching_artwork.dart';
import 'series_catalog_screen.dart';
import 'package:flutter/services.dart';
import 'live_tv_launch_screen.dart';
import 'on_now_panel.dart';
import 'weather_panel.dart';
import '../data/last_live_channel.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../application/session.dart';
import '../application/appearance.dart';
import '../application/watch_history.dart';
import '../application/my_list.dart';
import '../application/category_locks.dart';
import '../data/locked_provider.dart';
import '../domain/iptv_provider.dart';
import '../domain/models.dart';
import 'browse_screen.dart';
import 'details_screen.dart';
import 'player_screen.dart';
import 'recordings_library_screen.dart';
import 'title_access.dart';
import 'universal_search_screen.dart';
import 'smooth_page_route.dart';

import 'mobile/mobile_layout.dart';
import 'profile_avatar.dart';
import '../application/recent_catalog_cache.dart';
import '../application/recent_items.dart';
import 'mobile/mobile_art.dart';
import 'mobile/mobile_live.dart';
part 'mobile/mobile_shell.dart';
part 'mobile/mobile_feed.dart';

mixin _DashboardActions on State<StreamoraDashboard> {
  Future<void> push(Widget screen, {VoidCallback? onPresented});
  IptvProvider get provider => widget.session.provider!;
  late final history = WatchHistory.forProvider(provider);
  late final parental = CategoryLocks.forProvider(provider);
  PhoneCompanionServer? companion;
  IptvProvider? companionProvider;
  void companionSessionChanged() {
    if (companion != null &&
        !identical(companionProvider, widget.session.provider)) {
      unawaited(companion!.stop());
      companion = null;
      companionProvider = null;
    }
  }

  bool companionDialog = false, companionOpening = false;
  int companionLaunchVersion = 0;
  Future<void> phoneCompanion() async {
    if (companionDialog) return;
    companionDialog = true;
    try {
      final boundProvider = provider;
      final boundProfile = widget.session.activeProfile;
      if (companion == null) {
        final page = await rootBundle.loadString('assets/companion/index.html');
        if (!mounted) return;
        bool active() =>
            mounted &&
            identical(widget.session.provider, boundProvider) &&
            identical(widget.session.activeProfile, boundProfile);
        final catalog = PhoneCompanionCatalog(
          boundProvider,
          isActive: active,
          onOpen: (item, play) async {
            if (!active()) throw const CompanionError(401, 'Profile changed.');
            if (companionOpening) {
              throw const CompanionError(
                409,
                'The TV is switching titles. Try again shortly.',
              );
            }
            final anchor = ModalRoute.of(context);
            final routes = CompanionRouteObserver.of(Navigator.of(context));
            if (anchor == null ||
                (!anchor.isCurrent && routes == null && !companionDialog)) {
              throw const CompanionError(
                409,
                'Return to the TV dashboard before sending another title.',
              );
            }
            companionOpening = true;
            final ticket = ++companionLaunchVersion;
            void release() {
              if (ticket == companionLaunchVersion) companionOpening = false;
            }

            try {
              if (routes != null) {
                await routes.returnTo(anchor);
              } else if (companionDialog) {
                Navigator.of(context).pop();
                await WidgetsBinding.instance.endOfFrame;
              }
              if (!active()) {
                throw const CompanionError(401, 'Profile changed.');
              }
              unawaited(() async {
                try {
                  await openItem(item, autoPlay: play, onPresented: release);
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Could not open the title sent from your phone.',
                        ),
                      ),
                    );
                  }
                } finally {
                  release();
                }
              }());
            } catch (_) {
              release();
              rethrow;
            }
          },
        );
        companionProvider = boundProvider;
        companion = PhoneCompanionServer(
          page: page,
          dispatch: catalog.dispatch,
          isCurrentProfile: active,
        );
      }
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => PhoneCompanionPanel(server: companion!),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Phone companion could not be opened.')),
        );
      }
    } finally {
      companionDialog = false;
    }
  }

  Future<List<ContentItem>> visible(List<ContentItem> rows) async {
    final locks = CategoryLocks.forProvider(provider);
    await locks.load();
    if (provider is LockedProvider) {
      return (provider as LockedProvider).visibleSavedItems(rows);
    }
    return locks.visibleItems(rows);
  }

  Future<List<WatchEntry>> loadHistory() async {
    final entries = (await history.entries()).toList()
      ..sort((a, b) => b.updated.compareTo(a.updated));
    final allowed = await visible(entries.map((e) => e.item).toList());
    await parental.load();
    allowed.removeWhere(
      (item) =>
          parental.titleConfigured(item) ||
          parental.titleHidden(item) ||
          (item.categoryId != null &&
              (parental.configured(Category(item.categoryId!, '', item.type)) ||
                  parental.hidden(Category(item.categoryId!, '', item.type)))),
    );
    final allowedKeys = {for (final item in allowed) (item.type, item.id)};
    final seenSeries = <String>{};
    return entries
        .where(
          (entry) =>
              entry.item.type != ContentType.series ||
              seenSeries.add(entry.item.id),
        )
        .where((e) => allowedKeys.contains((e.item.type, e.item.id)))
        .toList();
  }

  Future<void> openItem(
    ContentItem item, {
    bool autoPlay = false,
    bool multiview = false,
    VoidCallback? onPresented,
  }) async {
    await withTitleAccess(
      context,
      provider,
      item,
      () => openAuthorized(item, autoPlay, multiview, onPresented),
    );
  }

  Future<void> openAuthorized(
    ContentItem item,
    bool autoPlay,
    bool multiview,
    VoidCallback? onPresented, {
    PhoneChannels? phoneChannels,
  }) async {
    if (item.type != ContentType.live) {
      await push(
        DetailsScreen(provider: provider, item: item, autoPlay: autoPlay),
        onPresented: onPresented,
      );
      return;
    }
    try {
      final source = await provider.resolvePlayback(item);
      if (!mounted) return;
      if (multiview) {
        await push(
          LiveMultiviewScreen(
            initialSource: source,
            initialChannel: item,
            provider: provider,
            loadChannels: () => provider.getAllItems(ContentType.live),
            resolveChannel: provider.resolvePlayback,
          ),
        );
        return;
      }
      final p = provider;
      await push(
        PlayerScreen(
          source: source,
          phoneChannels: phoneChannels,
          liveTvMode: true,
          item: item,
          provider: provider,
          loadChannels: () => provider.getAllItems(ContentType.live),
          resolveChannel: provider.resolvePlayback,
          channelEpg: p is EpgProvider ? (p as EpgProvider).getEpg : null,
        ),
        onPresented: onPresented,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open this channel. Please retry.'),
          ),
        );
      }
    }
  }

  Future<void> recordings() =>
      RecordingsLibraryScreen.open(context, provider, push);

  Future<void> Function(ContentItem, List<ContentItem>)? get liveSearchOpener =>
      null;
  bool searchOpen = false;
  Future<void> search() async {
    if (searchOpen) return;
    searchOpen = true;
    try {
      await push(
        UniversalSearchScreen(
          provider: provider,
          session: widget.session,
          onOpen: openItem,
          onLiveResults: liveSearchOpener,
        ),
      );
    } finally {
      searchOpen = false;
    }
  }
}

/// Track the work requested by the mounted dashboard, including cards and
/// guides built only after their parent rows arrive. Never retry a request
/// here or hold the profile screen indefinitely for an unavailable service.
class DashboardStartup {
  final _pending = <Future<void>>[];
  bool _closed = false;

  void track(Future<Object?> request) {
    if (_closed) return;
    late final Future<void> painted;
    painted = request.then<void>((_) {}, onError: (Object _) {}).then((
      _,
    ) async {
      if (!_closed) await WidgetsBinding.instance.endOfFrame;
      _pending.remove(painted);
    });
    _pending.add(painted);
  }

  Future<void> finish({
    Duration budget = const Duration(milliseconds: 1200),
  }) async {
    Future<void> settle() async {
      while (!_closed && _pending.isNotEmpty) {
        final batch = _pending.toList();
        _pending.clear();
        await Future.wait(batch);
      }
    }

    try {
      await settle().timeout(budget, onTimeout: () {});
    } finally {
      _closed = true;
      _pending.clear();
    }
  }
}

class StreamoraDashboard extends StatefulWidget {
  final TrailersRepository? trailersRepository;
  final Session session;
  final bool preparing;
  final DashboardStartup? startup;
  final AppAppearance appearance;
  final VoidCallback onSettings;
  final List<Widget> headerActions;
  const StreamoraDashboard({
    super.key,
    this.trailersRepository,
    required this.session,
    this.preparing = false,
    this.startup,
    required this.appearance,
    required this.onSettings,
    this.headerActions = const [],
  });
  @override
  State<StreamoraDashboard> createState() => _StreamoraDashboardState();
}

class _StreamoraDashboardState extends State<StreamoraDashboard>
    with SingleTickerProviderStateMixin, _DashboardActions {
  late final seriesFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late Future<List<WatchEntry>> watching = loadHistory();
  late Future<List<ContentItem>> live = loadLive();
  ContentItem? featured;
  List<EpgProgramme> programmes = [];
  final guides = <String, Future<List<EpgProgramme>>>{};
  Future<List<EpgProgramme>> channelGuide(ContentItem item) =>
      guides.putIfAbsent(item.id, () async {
        final p = provider;
        return p is EpgProvider
            ? (p as EpgProvider).getEpg(item)
            : <EpgProgramme>[];
      });
  Timer? refresh;
  int guideVersion = 0;
  final _featureRevision = ValueNotifier<int>(0);
  bool loadingGuide = false;
  final musicCatalog = GlobalKey<MusicVideosScreenState>();
  final radioCatalog = GlobalKey<RadioScreenState>();
  bool musicActive = false, radioActive = false;
  bool get collapsed =>
      musicActive ||
      radioActive ||
      seriesActive ||
      moviesActive ||
      trailersActive;
  DateTime? exitPressed;
  bool seriesActive = false, seriesCreated = false;
  bool moviesActive = false, moviesCreated = false;
  bool trailersActive = false, trailersCreated = false;
  final trailerCatalog = GlobalKey<TrailersScreenState>();
  void openTrailers() {
    musicActive = false;
    radioActive = false;
    setState(() {
      trailersActive = true;
      trailersCreated = true;
      moviesActive = false;
      seriesActive = false;
      lastNav = 'Trailers';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) trailerCatalog.currentState?.focusEntry();
    });
  }

  final movieCatalog = GlobalKey<SeriesCatalogScreenState>();
  SeriesCatalogScreenState? get activeCatalog =>
      moviesActive ? movieCatalog.currentState : seriesCatalog.currentState;
  void openMovies() {
    musicActive = false;
    radioActive = false;
    seriesFade
      ..duration = context.skin.motion(220)
      ..forward(from: 0);
    setState(() {
      trailersActive = false;
      moviesActive = true;
      moviesCreated = true;
      seriesActive = false;
      lastNav = 'Movies';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) movieCatalog.currentState?.focusEntry();
    });
  }

  final seriesCatalog = GlobalKey<SeriesCatalogScreenState>();
  void openSeries() {
    musicActive = false;
    radioActive = false;
    seriesFade
      ..duration = context.skin.motion(220)
      ..forward(from: 0);
    setState(() {
      trailersActive = false;
      seriesActive = true;
      moviesActive = false;
      seriesCreated = true;
      lastNav = 'Series';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) seriesCatalog.currentState?.focusEntry();
    });
  }

  void openHome() {
    musicActive = false;
    radioActive = false;
    setState(() {
      trailersActive = false;
      seriesActive = false;
      moviesActive = false;
    });
    navNode('Home').requestFocus();
  }

  void openRadio() {
    setState(() {
      musicActive = false;
      radioActive = true;
      trailersActive = false;
      moviesActive = false;
      seriesActive = false;
      lastNav = 'Radio';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) radioCatalog.currentState?.focusEntry();
    });
  }

  final contentScroll = ScrollController();
  final navNodes = <String, FocusNode>{};
  final navAnchors = <String, LayerLink>{};
  final railFocus = FocusNode(debugLabel: 'dashboard sidebar');
  final contentFocus = FocusNode(debugLabel: 'dashboard content');
  final liveFocus = FocusNode(debugLabel: 'dashboard Live TV');
  final historyFocus = FocusNode(debugLabel: 'dashboard Continue Watching');

  KeyEventResult focusHistory() {
    // Limit Down to the visible rail, even when a catalog is still mounted.
    final viewport = historyFocus.rect;
    final cards =
        historyFocus.traversalDescendants
            .where((node) => viewport.overlaps(node.rect))
            .toList()
          ..sort((a, b) => a.rect.left.compareTo(b.rect.left));
    if (cards.isNotEmpty) cards.first.requestFocus();
    return KeyEventResult.handled;
  }

  final onNowFocus = FocusNode(debugLabel: 'dashboard On Now');
  final searchFocus = FocusNode(debugLabel: 'dashboard Search');
  final notificationFocus = FocusNode(debugLabel: 'dashboard Notifications');
  Widget notificationsButton() => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        searchFocus.requestFocus();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
        if (headerIndices.isNotEmpty) focusHeader(headerIndices.first);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        if (provider.supportedTypes.contains(ContentType.live)) {
          liveFocus.requestFocus();
        } else {
          returnToNavigation();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: TrailerNotifications(
      key: ObjectKey(provider),
      provider: provider,
      focusNode: notificationFocus,
    ),
  );
  final headerNodes = <int, FocusNode>{};
  FocusNode headerNode(int index) => headerNodes.putIfAbsent(
    index,
    () => FocusNode(debugLabel: 'dashboard header $index'),
  );
  List<int> get headerIndices => [
    for (var i = 0; i < widget.headerActions.length; i++)
      if (widget.headerActions[i] is IconButton ||
          widget.headerActions[i] is PopupMenuButton<String>)
        i,
  ];
  void focusHeader(int index) {
    final node = headerNode(index);
    final target = node.descendants
        .where((n) => n.canRequestFocus && !n.skipTraversal)
        .firstOrNull;
    (target ?? node).requestFocus();
  }

  Widget headerAction(int index) => Focus(
    focusNode: headerNode(index),
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      final position = headerIndices.indexOf(index);
      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
        if (position > 0) {
          focusHeader(headerIndices[position - 1]);
        } else {
          (parental.kidsProfile ? searchFocus : notificationFocus)
              .requestFocus();
        }
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
        if (position + 1 < headerIndices.length) {
          focusHeader(headerIndices[position + 1]);
        }
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        if (provider.supportedTypes.contains(ContentType.live)) {
          onNowFocus.requestFocus();
        } else {
          returnToNavigation();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: widget.headerActions[index],
  );
  String lastNav = 'Home';
  List<String> get navigation => [
    'Home',
    if (provider.supportedTypes.contains(ContentType.live)) 'Live TV',
    if (provider.supportedTypes.contains(ContentType.live)) 'TV Guide',
    if (provider.supportedTypes.contains(ContentType.movies)) 'Movies',
    if (provider.supportedTypes.contains(ContentType.series)) 'Series',
    if (!parental.kidsProfile) 'Trailers',
    if (!parental.kidsProfile) 'Music Videos',
    if (!parental.kidsProfile) 'Radio',
    if (!parental.hidden(CategoryLocks.recordingsCategory(ContentType.live)))
      'Recordings',
    if (provider.supportedTypes.contains(ContentType.live)) 'Multiview',
    'Phone companion',
  ];
  FocusNode navNode(String title) => navNodes.putIfAbsent(
    title,
    () => FocusNode(debugLabel: 'dashboard nav $title'),
  );
  FocusNode? previousDashboardFocus;
  void returnToNavigation() {
    if (!collapsed && contentFocus.hasFocus) {
      previousDashboardFocus = FocusManager.instance.primaryFocus;
    }
    navNode(
      musicActive
          ? 'Music Videos'
          : radioActive
          ? 'Radio'
          : trailersActive
          ? 'Trailers'
          : moviesActive
          ? 'Movies'
          : seriesActive
          ? 'Series'
          : 'Home',
    ).requestFocus();
  }

  KeyEventResult navigationKey(String title, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final index = navigation.indexOf(title);
    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final direction = event.logicalKey == LogicalKeyboardKey.arrowDown
          ? 1
          : -1;
      if (direction == 1 && index == navigation.length - 1) {
        if (headerIndices.isNotEmpty) focusHeader(headerIndices.first);
        return KeyEventResult.handled;
      }
      final next = (index + direction).clamp(0, navigation.length - 1);
      navNode(navigation[next]).requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      if (musicActive) {
        musicCatalog.currentState?.focusEntry();
      } else if (radioActive) {
        radioCatalog.currentState?.focusEntry();
      } else if (trailersActive) {
        trailerCatalog.currentState?.focusEntry();
      } else if (seriesActive || moviesActive) {
        activeCatalog?.focusEntry();
      } else if (previousDashboardFocus?.context != null) {
        previousDashboardFocus!.requestFocus();
      } else if (provider.supportedTypes.contains(ContentType.live)) {
        liveFocus.requestFocus();
      } else {
        searchFocus.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void initState() {
    super.initState();
    if (!widget.preparing) focusHomeAfterLayout();
    widget.startup?.track(watching);
    widget.startup?.track(live);
    widget.session.addListener(companionSessionChanged);
    history.addListener(historyChanged);
    parental.addListener(historyChanged);
    unawaited(
      live.then<void>((_) {}, onError: (Object error, StackTrace stack) {}),
    );
    refresh = Timer.periodic(const Duration(minutes: 1), (_) {
      guides.clear();
      if (featured != null) unawaited(selectFeature(featured!));
    });
  }

  @override
  void didUpdateWidget(covariant StreamoraDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preparing && !widget.preparing) focusHomeAfterLayout();
  }

  void focusHomeAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.preparing) navNode('Home').requestFocus();
    });
  }

  @override
  void dispose() {
    widget.session.removeListener(companionSessionChanged);
    railFocus.dispose();
    contentFocus.dispose();
    for (final node in navNodes.values) {
      node.dispose();
    }
    for (final node in headerNodes.values) {
      node.dispose();
    }
    liveFocus.dispose();
    historyFocus.dispose();
    onNowFocus.dispose();
    searchFocus.dispose();
    notificationFocus.dispose();
    contentScroll.dispose();
    refresh?.cancel();
    seriesFade.dispose();
    _featureRevision.dispose();
    history.removeListener(historyChanged);
    parental.removeListener(historyChanged);
    unawaited(companion?.stop());
    unawaited(RadioPlaybackService.stopIfActive());
    super.dispose();
  }

  void historyChanged() {
    if (mounted) {
      setState(() {
        watching = loadHistory();
      });
    }
  }

  Future<List<ContentItem>> loadLive() async {
    if (!provider.supportedTypes.contains(ContentType.live)) return [];
    var rows = await visible(
      await MyList.forProvider(provider).items(ContentType.live),
    );
    if (rows.isEmpty) {
      final last = await LastLiveChannel.forProvider(provider).load();
      if (last != null) rows = await visible([last]);
    }
    rows = rows.take(6).toList();
    if (mounted && rows.isNotEmpty) unawaited(selectFeature(rows.first));
    return rows;
  }

  Future<void> selectFeature(ContentItem item) async {
    final version = ++guideVersion;
    featured = item;
    programmes = [];
    loadingGuide = true;
    _featureRevision.value++;
    try {
      final request = channelGuide(item);
      widget.startup?.track(request);
      final guide = await request;
      if (mounted && version == guideVersion) programmes = guide;
    } catch (_) {
      /* The channel remains available when its guide is missing. */
    } finally {
      if (mounted && version == guideVersion) {
        loadingGuide = false;
        _featureRevision.value++;
      }
    }
  }

  @override
  Future<void> push(Widget screen, {VoidCallback? onPresented}) async {
    final closed = Navigator.of(
      context,
    ).push(SmoothPageRoute<void>(builder: (_) => screen));
    onPresented?.call();
    await closed;
    if (mounted) {
      historyChanged();
      setState(() {
        live = loadLive();
      });
    }
  }

  void browse(ContentType type) => push(
    type == ContentType.live
        ? LiveTvLaunchScreen(provider: provider)
        : BrowseScreen(
            provider: provider,
            type: type,
            appearance: widget.appearance,
          ),
  );
  Future<ContentType?> chooseType(String title) => showDialog<ContentType>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        for (final type in provider.supportedTypes)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, type),
            child: Text(type.label),
          ),
      ],
    ),
  );
  Future<void> guide() =>
      push(LiveTvLaunchScreen(provider: provider, openGuide: true));
  Widget nav(
    String title,
    IconData icon,
    VoidCallback action, {
    bool selected = false,
  }) {
    final expanded = !collapsed;
    final button = SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) => navigationKey(title, event),
          child: Semantics(
            label: expanded ? null : title,
            child: TextButton(
              focusNode: navNode(title),
              autofocus: !widget.preparing && title == 'Home',
              onFocusChange: (focused) {
                if (focused) {
                  lastNav = title;
                  final target = navNode(title).context;
                  if (target != null) {
                    Scrollable.ensureVisible(
                      target,
                      duration: const Duration(milliseconds: 120),
                    );
                  }
                }
              },
              onPressed: action,
              style:
                  TextButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    foregroundColor: context.skin.secondaryText,
                    backgroundColor: selected
                        ? context.skin.text.withValues(alpha: .06)
                        : Colors.transparent,
                    minimumSize: const Size(double.infinity, 40),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        context.skin.radius(8),
                      ),
                    ),
                  ).copyWith(
                    foregroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.focused)
                          ? context.skin.prefs.originalColors
                                ? context.skin.accent
                                : context.skin.label
                          : selected
                          ? context.skin.prefs.originalColors
                                ? Colors.white
                                : context.skin.selectedIcon
                          : context.skin.secondaryText,
                    ),
                    overlayColor: const WidgetStatePropertyAll(
                      Colors.transparent,
                    ),
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.focused)
                          ? context.skin.active(
                              Colors.white.withValues(alpha: .08),
                            )
                          : selected && !context.skin.prefs.originalColors
                          ? context.skin.hover
                          : Colors.transparent,
                    ),
                  ),
              child: Row(
                children: [
                  Icon(icon, size: 23),
                  if (expanded) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final entry = expanded
        ? button
        : CompositedTransformTarget(
            link: navAnchors.putIfAbsent(title, LayerLink.new),
            child: button,
          );
    return MediaQuery.orientationOf(context) == Orientation.landscape
        ? Flexible(child: entry)
        : entry;
  }

  // Paint above the active panel without resizing the rail or taking focus.
  Widget collapsedNavLabel() => ListenableBuilder(
    listenable: Listenable.merge(navNodes.values.toList()),
    builder: (context, _) {
      final title = navNodes.entries
          .where((entry) => entry.value.hasPrimaryFocus)
          .firstOrNull
          ?.key;
      final link = navAnchors[title];
      if (title == null || link == null) return const SizedBox.shrink();
      return IgnorePointer(
        child: ExcludeSemantics(
          child: CompositedTransformFollower(
            link: link,
            showWhenUnlinked: false,
            targetAnchor: Alignment.centerRight,
            followerAnchor: Alignment.centerLeft,
            offset: const Offset(6, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: context.skin.sidebar,
                border: Border.all(color: context.skin.subtleBorder),
                borderRadius: BorderRadius.circular(context.skin.radius(6)),
              ),
              child: Text(
                title,
                key: const ValueKey('dashboard-nav-label'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.skin.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget sectionHeading(String label, bool expanded) => expanded
      ? Padding(
          padding: const EdgeInsets.fromLTRB(18, 5, 12, 2),
          child: Text(
            label.toUpperCase(),
            style: TextStyle(
              color: context.skin.disabledText,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.1,
            ),
          ),
        )
      : const Divider(indent: 18, endIndent: 18, height: 8);

  Widget navigationItems(List<Widget> items) {
    const key = ValueKey('dashboard-navigation-list');
    const padding = EdgeInsets.symmetric(vertical: 3);
    if (MediaQuery.orientationOf(context) == Orientation.landscape) {
      return Padding(
        key: key,
        padding: padding,
        child: Column(children: items),
      );
    }
    return ListView(key: key, padding: padding, children: items);
  }

  Widget rail() {
    final expanded = !collapsed;
    return Focus(
      focusNode: railFocus,
      canRequestFocus: false,
      child: AnimatedContainer(
        key: const ValueKey('dashboard-sidebar'),
        duration: Duration.zero,
        curve: Curves.easeOutCubic,
        width: expanded ? 230 : 72,
        color: context.skin.base(const Color(0xff0b0d11), context.skin.sidebar),
        child: Column(
          children: [
            SizedBox(
              height: 48,
              child: Center(
                child: Text(
                  expanded ? 'Streamora' : 'S',
                  style: TextStyle(
                    color: context.skin.accent,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            Divider(height: 1, color: context.skin.ink(Colors.white10)),
            Expanded(
              child: navigationItems([
                sectionHeading('Main', expanded),
                nav(
                  'Home',
                  Icons.home_outlined,
                  openHome,
                  selected:
                      !seriesActive &&
                      !moviesActive &&
                      !trailersActive &&
                      !musicActive &&
                      !radioActive,
                ),
                if (provider.supportedTypes.contains(ContentType.live)) ...[
                  nav(
                    'Live TV',
                    Icons.tv_outlined,
                    () => browse(ContentType.live),
                  ),
                ],
                if (provider.supportedTypes.contains(ContentType.live))
                  nav('TV Guide', Icons.view_list_outlined, guide),
                if (provider.supportedTypes.contains(ContentType.movies))
                  nav(
                    'Movies',
                    Icons.movie_outlined,
                    openMovies,
                    selected: moviesActive,
                  ),
                if (provider.supportedTypes.contains(ContentType.series))
                  nav(
                    'Series',
                    Icons.video_library_outlined,
                    openSeries,
                    selected: seriesActive,
                  ),
                sectionHeading('Discover', expanded),
                if (!parental.kidsProfile)
                  nav(
                    'Trailers',
                    Icons.smart_display_outlined,
                    openTrailers,
                    selected: trailersActive,
                  ),
                if (!parental.kidsProfile)
                  nav(
                    'Music Videos',
                    Icons.music_video,
                    () => setState(() {
                      // Release visited catalogues while browsing music. Back only reveals Home.
                      moviesCreated = seriesCreated = trailersCreated = false;
                      musicActive = true;
                      radioActive = false;
                      trailersActive = false;
                      moviesActive = false;
                      seriesActive = false;
                      lastNav = 'Music Videos';
                    }),
                  ),
                if (!parental.kidsProfile)
                  nav(
                    'Radio',
                    Icons.radio_outlined,
                    openRadio,
                    selected: radioActive,
                  ),
                sectionHeading('Tools', expanded),
                if (!parental.hidden(
                  CategoryLocks.recordingsCategory(ContentType.live),
                ))
                  nav(
                    'Recordings',
                    Icons.fiber_manual_record_outlined,
                    recordings,
                  ),
                if (provider.supportedTypes.contains(ContentType.live))
                  nav('Multiview', Icons.grid_view, () async {
                    final channels = await live;
                    if (mounted && channels.isNotEmpty) {
                      await openItem(
                        featured ?? channels.first,
                        multiview: true,
                      );
                    }
                  }),
                nav(
                  'Phone companion',
                  Icons.phonelink_outlined,
                  phoneCompanion,
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  EpgProgramme? get current =>
      programmes.where((p) => p.isCurrent(DateTime.now())).firstOrNull;

  Widget livePanel(double livePanelHeight) => LayoutBuilder(
    builder: (context, size) {
      final now = Container(
        key: const ValueKey('dashboard-on-now'),
        height: livePanelHeight,
        decoration: BoxDecoration(
          color: context.skin.panel(0xff171f2b),
          borderRadius: BorderRadius.circular(context.skin.radius(16)),
          border: Border.all(color: context.skin.ink(Colors.white10)),
        ),
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              liveFocus.requestFocus();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              return focusHistory();
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
              searchFocus.requestFocus();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: OnNowPanel(
            entryFocusNode: onNowFocus,
            loadGuide: channelGuide,
            onInitialLoad: widget.startup?.track,
            embedded: true,
            provider: provider,
            onOpen: selectFeature,
          ),
        ),
      );
      final highlightedNow = ListenableBuilder(
        listenable: onNowFocus,
        child: now,
        builder: (context, child) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(context.skin.radius(16)),
            border: Border.all(
              color: onNowFocus.hasFocus
                  ? context.skin.accent
                  : Colors.transparent,
              width: 2,
            ),
          ),
          child: child,
        ),
      );
      if (size.maxWidth < 580) {
        return Column(
          children: [
            feature(livePanelHeight),
            const SizedBox(height: 18),
            highlightedNow,
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: feature(livePanelHeight)),
          const SizedBox(width: 18),
          Expanded(flex: 1, child: highlightedNow),
        ],
      );
    },
  );

  Widget feature(double height) => ListenableBuilder(
    listenable: liveFocus,
    child: ListenableBuilder(
      listenable: _featureRevision,
      builder: (_, _) => featureContent(height),
    ),
    builder: (context, child) => AnimatedContainer(
      key: const ValueKey('dashboard-live-focus-border'),
      duration: context.skin.motion(240),
      curve: Curves.easeOutCubic,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(context.skin.radius(16)),
        border: Border.all(
          color: liveFocus.hasFocus ? context.skin.accent : Colors.transparent,
          width: 2,
        ),
      ),
      child: child,
    ),
  );

  Widget featureContent(double livePanelHeight) {
    // Keep both programme lines and the play button inside compact panels.
    final compact =
        livePanelHeight < 230 ||
        (livePanelHeight < 250 &&
            MediaQuery.textScalerOf(context).scale(26) > 26);
    final progressGap = SizedBox(height: compact ? 6 : 12);
    final item = featured;
    final programme = current;
    final seconds = programme?.end.difference(programme.start).inSeconds ?? 0;
    final fraction = programme == null || seconds <= 0
        ? null
        : (DateTime.now().difference(programme.start).inSeconds / seconds)
              .clamp(0.0, 1.0);
    return Container(
      key: const ValueKey('dashboard-live-feature'),
      height: livePanelHeight,
      padding: EdgeInsets.symmetric(
        horizontal: 18,
        vertical: ((livePanelHeight - 194) / 2).clamp(6.0, 18.0),
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            context.skin.active(const Color(0xff1c334f)),
            context.skin.panel(0xff132135),
          ],
        ),
        borderRadius: BorderRadius.circular(context.skin.radius(16)),
        border: Border.all(color: context.skin.ink(Colors.white10)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.circle, size: 7, color: context.skin.live),
                    SizedBox(width: 7),
                    Text(
                      'LIVE TV',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Text(
                  item?.name ?? 'Live TV',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.skin.secondaryText,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  programme?.title ??
                      (loadingGuide
                          ? 'Loading programme guide...'
                          : 'Discover your live channels'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                progressGap,
                if (fraction != null)
                  LinearProgressIndicator(
                    value: fraction,
                    minHeight: 3,
                    color: context.skin.accent,
                    backgroundColor: context.skin.ink(Colors.white12),
                  ),
                progressGap,
                Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      onNowFocus.requestFocus();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      return focusHistory();
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      returnToNavigation();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      searchFocus.requestFocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: FilledButton.icon(
                    focusNode: liveFocus,
                    onPressed: item == null
                        ? () => browse(ContentType.live)
                        : () => openItem(item),
                    style: FilledButton.styleFrom(
                      backgroundColor: context.skin.accent,
                      foregroundColor: context.skin.prefs.originalColors
                          ? Colors.black
                          : context.skin.onAccent,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: const Icon(Icons.play_arrow, size: 20),
                    label: const Text('Watch Live', maxLines: 1),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 128,
                    maxHeight: 128,
                  ),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Container(
                      key: const ValueKey('dashboard-channel-artwork'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: context.skin
                            .ink(Colors.white)
                            .withValues(alpha: .06),
                        borderRadius: BorderRadius.circular(
                          context.skin.radius(14),
                        ),
                      ),
                      child: item?.artwork == null
                          ? Icon(
                              Icons.live_tv_rounded,
                              size: 48,
                              color: context.skin.mutedText,
                            )
                          : SharedArtworkImage(
                              kind: ArtworkKind.poster,
                              imageUrl: item!.artwork.toString(),
                              fit: BoxFit.contain,
                              errorWidget: (_, _, _) => Icon(
                                Icons.live_tv_rounded,
                                size: 48,
                                color: context.skin.mutedText,
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget continueWatching() => FutureBuilder<List<WatchEntry>>(
    future: watching,
    builder: (context, snapshot) {
      final entries = snapshot.data ?? [];
      if (BrowsingModeSettings.instance.lite) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Continue watching',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 160,
              child: entries.isEmpty
                  ? const Center(
                      child: Text(
                        'Your unfinished movies and episodes will appear here.',
                      ),
                    )
                  : LiteMediaList(
                      title: watchingTitle,
                      onRemove: (item) =>
                          confirmHistoryRemoval(context, history, item),
                      items: entries.map((e) => e.item).toList(),
                      up: () {
                        if (provider.supportedTypes.contains(
                          ContentType.live,
                        )) {
                          liveFocus.requestFocus();
                        } else {
                          searchFocus.requestFocus();
                        }
                      },
                      left: returnToNavigation,
                      onOpen: (item) async {
                        await openItem(item);
                      },
                      subtitle: (item) {
                        final entry = entries.firstWhere(
                          (e) =>
                              e.item.id == item.id && e.item.type == item.type,
                        );
                        return '${entry.item.type != ContentType.series || entry.episode == null ? '' : 'S${entry.episode!.season} E${entry.episode!.number} \u00b7 '}${entry.remainingLabel}';
                      },
                      progress: (item) {
                        final entry = entries.firstWhere(
                          (e) =>
                              e.item.id == item.id && e.item.type == item.type,
                        );
                        return entry.duration <= Duration.zero
                            ? null
                            : entry.position.inMilliseconds /
                                  entry.duration.inMilliseconds;
                      },
                    ),
            ),
          ],
        );
      }
      // Keep the entire focus subtree attached to the title when a playback
      // update moves it to the front while another route is on top.
      Key entryKey(WatchEntry e) => ValueKey((e.item.type, e.item.id));
      final indices = {
        for (var i = 0; i < entries.length; i++) entryKey(entries[i]): i,
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Continue watching',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (entries.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(
                'Your unfinished movies and episodes will appear here.',
                style: TextStyle(color: context.skin.mutedText),
              ),
            )
          else
            SizedBox(
              height: _DashboardTitleCard.rowHeight(context),
              child: ListView.separated(
                key: const PageStorageKey('dashboard-history'),
                findItemIndexCallback: (key) => indices[key],
                scrollCacheExtent: ScrollCacheExtent.pixels(64),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(5),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (_, index) {
                  final entry = entries[index];
                  return Focus(
                    key: entryKey(entry),
                    canRequestFocus: false,
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                        if (provider.supportedTypes.contains(
                          ContentType.live,
                        )) {
                          liveFocus.requestFocus();
                        } else {
                          searchFocus.requestFocus();
                        }
                        if (contentScroll.hasClients) contentScroll.jumpTo(0);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                          index == 0) {
                        returnToNavigation();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: _DashboardTitleCard(
                      provider: provider,
                      episode: entry.episode,
                      onInitialLoad: widget.startup?.track,
                      key: ValueKey('${entry.item.type}:${entry.item.id}'),
                      item: entry.item,
                      onTap: () => openItem(entry.item),
                      onRemove: () =>
                          confirmHistoryRemoval(context, history, entry.item),
                      metadata:
                          '${entry.item.type != ContentType.series || entry.episode == null ? '' : 'S${entry.episode!.season} E${entry.episode!.number} \u00b7 '}${entry.remainingLabel}',
                      progress: entry.duration.inSeconds <= 0
                          ? 0
                          : (entry.position.inSeconds /
                                    entry.duration.inSeconds)
                                .clamp(0.0, 1.0),
                    ),
                  );
                },
              ),
            ),
        ],
      );
    },
  );

  Widget dashboardContent() => LayoutBuilder(
    builder: (context, bounds) {
      final hasLive = provider.supportedTypes.contains(ContentType.live);
      var panelHeight = (bounds.maxHeight - 310).clamp(230.0, 260.0);
      var spacing = 1.0;
      // On compact TVs the history rail can fit its captions but still sit
      // below the viewport. Reserve the entire rail before allocating gaps.
      if (hasLive &&
          bounds.maxWidth >= 650 &&
          !BrowsingModeSettings.instance.lite) {
        const header = 56.0;
        final heading = MediaQuery.textScalerOf(context).scale(20) * 1.5 + 8;
        final room =
            bounds.maxHeight -
            header -
            heading -
            _DashboardTitleCard.rowHeight(context);
        const gaps = 12.0 + 14 + 16;
        spacing = ((room - panelHeight) / gaps).clamp(.25, 1.0);
        panelHeight = (room - gaps * spacing).clamp(206.0, panelHeight);
      }
      return SingleChildScrollView(
        controller: contentScroll,
        key: const PageStorageKey('dashboard-scroll'),
        padding: EdgeInsets.fromLTRB(20, 12 * spacing, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            dashboardHeader(),
            SizedBox(height: 14 * spacing),
            if (hasLive) ...[
              livePanel(panelHeight),
              SizedBox(height: 16 * spacing),
            ],
            Focus(
              focusNode: historyFocus,
              canRequestFocus: false,
              child: continueWatching(),
            ),
          ],
        ),
      );
    },
  );

  Widget dashboardHeader() => LayoutBuilder(
    builder: (context, size) {
      final searchButton = Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            if (!parental.kidsProfile) {
              notificationFocus.requestFocus();
            }
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            returnToNavigation();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            if (provider.supportedTypes.contains(ContentType.live)) {
              liveFocus.requestFocus();
            } else {
              returnToNavigation();
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: OutlinedButton.icon(
          key: const ValueKey('dashboard-search'),
          focusNode: searchFocus,
          onPressed: search,
          style: ButtonStyle(
            foregroundColor: WidgetStatePropertyAll(context.skin.text),
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? context.skin.active(const Color(0xff284f77))
                  : Colors.transparent,
            ),
            side: WidgetStateProperty.resolveWith(
              (states) => BorderSide(
                color: states.contains(WidgetState.focused)
                    ? context.skin.accent
                    : context.skin.subtleBorder,
              ),
            ),
          ),
          icon: const Icon(Icons.search, size: 18),
          label: const Text('Search', style: TextStyle(fontSize: 12)),
        ),
      );
      final weather = const SizedBox(
        width: 200,
        child: WeatherPanel(compact: true),
      );
      if (size.maxWidth >= 650) {
        return Row(
          children: [
            searchButton,
            if (!parental.kidsProfile) notificationsButton(),
            const Spacer(),
            weather,
            for (var i = 0; i < widget.headerActions.length; i++)
              headerAction(i),
          ],
        );
      }
      return Column(
        children: [
          Row(
            children: [
              searchButton,
              if (!parental.kidsProfile) notificationsButton(),
              const Spacer(),
              Flexible(child: weather),
            ],
          ),
          if (widget.headerActions.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.end,
                children: [
                  for (var i = 0; i < widget.headerActions.length; i++)
                    headerAction(i),
                ],
              ),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: BrowsingModeSettings.instance,
    builder: (context, _) => buildDashboard(context),
  );

  Widget buildDashboard(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (widget.preparing) return;
      if (!didPop && (trailersActive || musicActive || radioActive)) {
        openHome();
        return;
      }
      if (!didPop && !seriesActive && !moviesActive) {
        final now = DateTime.now();
        if (exitPressed != null &&
            now.difference(exitPressed!) < const Duration(seconds: 2)) {
          unawaited(SystemNavigator.pop());
        } else {
          exitPressed = now;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Press Back again to exit'),
              duration: Duration(seconds: 2),
            ),
          );
        }
        return;
      }
      if (!didPop &&
          (seriesActive || moviesActive) &&
          activeCatalog?.handleBack() != true) {
        openHome();
      }
    },
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: context.skin.background,
        gradient: switch (context.skin.prefs['backgroundStyle']) {
          'solid' || 'ambient' => null,
          'gradient' => context.skin.gradient,
          _ => LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              context.skin.panel(0xff17273b),
              context.skin.canvas(0xff0f1520),
              context.skin.canvas(0xff090d14),
            ],
          ),
        },
      ),
      child: Stack(
        children: [
          Row(
            children: [
              rail(),
              Expanded(
                child: Focus(
                  focusNode: contentFocus,
                  canRequestFocus: false,
                  child: radioActive
                      ? RadioScreen(
                          key: radioCatalog,
                          scope: history.scope,
                          onBack: openHome,
                          onNavigation: () => navNode('Radio').requestFocus(),
                        )
                      : IndexedStack(
                          index: musicActive
                              ? 4
                              : trailersActive
                              ? 3
                              : moviesActive
                              ? 2
                              : seriesActive
                              ? 1
                              : 0,
                          children: [
                            dashboardContent(),
                            if (seriesCreated)
                              TickerMode(
                                enabled: seriesActive,
                                child: FadeTransition(
                                  opacity: seriesFade.drive(
                                    CurveTween(curve: Curves.easeOut),
                                  ),
                                  child: SeriesCatalogScreen(
                                    key: seriesCatalog,
                                    active: seriesActive,
                                    provider: provider,
                                    onNavigation: () =>
                                        navNode('Series').requestFocus(),
                                    onSettings: widget.onSettings,
                                    headerActions: widget.headerActions,
                                  ),
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            if (moviesCreated)
                              TickerMode(
                                enabled: moviesActive,
                                child: FadeTransition(
                                  opacity: seriesFade.drive(
                                    CurveTween(curve: Curves.easeOut),
                                  ),
                                  child: SeriesCatalogScreen(
                                    key: movieCatalog,
                                    active: moviesActive,
                                    type: ContentType.movies,
                                    provider: provider,
                                    onNavigation: () =>
                                        navNode('Movies').requestFocus(),
                                    onSettings: widget.onSettings,
                                    headerActions: widget.headerActions,
                                  ),
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            if (trailersCreated)
                              TickerMode(
                                enabled: trailersActive,
                                child: TrailersScreen(
                                  key: trailerCatalog,
                                  provider: provider,
                                  repository: widget.trailersRepository,
                                  onNavigation: () =>
                                      navNode('Trailers').requestFocus(),
                                  onBack: openHome,
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            if (musicActive)
                              MusicVideosScreen(
                                key: musicCatalog,
                                scope: history.scope,
                                onBack: openHome,
                                onNavigation: () =>
                                    navNode('Music Videos').requestFocus(),
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
          RadioMiniPlayer(scope: history.scope),
          if (collapsed) collapsedNavLabel(),
        ],
      ),
    ),
  );
}

/// Focus effects are local: dashboard, EPG requests and artwork stay stable.
class _DashboardTitleCard extends StatefulWidget {
  static const width = 220.0;
  static double rowHeight(BuildContext context) {
    final text = MediaQuery.textScalerOf(context);
    // Row padding, card insets, progress, gaps and two single-line captions.
    return 10 +
        8 +
        (width - 8) * 9 / 16 +
        8 +
        7 +
        3 +
        (text.scale(14) * 1.4).ceil() +
        (text.scale(11) * 1.4).ceil();
  }

  final IptvProvider provider;
  final Episode? episode;
  final ContentItem item;
  final String metadata;
  final double? progress;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  final ValueChanged<Future<Object?>>? onInitialLoad;
  const _DashboardTitleCard({
    required this.provider,
    required this.episode,
    this.onInitialLoad,
    super.key,
    required this.item,
    required this.metadata,
    this.progress,
    required this.onTap,
    this.onRemove,
  });
  @override
  State<_DashboardTitleCard> createState() => _DashboardTitleCardState();
}

class _DashboardTitleCardState extends State<_DashboardTitleCard> {
  bool focused = false;
  @override
  Widget build(BuildContext context) => widget.onRemove == null
      ? card(context)
      : HistoryRemoteAction(
          onOpen: widget.onTap,
          onRemove: widget.onRemove!,
          child: card(context),
        );
  Widget card(BuildContext context) => SizedBox(
    width: _DashboardTitleCard.width,
    child: AnimatedContainer(
      duration: context.skin.motion(240),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        boxShadow: context.skin.shadow(focused),
        color: focused
            ? context.skin.active(const Color(0xff293d54))
            : Colors.transparent,
        borderRadius: BorderRadius.circular(context.skin.radius(12)),
        border: Border.all(
          color: focused ? context.skin.accent : Colors.transparent,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(context.skin.radius(10)),
          onTap: widget.onTap,
          onLongPress: widget.onRemove,
          onFocusChange: (value) {
            setState(() => focused = value);
            if (value) {
              final scrollable = Scrollable.maybeOf(
                context,
                axis: Axis.horizontal,
              );
              final vertical = Scrollable.maybeOf(context, axis: Axis.vertical);
              final renderObject = context.findRenderObject();
              if (renderObject != null) {
                vertical?.position.ensureVisible(
                  renderObject,
                  alignmentPolicy:
                      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                );
                scrollable?.position.ensureVisible(
                  renderObject,
                  alignment: .35,
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                );
              }
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(context.skin.radius(8)),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ContinueWatchingArtwork(
                    item: widget.item,
                    episode: widget.episode,
                    provider: widget.provider,
                    onInitialLoad: widget.onInitialLoad,
                  ),
                ),
              ),
              if (widget.progress != null) ...[
                const SizedBox(height: 5),
                LinearProgressIndicator(
                  value: widget.progress,
                  minHeight: 3,
                  color: context.skin.accent,
                  backgroundColor: context.skin.ink(Colors.white12),
                ),
              ],
              const SizedBox(height: 7),
              Text(
                watchingTitle(widget.item),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                widget.metadata,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.3,
                  color: context.skin.ink(Colors.white60),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
