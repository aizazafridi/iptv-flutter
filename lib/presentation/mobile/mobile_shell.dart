part of '../dashboard.dart';

class MobileShell extends StreamoraDashboard {
  final VoidCallback onProfiles;
  const MobileShell({
    super.key,
    required super.session,
    required super.appearance,
    required super.onSettings,
    required this.onProfiles,
    super.preparing,
    super.startup,
  });
  @override
  State<StreamoraDashboard> createState() => _MobileShellState();
}

class _MobileShellState extends State<StreamoraDashboard>
    with _DashboardActions {
  static const labels = ['Home', 'Live TV', 'Movies', 'Series', 'More'];
  static const icons = [
    Icons.home_rounded,
    Icons.live_tv,
    Icons.movie_outlined,
    Icons.video_library_outlined,
    Icons.more_horiz,
  ];
  int tab = 0;
  final loaded = {0};
  late final list = MyList.forProvider(provider);
  DashboardStartup? get startup => widget.startup;
  @override
  void initState() {
    super.initState();
    parental.addListener(policyChanged);
    widget.session.addListener(companionSessionChanged);
    unawaited(
      parental.load().then((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  void policyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    parental.removeListener(policyChanged);
    widget.session.removeListener(companionSessionChanged);
    unawaited(companion?.stop());
    unawaited(RadioPlaybackService.stopIfActive());
    super.dispose();
  }

  @override
  Future<void> push(Widget screen, {VoidCallback? onPresented}) async {
    if (!mounted) return;
    final closing = Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
    onPresented?.call();
    await closing;
    if (screen is RadioScreen && mounted) setState(() {});
  }

  void select(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (i == 1 &&
        tabletLive &&
        provider.supportedTypes.contains(ContentType.live)) {
      push(TabletLive(provider: provider));
      return;
    }
    setState(() {
      tab = i;
      loaded.add(i);
    });
  }

  bool get tabletLive => MobileLayout(MediaQuery.of(context)).expanded;
  @override
  Future<void> Function(ContentItem, List<ContentItem>)? get liveSearchOpener =>
      tabletLive
      ? null
      : (item, rows) => openPhoneChannel(
          item,
          PhoneChannels(rows: rows, label: 'Search results', filter: 'Search'),
        );
  Future<void> openPhoneChannel(ContentItem item, PhoneChannels channels) {
    if (tabletLive) return openItem(item);
    return withTitleAccess(
      context,
      provider,
      item,
      () => openAuthorized(item, false, false, null, phoneChannels: channels),
    );
  }

  @override
  Future<void> openAuthorized(
    ContentItem item,
    bool autoPlay,
    bool multiview,
    VoidCallback? onPresented, {
    PhoneChannels? phoneChannels,
  }) {
    if (item.type == ContentType.live && !multiview && tabletLive) {
      return push(
        TabletLive(provider: provider, initialChannel: item),
        onPresented: onPresented,
      );
    }
    return super.openAuthorized(
      item,
      autoPlay,
      multiview,
      onPresented,
      phoneChannels: phoneChannels,
    );
  }

  void closePage() => Navigator.of(context).maybePop();
  void tool(String title, Widget child) => push(
    Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(top: false, child: child),
    ),
  );
  Widget more() {
    Widget tile(String name, IconData icon, VoidCallback action) => ListTile(
      leading: Icon(icon, color: context.skin.accent),
      title: Text(name),
      trailing: const Icon(Icons.chevron_right),
      onTap: action,
    );
    final live = provider.supportedTypes.contains(ContentType.live);
    return ListView(
      key: const PageStorageKey('more'),
      children: [
        if (live)
          tile(
            'TV Guide',
            Icons.event_note,
            () => tabletLive
                ? push(TabletLive(provider: provider, guide: true))
                : tool(
                    'TV Guide',
                    MobileLive(
                      provider: provider,
                      tune: openItem,
                      guide: true,
                      onPhoneTune: openPhoneChannel,
                    ),
                  ),
          ),
        if (!parental.kidsProfile) ...[
          tile(
            'Trailers',
            Icons.local_movies_outlined,
            () => push(
              TrailersScreen(
                provider: provider,
                onNavigation: closePage,
                onBack: closePage,
              ),
            ),
          ),
          tile(
            'Music Videos',
            Icons.music_video,
            () => push(
              MusicVideosScreen(
                scope: history.scope,
                onNavigation: closePage,
                onBack: closePage,
              ),
            ),
          ),
          tile(
            'Radio',
            Icons.radio,
            () => push(
              RadioScreen(
                scope: history.scope,
                onNavigation: closePage,
                onBack: closePage,
              ),
            ),
          ),
        ],
        if (!parental.hidden(
          CategoryLocks.recordingsCategory(ContentType.live),
        ))
          tile('Recordings', Icons.fiber_manual_record_outlined, recordings),
        if (live)
          tile(
            'Multiview',
            Icons.grid_view,
            () => tool(
              'Multiview',
              MobileLive(
                provider: provider,
                tune: (c) => openItem(c, multiview: true),
              ),
            ),
          ),
        const Divider(),
        tile('Settings', Icons.settings_outlined, widget.onSettings),
        tile(
          'Profiles',
          Icons.manage_accounts_outlined,
          (widget as MobileShell).onProfiles,
        ),
      ],
    );
  }

  Widget page(int index) {
    if (index == 4) return more();
    if (index == 1) {
      return provider.supportedTypes.contains(ContentType.live)
          ? MobileLive(
              provider: provider,
              tune: openItem,
              active: tab == 1,
              onPhoneTune: openPhoneChannel,
            )
          : const Center(child: Text('Live TV unavailable'));
    }
    return _Feed(
      host: this,
      type: switch (index) {
        2 => ContentType.movies,
        3 => ContentType.series,
        _ => null,
      },
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final media = MediaQuery.of(context);
      final viewport = media.copyWith(size: box.biggest);
      return MediaQuery(data: viewport, child: shell(MobileLayout(viewport)));
    },
  );

  Widget shell(MobileLayout layout) {
    final profile = widget.session.activeProfile;
    final radio = RadioPlaybackService.existing;
    final skin = context.skin;

    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (pop, _) {
        if (!pop && tab != 0) select(0);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            tab == 0 ? 'Stremora' : labels[tab],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 21),
          ),
          actions: [
            IconButton(
              tooltip: 'Search',
              onPressed: search,
              icon: const Icon(Icons.search),
            ),
            if (tab == 0 && !parental.kidsProfile)
              TrailerNotifications(provider: provider),
            IconButton(
              tooltip: 'Profiles',
              onPressed: (widget as MobileShell).onProfiles,
              icon: profile == null
                  ? const Icon(Icons.account_circle_outlined)
                  : ProfileAvatar(profile.avatar, size: 32),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: layout.rail,
          child: Row(
            children: [
              SizedBox(
                width: layout.rail ? layout.railWidth : 0,
                child: !layout.rail
                    ? null
                    : ColoredBox(
                        color: skin.sidebar,
                        child: ListView.builder(
                          primary: false,
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 6,
                          ),
                          itemCount: labels.length,
                          itemBuilder: (_, i) {
                            final selected = tab == i;
                            final icon = Icon(
                              icons[i],
                              color: selected ? skin.accent : skin.text,
                            );
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Material(
                                borderRadius: BorderRadius.circular(
                                  skin.radius(14),
                                ),
                                color: selected
                                    ? skin.accent.withValues(alpha: .16)
                                    : Colors.transparent,
                                child: Semantics(
                                  selected: selected,
                                  button: true,
                                  child: Tooltip(
                                    message: labels[i],
                                    child: InkWell(
                                      onTap: () => select(i),
                                      borderRadius: BorderRadius.circular(
                                        skin.radius(14),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 16,
                                        ),
                                        child: layout.dual
                                            ? Row(
                                                children: [
                                                  icon,
                                                  const SizedBox(width: 10),
                                                  Expanded(
                                                    child: Text(
                                                      labels[i],
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontWeight: selected
                                                            ? FontWeight.bold
                                                            : FontWeight.normal,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              )
                                            : icon,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: IndexedStack(
                        index: tab,
                        children: [
                          for (int i = 0; i < labels.length; i++)
                            TickerMode(
                              enabled: i == tab,
                              child: loaded.contains(i)
                                  ? page(i)
                                  : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                    ),
                    if (radio != null && !parental.kidsProfile)
                      ListenableBuilder(
                        listenable: radio,
                        builder: (_, _) {
                          final station = radio.station;
                          if (!radio.active || station == null) {
                            return const SizedBox.shrink();
                          }
                          return ListTile(
                            title: Text(
                              station.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => push(
                              RadioScreen(
                                scope: history.scope,
                                onNavigation: closePage,
                                onBack: closePage,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: radio.playing ? 'Pause' : 'Play',
                                  onPressed: radio.toggle,
                                  icon: Icon(
                                    radio.playing
                                        ? Icons.pause
                                        : Icons.play_arrow,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Stop radio',
                                  onPressed: radio.stop,
                                  icon: const Icon(Icons.stop),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: layout.rail || layout.keyboard.bottom > 0
            ? null
            : NavigationBar(
                height: 66,
                selectedIndex: tab,
                onDestinationSelected: select,
                backgroundColor: skin.sidebar,
                indicatorColor: skin.accent.withValues(alpha: .18),
                destinations: [
                  for (int i = 0; i < labels.length; i++)
                    NavigationDestination(
                      icon: Icon(icons[i]),
                      selectedIcon: Icon(icons[i], color: skin.accent),
                      label: labels[i],
                    ),
                ],
              ),
      ),
    );
  }
}
