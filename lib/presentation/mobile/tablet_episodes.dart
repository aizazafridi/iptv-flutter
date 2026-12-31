part of 'tablet_media_details.dart';

/// All state and playback decisions come from CinematicSeriesDetails.
class TabletSeason {
  final List<int> seasons;
  final int? selected;
  final List<Episode> episodes;
  final ValueChanged<int> select;
  final Map<String, WatchEntry> progress;
  final bool Function(WatchEntry?) completed, resumable;
  final void Function(Episode, bool) play;
  final ValueChanged<Episode> more;
  const TabletSeason({
    required this.seasons,
    required this.selected,
    required this.episodes,
    required this.select,
    required this.progress,
    required this.completed,
    required this.resumable,
    required this.play,
    required this.more,
  });
}

String tabletRuntime(String raw) {
  final value = raw.trim();
  if (RegExp(
    r'^[1-9]\d*\s*(?:min|mins|minutes|h(?:\s*\d+m)?)$',
    caseSensitive: false,
  ).hasMatch(value)) {
    return value;
  }
  if (!RegExp(r'^\d+:[0-5]\d(?::[0-5]\d)?$').hasMatch(value)) return '';
  final formatted = movieDisplayDuration(value);
  if (formatted == '0m') return '';
  return formatted.contains('h')
      ? formatted
      : formatted.replaceFirst('m', ' min');
}

String tabletEpisodeTitle(String series, Episode ep) {
  final original = ep.title.trim();
  final fallback = 'Episode ${ep.number}';
  if (original.isEmpty) return fallback;
  final number = RegExp('^0*${ep.number}[.)]\\s+');
  final bare = original.replaceFirst(number, '');
  final prefix = RegExp(
    r'^(?:(.*?)\s*[-–—:|]\s*)?(?:S(?:eason)?\s*0*(\d+)\s*[-. ]*E(?:pisode)?\s*0*(\d+)|0*(\d+)[xX]0*(\d+))\s*[-–—:|]\s*(.+)$',
    caseSensitive: false,
  ).firstMatch(bare);
  var title = bare;
  if (prefix != null &&
      (prefix[1] == null ||
          prefix[1]!.trim().toLowerCase() == series.trim().toLowerCase()) &&
      int.tryParse(prefix[2] ?? prefix[4]!) == ep.season &&
      int.tryParse(prefix[3] ?? prefix[5]!) == ep.number) {
    title = prefix[6]!.trim();
  }
  if (title.isEmpty || title.toLowerCase() == fallback.toLowerCase()) {
    return fallback;
  }
  return '${ep.number}. $title';
}

int tabletEpisodeColumns(double width, TextScaler scaler) {
  final limit = width < 600
      ? 1
      : width < 900
      ? 2
      : width < 1200
      ? 3
      : 4;
  final padding = width < 700 ? 16.0 : 28.0;
  final minWidth = math.max(268.0, scaler.scale(16) * 16);
  return ((width - padding * 2 + 18) / (minWidth + 18)).floor().clamp(1, limit);
}

class _SeasonSelector extends StatelessWidget {
  final TabletSeason season;
  final double pad;
  const _SeasonSelector({required this.season, required this.pad});
  String title(int n) => n == 0 ? 'Specials' : 'Season $n';
  @override
  Widget build(BuildContext context) {
    final count = season.episodes.length;
    final style = TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.bold,
      color: context.skin.text,
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: pad, vertical: 12),
      child: Wrap(
        spacing: 16,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (season.seasons.length == 1)
            Text(title(season.seasons.single), style: style)
          else
            DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: season.selected,
                itemHeight: null,
                borderRadius: BorderRadius.circular(context.skin.radius(12)),
                dropdownColor: context.skin.dialog,
                style: style,
                items: [
                  for (final s in season.seasons)
                    DropdownMenuItem(value: s, child: Text(title(s))),
                ],
                onChanged: (s) {
                  if (s != null) season.select(s);
                },
              ),
            ),
          Text(
            '$count ${count == 1 ? 'episode' : 'episodes'}',
            style: TextStyle(color: context.skin.secondaryText),
          ),
        ],
      ),
    );
  }
}

class _EpisodeGrid extends StatefulWidget {
  final TabletMediaDetailsPage page;
  final TabletSeason season;
  final Future<HeroArtwork> artwork;
  const _EpisodeGrid({
    required this.page,
    required this.season,
    required this.artwork,
  });
  @override
  State<_EpisodeGrid> createState() => _EpisodeGridState();
}

class _EpisodeGridState extends State<_EpisodeGrid> {
  TabletSeason get season => widget.season;
  TabletMediaDetailsPage get page => widget.page;
  int? columns;
  double stride = 0, offset = 0;
  int? lastSeason;

