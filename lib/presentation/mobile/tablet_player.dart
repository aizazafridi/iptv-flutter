part of '../player_screen.dart';

/// The tablet route only owns layout and selection. PlayerScreen continues
/// to own the stream, recovery, access visits and recording lifecycle.
class TabletPlayerBinding {
  final _key = GlobalKey<_PlayerScreenState>();
  final fullscreen = ValueNotifier(false);
  final ValueChanged<bool> browse;
  final VoidCallback back;
  final ValueChanged<ContentItem> changed;
  bool get recording => _key.currentState?.videoRecorder?.recording == true;
  TabletPlayerBinding({
    required this.browse,
    required this.back,
    required this.changed,
  });

  Widget attach(
    IptvProvider provider,
    ContentItem item,
    PlaybackSource source,
    PlaybackEngine Function()? engineFactory,
  ) => PlayerScreen(
    key: _key,
    tablet: this,
    source: source,
    liveTvMode: true,
    provider: provider,
    item: item,
    engineFactory: engineFactory,
    resolveChannel: provider.resolvePlayback,
    loadChannels: () => provider.getAllItems(ContentType.live),
    channelEpg: provider is EpgProvider
        ? (provider as EpgProvider).getEpg
        : null,
  );

  Future<bool> tune(ContentItem item) async {
    final state = _key.currentState;
    if (state == null || state.switchingChannel) return false;
    return state.switchLiveChannel(item);
  }

  void exit() => _key.currentState?.confirmLiveExit();
  void dispose() => fullscreen.dispose();
}

extension _TabletSurface on _MobilePlayerState {
  Widget tabletSurface(TabletPlayerBinding binding) {
    final current = p.liveChannel ?? p.widget.item!;
    if (reportedId != current.id) {
      reportedId = current.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && reportedId == current.id) binding.changed(current);
      });
    }
    final recorder = p.videoRecorder;
    final busy =
        p.starting || p.buffering || p.switchingChannel || p.reconnectingLive;
    Widget action(String label, IconData icon, VoidCallback? onTap) =>
        IconButton(
          tooltip: label,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          icon: Icon(icon),
          onPressed: onTap == null
              ? null
              : () {
                  schedule();
                  onTap();
                },
        );
    return ValueListenableBuilder(
      valueListenable: binding.fullscreen,
      builder: (context, full, _) => Material(
        color: context.skin.background,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: p.videoSurface,
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: toggleTabletControls,
                    onDoubleTap: () => binding.fullscreen.value = !full,
                    onVerticalDragUpdate: (details) {
                      final size = context.size;
                      if (size == null || size.isEmpty) return;
                      final left = details.localPosition.dx < size.width / 2;
                      adjust(
                        left,
                        (left ? brightness : volume) -
                            details.delta.dy / size.height * (left ? 1 : 100),
                      );
                    },
                  ),
                  if (p.error != null)
                    ColoredBox(
                      color: context.skin.surface,
                      child: Center(
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              Text(p.error!, textAlign: TextAlign.center),
                              p.recoveryChoices(),
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (busy)
                    Center(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: p.reconnectingLive
                              ? const Text('Reconnecting…')
                              : const CircularProgressIndicator(),
                        ),
                      ),
                    )
                  else if (visible || !p.playing)
                    Center(
                      child: Material(
                        color: context.skin.surface.withValues(alpha: .9),
                        shape: const CircleBorder(),
                        child: action(
                          p.playing ? 'Pause' : 'Play',
                          p.playing ? Icons.pause : Icons.play_arrow,
                          p.togglePlayback,
                        ),
                      ),
                    ),
                  if (full && visible)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Material(
                        color: context.skin.surface,
                        shape: const CircleBorder(),
                        child: action(
                          'Back to Watch TV',
                          Icons.arrow_back,
                          binding.back,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!full || visible || !p.playing)
              Material(
                color: context.skin.surface,
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            if (recorder != null)
                              IconButton(
                                tooltip: recorder.recording
                                    ? 'Stop recording'
                                    : 'Record',
                                icon: Icon(
                                  recorder.recording
                                      ? Icons.stop_circle
                                      : Icons.fiber_manual_record,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                                onPressed: recorder.busy
                                    ? null
                                    : p.toggleFileRecording,
                              ),
                            if (p.engine is AudioPlaybackEngine)
                              action(
                                'Multiview',
                                Icons.grid_view,
                                p.openingSplitScreen ? null : p.openSplitScreen,
                              ),
                            action(
                              'Closed captions',
                              Icons.closed_caption,
                              p.liveCaptionMenu,
                            ),
                            if (pip)
                              action(
                                'Picture in picture',
                                Icons.picture_in_picture,
                                enterPip,
                              ),
                            if (full) ...[
                              TabletListAction(
                                provider: p.widget.provider!,
                                channel: current,
                              ),
                              action(
                                'Previous channel',
                                Icons.skip_previous,
                                () => p.zapChannel(-1),
                              ),
                              action(
                                'Next channel',
                                Icons.skip_next,
                                () => p.zapChannel(1),
                              ),
                              action(
                                'TV Guide',
                                Icons.calendar_month,
                                () => binding.browse(true),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    action('More', Icons.more_vert, options),
                    action(
                      full ? 'Exit fullscreen' : 'Fullscreen',
                      full ? Icons.fullscreen_exit : Icons.fullscreen,
                      () => binding.fullscreen.value = !full,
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
