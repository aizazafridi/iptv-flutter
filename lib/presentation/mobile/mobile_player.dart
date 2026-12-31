part of '../player_screen.dart';

class _MobilePlayer extends StatefulWidget {
  final _PlayerScreenState player;
  const _MobilePlayer({required this.player});
  @override
  State<_MobilePlayer> createState() => _MobilePlayerState();
}

class _MobilePlayerState extends State<_MobilePlayer> {
  _PlayerScreenState get p => widget.player;
  static const platform = MethodChannel('streamora/touch');
  bool pip = false, visible = true;
  double volume = 100, brightness = .7;
  bool modified = false;
  double? scrub;
  Timer? hide;
  _PhoneNavigation? phone;
  bool interacting = false;
  bool routeActive = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!p.source.isLive || p.widget.tablet != null) return;
    final compact = !MobileLayout(MediaQuery.of(context)).expanded;
    if (compact) {
      phone ??= _PhoneNavigation(this);
      final active = ModalRoute.isCurrentOf(context) ?? true;
      if (routeActive != active) {
        routeActive = active;
        schedule();
      }
    }
  }

  void holdControls(bool value) {
    interacting = value;
    schedule();
  }

  void revealPhoneControls() {
    if (mounted && !visible) setState(() => visible = true);
    schedule();
  }

  bool theater = false;
  String? reportedId;
  void toggleTabletControls() {
    setState(() => visible = !visible);
    schedule();
  }

  MobileLive? browser;
  Timer? programmeClock;

  void prepareBrowser(ContentItem item) {
    if (browser?.playing?.id == item.id) return;
    final provider = p.widget.provider!;
    final load =
        p.widget.channelEpg ??
        (provider is EpgProvider ? (provider as EpgProvider).getEpg : null);
    final guide = load == null
        ? null
        : Future.sync(() => load(item)).catchError((_) => <EpgProgramme>[]);
    browser = MobileLive(
      provider: provider,
      playing: item,
      playingGuide: guide,
      tune: (channel) async {
        if (!p.switchingChannel &&
            channel.id != (p.liveChannel ?? p.widget.item)?.id) {
          await p.switchLiveChannel(channel);
        }
      },
    );
    programmeClock ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted &&
          !theater &&
          MobileLayout.classify(MediaQuery.sizeOf(context)) !=
              TouchWidth.compact) {
        setState(() {
          // Refresh programme labels without reloading the channel list.
          browser = MobileLive(
            provider: provider,
            playing: browser!.playing,
            playingGuide: browser!.playingGuide,
            tune: browser!.tune!,
          );
        });
      }
    });
  }

  Widget nowPlaying(ContentItem item) => FutureBuilder(
    future: browser?.playingGuide,
    key: ValueKey(item.id),
    builder: (context, s) {
      final now = DateTime.now();
      final current = s.data?.where((e) => e.isCurrent(now)).firstOrNull;
      String time(DateTime date) =>
          TimeOfDay.fromDateTime(date.toLocal()).format(context);
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.name, style: Theme.of(context).textTheme.titleMedium),
            if (current != null) ...[
              Text(
                '${time(current.start)} - ${time(current.end)}  ${current.title}',
              ),
              if (current.description.isNotEmpty)
                Text(
                  current.description,
                  style: TextStyle(color: context.skin.secondaryText),
                ),
            ],
          ],
        ),
      );
    },
  );
  @override
  void initState() {
    super.initState();
    p.widget.tablet?.fullscreen.addListener(bars);
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(capability());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        bars();
        schedule();
      }
    });
  }

  Future<void> capability() async {
    try {
      final enabled = await platform.invokeMethod<bool>('canPip');
      if (mounted) setState(() => pip = enabled == true);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  void bars() => SystemChrome.setEnabledSystemUIMode(
    (p.widget.tablet?.fullscreen.value ?? p.fullscreen)
        ? SystemUiMode.immersiveSticky
        : SystemUiMode.edgeToEdge,
  );
  void schedule() {
    hide?.cancel();
    if (phone != null && (!routeActive || interacting || phone!.busy)) return;
    hide = Timer(const Duration(seconds: 5), () {
      if (mounted && p.playing && scrub == null) {
        setState(() => visible = false);
      }
    });
  }

  @override
  void dispose() {
    phone?.dispose();
    p.widget.tablet?.fullscreen.removeListener(bars);
    programmeClock?.cancel();
    hide?.cancel();
    if (modified) unawaited(platform.invokeMethod<void>('brightness', -1.0));
    super.dispose();
  }

  void adjust(bool left, double value) {
    if (left && defaultTargetPlatform == TargetPlatform.android) {
      modified = true;
      brightness = value.clamp(.03, 1);
      unawaited(platform.invokeMethod<void>('brightness', brightness));
    } else if (!left && p.engine is AudioPlaybackEngine) {
      volume = value.clamp(0, 100);
      unawaited((p.engine as AudioPlaybackEngine).setVolume(volume));
    }
  }

  Future<void> channels(bool guide) async {
    if (p.widget.tablet != null) {
      p.widget.tablet!.browse(guide);
      return;
    }
    final provider = p.widget.provider;
    if (provider == null) return;
    final navigation = MobileLayout(MediaQuery.of(context)).expanded
        ? null
        : phone;
    hide?.cancel();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: Text(guide ? 'TV Guide' : 'Channels')),
          body: SafeArea(
            child: MobileLive(
              provider: provider,
              guide: guide,
              initialList: navigation?.value,
              onPhoneTune: navigation == null
                  ? null
                  : (item, list) async {
                      if (await navigation.select(item, sequence: list) &&
                          ctx.mounted) {
                        Navigator.pop(ctx);
                      }
                    },
              tune: (item) async {
                if (await p.switchLiveChannel(item) && ctx.mounted) {
                  Navigator.pop(ctx);
                }
              },
            ),
          ),
        ),
      ),
    );
    if (mounted) schedule();
  }

  Future<void> enterPip() async {
    hide?.cancel();
    setState(() => visible = false);
    bool entered = false;
    try {
      entered = await platform.invokeMethod<bool>('pip') ?? false;
    } on PlatformException {
      // Android can deny PiP after the capability check.
    } on MissingPluginException {
      pip = false;
    }
    if (!entered && mounted) {
      setState(() => visible = true);
      schedule();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Picture in picture unavailable')),
      );
    }
  }

  Future<void> options() async {
    hide?.cancel();
    final live = p.source.isLive;
    final action = await showModalBottomSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        Widget choice(String label, IconData icon, VoidCallback tap) =>
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(ctx, tap),
            );
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              if (!live)
                choice(
                  'Playback settings',
                  Icons.settings,
                  () => p.vodOverlay(p.vodMore),
                ),
              if (p.engine is AudioTrackPlaybackEngine)
                choice(
                  'Audio tracks',
                  Icons.audiotrack,
                  () => p.vodOverlay(p.audioMenu),
                ),
              choice(
                'Subtitles',
                Icons.closed_caption,
                live ? p.liveCaptionMenu : () => p.vodOverlay(p.subtitleMenu),
              ),
              if (p.engine is VideoDisplayEngine)
                choice('Aspect ratio', Icons.aspect_ratio, () async {
                  await showDialog<void>(
                    context: context,
                    builder: (_) => VideoDisplayDialog(
                      engine: p.engine as VideoDisplayEngine,
                    ),
                  );
                  await p.savePlaybackPreferences();
                }),
              if (p.widget.episodes.isNotEmpty)
                choice('Episodes', Icons.list, p.chooseEpisode),
              if (p.videoRecorder != null)
                choice(
                  p.videoRecorder!.recording ? 'Stop recording' : 'Record',
                  Icons.fiber_manual_record,
                  p.toggleFileRecording,
                ),
              if (live && p.widget.provider != null)
                choice('TV Guide', Icons.calendar_month, () => channels(true)),
              if (live && p.catchUpSupported)
                choice('Catch-up', Icons.history, p.showCatchUp),
              if (live &&
                  p.widget.loadChannels != null &&
                  p.widget.resolveChannel != null &&
                  p.engine is AudioPlaybackEngine)
                choice('Multiview', Icons.grid_view, p.openSplitScreen),
              if (pip)
                choice(
                  'Picture in picture',
                  Icons.picture_in_picture,
                  enterPip,
                ),
              if (defaultTargetPlatform == TargetPlatform.android)
                StatefulBuilder(
                  builder: (_, update) => ListTile(
                    leading: const Icon(Icons.brightness_6),
                    title: Slider(
                      value: brightness,
                      onChanged: (v) => update(() => adjust(true, v)),
                    ),
                  ),
                ),
              if (p.engine is AudioPlaybackEngine)
                StatefulBuilder(
                  builder: (_, update) => ListTile(
                    leading: const Icon(Icons.volume_up),
                    title: Slider(
                      value: volume,
                      max: 100,
                      onChanged: (v) => update(() => adjust(false, v)),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (mounted) {
      schedule();
      action?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (p.widget.tablet != null) return tabletSurface(p.widget.tablet!);
    final live = p.source.isLive;
    final layout = MobileLayout(MediaQuery.of(context));
    final navigation = live && !layout.expanded ? phone : null;
    final item = p.liveChannel ?? p.widget.item;
    final workspace =
        live && layout.expanded && p.widget.provider != null && item != null;
    final split = workspace && !theater;
    if (split) prepareBrowser(item);
    final control = layout.controlSize;
    final end = p.duration.inMilliseconds.toDouble();
    final next = p.showingUpNext ? p.upNextEpisode : null;
    final recorder = p.videoRecorder;
    final show = visible && next == null && !p.vodDrawerOpen;
    Widget button(String label, IconData icon, VoidCallback action) =>
        IconButton(
          tooltip: label,
          style: layout.expanded
              ? IconButton.styleFrom(
                  minimumSize: Size.square(control),
                  iconSize: layout.dual ? 30 : 26,
                )
              : null,
          color: Colors.white,
          icon: Icon(icon),
          onPressed: () {
            schedule();
            action();
          },
        );
    void jump(int sign) =>
        p.seek(p.position + Duration(seconds: sign * p.seekSeconds));
    final surface = LayoutBuilder(
      builder: (context, b) => Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AspectRatio(
              aspectRatio: split
                  ? 16 / 9
                  : p.fullscreen
                  ? b.maxWidth / b.maxHeight
                  : 16 / 9,
              child: p.videoSurface,
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (navigation?.busy == true || interacting) return;
              setState(() => visible = !visible);
              schedule();
            },
            onDoubleTapDown: live
                ? null
                : (d) => jump(d.localPosition.dx < b.maxWidth / 2 ? -1 : 1),
            onVerticalDragUpdate: (d) {
              final x = d.localPosition.dx;
              if (x < 24 || x > b.maxWidth - 24) return;
              final left = x < b.maxWidth / 2;
              adjust(
                left,
                (left ? brightness : volume) -
                    d.delta.dy / b.maxHeight * (left ? 1 : 100),
              );
            },
          ),
          if (p.starting || p.buffering || p.switchingChannel)
            const IgnorePointer(
              child: Center(child: CircularProgressIndicator()),
            ),
          if (show)
            IgnorePointer(
              child: ColoredBox(color: Colors.black.withValues(alpha: .4)),
            ),
          SafeArea(
            child: Stack(
              children: [
                if (show)
                  Align(
                    alignment: Alignment.topCenter,
                    child: Row(
                      children: [
                        button('Back', Icons.arrow_back, p.confirmLiveExit),
                        Expanded(
                          child: navigation != null && item != null
                              ? _PhoneChannelTitle(
                                  navigation: navigation,
                                  id: item.id,
                                  title: p.source.title,
                                )
                              : Text(
                                  p.source.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white),
                                ),
                        ),
                        if (live && recorder != null)
                          IconButton(
                            tooltip: recorder.recording
                                ? 'Stop recording'
                                : 'Record',
                            color: Colors.redAccent,
                            icon: Icon(
                              recorder.recording
                                  ? Icons.stop_circle
                                  : Icons.fiber_manual_record,
                            ),
                            onPressed: recorder.busy
                                ? null
                                : () {
                                    schedule();
                                    p.toggleFileRecording();
                                  },
                          )
                        else if (recorder?.recording == true)
                          const Icon(
                            Icons.fiber_manual_record,
                            color: Colors.red,
                          ),
                        if (pip)
                          button(
                            'Picture in picture',
                            Icons.picture_in_picture,
                            enterPip,
                          ),
                        button('More', Icons.more_vert, options),
                      ],
                    ),
                  ),
                if (show && p.error == null)
                  Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (live && p.widget.loadChannels != null)
                          button(
                            'Previous channel',
                            Icons.skip_previous,
                            () => navigation == null
                                ? p.zapChannel(-1)
                                : navigation.step(-1),
                          ),
                        if (!live && p.previousEpisode != null)
                          button(
                            'Previous episode',
                            Icons.skip_previous,
                            () => p.switchEpisode(p.previousEpisode!),
                          ),
                        if (!live)
                          button(
                            'Rewind ${p.seekSeconds} seconds',
                            Icons.fast_rewind,
                            () => jump(-1),
                          ),
                        button(
                          p.playing ? 'Pause' : 'Play',
                          p.playing
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_fill,
                          p.togglePlayback,
                        ),
                        if (!live)
                          button(
                            'Forward ${p.seekSeconds} seconds',
                            Icons.fast_forward,
                            () => jump(1),
                          ),
                        if (!live && p.nextEpisode != null)
                          button(
                            'Next episode',
                            Icons.skip_next,
                            p.playNextEpisode,
                          ),
                        if (live && p.widget.loadChannels != null)
                          button(
                            'Next channel',
                            Icons.skip_next,
                            () => navigation == null
                                ? p.zapChannel(1)
                                : navigation.step(1),
                          ),
                      ],
                    ),
                  ),
                if (navigation != null && item != null && p.error == null)
                  Positioned.fill(
                    child: _PhoneCarousel(
                      key: const ValueKey('phone-live-carousel'),
                      navigation: navigation,
                      channel: item,
                      shown: show,
                      viewAll: p.widget.provider == null
                          ? null
                          : () => channels(false),
                      onInteraction: holdControls,
                    ),
                  ),
                if (show)
                  // Bound the slider's height so it cannot expand over the transport controls.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: live && layout.dual ? 68 : 56,
                    child: Row(
                      children: [
                        if (live) ...[
                          if (p.widget.provider != null)
                            button(
                              'Channels',
                              Icons.list,
                              () => channels(false),
                            ),
                          if (p.widget.provider != null)
                            button(
                              'TV Guide',
                              Icons.calendar_month,
                              () => channels(true),
                            ),
                          button(
                            'Closed captions',
                            Icons.closed_caption,
                            p.liveCaptionMenu,
                          ),
                          if (p.widget.provider != null &&
                              (p.liveChannel ?? p.widget.item) != null)
                            MyListButton(
                              provider: p.widget.provider!,
                              item: (p.liveChannel ?? p.widget.item)!,
                              compact: true,
                            ),
                          const Spacer(),
                        ] else ...[
                          const SizedBox(width: 10),
                          Text(
                            p.time(
                              scrub == null
                                  ? p.position
                                  : Duration(milliseconds: scrub!.round()),
                            ),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value:
                                  (scrub ??
                                          p.position.inMilliseconds.toDouble())
                                      .clamp(0, end > 0 ? end : 1),
                              max: end > 0 ? end : 1,
                              onChanged: end <= 0 || p.recordingLocksPlayback
                                  ? null
                                  : (v) {
                                      hide?.cancel();
                                      setState(() => scrub = v);
                                    },
                              onChangeEnd: (v) {
                                p.seek(Duration(milliseconds: v.round()));
                                setState(() => scrub = null);
                                schedule();
                              },
                            ),
                          ),
                          Text(
                            p.time(p.duration),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        button(
                          'Fullscreen',
                          (workspace ? theater : p.fullscreen)
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                          workspace
                              ? () => setState(() => theater = !theater)
                              : p.toggleFullscreen,
                        ),
                      ],
                    ),
                  ),
                if (p.error != null)
                  Center(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          Text(
                            p.error!,
                            style: const TextStyle(color: Colors.white),
                          ),
                          p.recoveryChoices(),
                        ],
                      ),
                    ),
                  ),
                if (next != null)
                  Align(
                    alignment: Alignment.bottomRight,
                    child: SingleChildScrollView(
                      child: NextEpisodeCountdown(
                        key: ValueKey(next.id),
                        episode: next,
                        artwork:
                            p.widget.seriesArtwork ?? p.widget.item?.artwork,
                        countdown: p.showAutoNext,
                        paused:
                            p.buffering ||
                            p.advancingEpisode ||
                            (!p.playing && !p.episodeCompleted),
                        onPlay: () => p.restartSeries
                            ? p.switchEpisode(next, fromBeginning: true)
                            : p.playNextEpisode(),
                        onCancel: p.cancelAutoNext,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    // Keep the video at the same element path across rotation, PiP and fullscreen.
    return Scaffold(
      backgroundColor: split ? context.skin.background : Colors.black,
      resizeToAvoidBottomInset: split ? false : null,
      body: SafeArea(
        top: split,
        bottom: split,
        left: split,
        right: split,
        child: LayoutBuilder(
          builder: (context, b) {
            final side =
                split &&
                b.maxWidth >= MobileLayout.expandedWidth &&
                b.maxWidth > b.maxHeight;
            final panel = side ? (b.maxWidth * .48).clamp(324.0, 650.0) : 0.0;
            final limit = (b.maxHeight * (side ? .73 : .44)).clamp(
              212.0,
              double.infinity,
            );
            final height = split
                ? ((b.maxWidth - panel) * 9 / 16).clamp(212.0, limit)
                : b.maxHeight;
            final info = side
                ? (b.maxHeight - height).clamp(0.0, b.maxHeight)
                : layout.text.scale(16) * 2.9 + 32;
            return Stack(
              children: [
                Positioned(
                  left: panel,
                  right: 0,
                  top: 0,
                  height: height,
                  child: ColoredBox(color: Colors.black, child: surface),
                ),
                if (browser != null)
                  Positioned(
                    left: 0,
                    top: side || !split ? 0 : height + info,
                    width: side ? panel : b.maxWidth,
                    bottom: split
                        ? layout.keyboard.bottom.clamp(
                            0.0,
                            side ? b.maxHeight * .6 : b.maxHeight * .18,
                          )
                        : 0,
                    child: Offstage(
                      offstage: !split,
                      child: TickerMode(enabled: split, child: browser!),
                    ),
                  ),
                if (split)
                  Positioned(
                    left: panel,
                    top: height,
                    right: 0,
                    height: info,
                    child: nowPlaying(item),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