  // Keep the first visible episode in view when columns reflow. An absolute
  // pixel offset alone can move dozens of episodes in a long season.
  void anchor(
    BuildContext context,
    double nextOffset,
    int count,
    double nextStride,
  ) {
    final previous = columns;
    if (previous != null &&
        lastSeason == season.selected &&
        offset > 0 &&
        (previous != count || stride != nextStride)) {
      final index = (offset / stride).floor() * previous;
      final row = index ~/ count;
      final position = Scrollable.of(context).position;
      final target = position.pixels - nextOffset + row * nextStride;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !position.hasContentDimensions || columns != count) {
          return;
        }
        position.jumpTo(
          target.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
      });
    }
    lastSeason = season.selected;
    columns = count;
    stride = nextStride;
    offset = nextOffset;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: widget.artwork,
    builder: (context, snapshot) {
      final hasSynopsis = season.episodes.any((e) => e.synopsis.isNotEmpty);
      final path = snapshot.data?.paths.firstOrNull;
      final backdrop =
          page.info.backdrop ??
          (path == null ? null : Uri.https('image.tmdb.org', '/t/p/w780$path'));
      return SliverLayoutBuilder(
        builder: (context, b) {
          final scaler = MediaQuery.textScalerOf(context);
          final pad = MediaQuery.sizeOf(context).width < 700 ? 16.0 : 28.0;
          final n = tabletEpisodeColumns(b.crossAxisExtent + 2 * pad, scaler);
          final width = (b.crossAxisExtent - (n - 1) * 18) / n;
          final title = math.max(
            48.0,
            (scaler.scale(16) * 1.25).ceil() * 2 + 6.0,
          );
          final height =
              width * 9 / 16 +
              title +
              (hasSynopsis ? (scaler.scale(14) * 1.35).ceil() * 2 + 3 : 0);
          anchor(context, b.scrollOffset, n, height + 18);
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: n,
              crossAxisSpacing: 18,
              mainAxisSpacing: 18,
              mainAxisExtent: height,
            ),
            itemCount: season.episodes.length,
            itemBuilder: (_, i) {
              final ep = season.episodes[i];
              final entry = season.progress[ep.id];
              final watched = season.completed(entry);
              final partial = season.resumable(entry);
              return TabletEpisodeCard(
                key: ValueKey(ep.id),
                info: page.info,
                episode: ep,
                service: page.service,
                backdrop: backdrop,
                titleHeight: title,
                watched: watched,
                progress: partial ? entry : null,
                open: () => season.play(ep, watched),
                restart: () => season.play(ep, true),
                more: () => season.more(ep),
              );
            },
          );
        },
      );
    },
  );
}

class TabletEpisodeCard extends StatelessWidget {
  final MediaDetails info;
  final Episode episode;
  final Uri? backdrop;
  final TmdbArtworkService? service;
  final double titleHeight;
  final bool watched;
  final WatchEntry? progress;
  final VoidCallback open, restart, more;
  const TabletEpisodeCard({
    super.key,
    required this.info,
    required this.episode,
    required this.backdrop,
    required this.service,
    required this.titleHeight,
    required this.watched,
    required this.progress,
    required this.open,
    required this.restart,
    required this.more,
  });

  @override
  Widget build(BuildContext context) {
    final skin = context.skin;
    final title = tabletEpisodeTitle(watchingTitle(info.item), episode);
    final runtime = tabletRuntime(episode.duration);
    final saved = progress;
    final status = watched
        ? 'Watched'
        : saved == null
        ? 'Play'
        : 'Resume, ${saved.remainingLabel}';
    final badgeStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: skin.text,
    );
    final radius = BorderRadius.circular(skin.radius(12));
    Widget badge(Widget child) => DecoratedBox(
      decoration: BoxDecoration(
        color: skin.controls,
        borderRadius: BorderRadius.circular(skin.radius(7)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        child: child,
      ),
    );
    return Material(
      color: skin.background,
      child: InkWell(
        onTap: open,
        borderRadius: radius,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ExcludeSemantics(
                      child: EpisodeArtwork(
                        info: info,
                        episode: episode,
                        service: service,
                        backdrop: backdrop,
                        tablet: true,
                      ),
                    ),
                    Center(
                      child: Semantics(
                        button: true,
                        label: '$title, $status',
                        onTap: open,
                        child: CircleAvatar(
                          radius: 24,
                          backgroundColor: skin.controls.withValues(alpha: .78),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            color: skin.text,
                            size: 31,
                          ),
                        ),
                      ),
                    ),
                    if (watched)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: badge(
                          Icon(
                            Icons.check_circle,
                            color: skin.accent,
                            size: 20,
                          ),
                        ),
                      ),
                    if (saved != null)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: IconButton.filled(
                          tooltip: 'Start over',
                          onPressed: restart,
                          icon: const Icon(Icons.replay),
                          style: IconButton.styleFrom(
                            backgroundColor: skin.controls,
                            foregroundColor: skin.text,
                            minimumSize: const Size.square(48),
                          ),
                        ),
                      ),
                    if (runtime.isNotEmpty || saved != null)
                      Positioned(
                        left: 8,
                        right: 8,
                        bottom: 9,
                        child: Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: saved == null
                                    ? null
                                    : badge(
                                        Text(
                                          saved.remainingLabel,
                                          style: badgeStyle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                              ),
                            ),
                            if (runtime.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              badge(Text(runtime, style: badgeStyle)),
                            ],
                          ],
                        ),
                      ),
                    if (saved != null && saved.duration > Duration.zero)
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: LinearProgressIndicator(
                          minHeight: 4,
                          value:
                              saved.position.inMicroseconds /
                              saved.duration.inMicroseconds,
                          color: skin.progress,
                          backgroundColor: skin.divider,
                          semanticsLabel: saved.remainingLabel,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: titleHeight,
              child: Row(
                children: [
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.25,
                          color: skin.text,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: more,
                    tooltip: 'Episode information',
                    icon: const Icon(Icons.info_outline),
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      foregroundColor: skin.secondaryText,
                    ),
                  ),
                ],
              ),
            ),
            if (episode.synopsis.isNotEmpty)
              Expanded(
                child: Text(
                  episode.synopsis,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: skin.secondaryText,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
