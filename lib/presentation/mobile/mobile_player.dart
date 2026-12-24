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
  @override
  void initState() {
    super.initState();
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
    p.fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
  );
  void schedule() {
    hide?.cancel();
    hide = Timer(const Duration(seconds: 5), () {
      if (mounted && p.playing && scrub == null) {
        setState(() => visible = false);
      }
    });
  }

  @override
  void dispose() {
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
    final provider = p.widget.provider;
    if (provider == null) return;
    hide?.cancel();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: Text(guide ? 'TV Guide' : 'Channels')),
          body: SafeArea(
            child: MobileLive(
              provider: provider,
              guide: guide,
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
    final live = p.source.isLive;
    final end = p.duration.inMilliseconds.toDouble();
    final next = p.showingUpNext ? p.upNextEpisode : null;
    final recorder = p.videoRecorder;
    final show = visible && next == null && !p.vodDrawerOpen;
    Widget button(String label, IconData icon, VoidCallback action) =>
        IconButton(
          tooltip: label,
          color: Colors.white,
          icon: Icon(icon),
          onPressed: () {
            schedule();
            action();
          },
        );
    void jump(int sign) =>
        p.seek(p.position + Duration(seconds: sign * p.seekSeconds));
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, b) => Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: p.fullscreen ? b.maxWidth / b.maxHeight : 16 / 9,
                child: p.videoSurface,
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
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
                            child: Text(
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
                              () => p.zapChannel(-1),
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
                              () => p.zapChannel(1),
                            ),
                        ],
                      ),
                    ),
                  if (show)
                    // Bound the slider's height so it cannot expand over the transport controls.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 56,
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
                                            p.position.inMilliseconds
                                                .toDouble())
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
                            p.fullscreen
                                ? Icons.fullscreen_exit
                                : Icons.fullscreen,
                            p.toggleFullscreen,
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
      ),
    );
  }
}
