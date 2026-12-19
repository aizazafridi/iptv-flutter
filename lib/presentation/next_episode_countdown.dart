import 'stremora_theme.dart';
import '../data/artwork_repository.dart';
import 'shared_artwork_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../domain/models.dart';

const nextEpisodeCountdownDuration = Duration(seconds: 30);

/// An overlay on the existing video surface; never owns playback.
class NextEpisodeCountdown extends StatefulWidget {
  final Episode episode;
  final VoidCallback onPlay, onCancel;

  final Uri? artwork;
  final bool countdown, paused;
  final FocusNode? playFocus;
  const NextEpisodeCountdown({
    super.key,
    required this.episode,
    required this.onPlay,
    required this.onCancel,

    this.artwork,
    this.countdown = true,
    this.paused = false,
    this.playFocus,
  });
  @override
  State<NextEpisodeCountdown> createState() => _NextEpisodeCountdownState();
}

class _NextEpisodeCountdownState extends State<NextEpisodeCountdown>
    with SingleTickerProviderStateMixin {
  late final timer = AnimationController(
    vsync: this,
    duration: nextEpisodeCountdownDuration,
  );
  bool activated = false;
  void play() {
    if (activated || widget.paused) return;
    activated = true;
    timer.stop();
    widget.onPlay();
  }

  @override
  void initState() {
    super.initState();
    timer.addStatusListener((status) {
      if (status == AnimationStatus.completed) play();
    });
    updateTimer();
  }

  void updateTimer() {
    if (widget.countdown && !widget.paused && !activated) {
      if (!timer.isAnimating) timer.forward();
    } else {
      timer.stop();
    }
  }

  @override
  void didUpdateWidget(covariant NextEpisodeCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.countdown && !widget.countdown) timer.reset();
    updateTimer();
  }

  @override
  void dispose() {
    timer.dispose();
    defaultPlayFocus.dispose();
    cancelFocus.dispose();
    super.dispose();
  }

  final defaultPlayFocus = FocusNode(debugLabel: 'next episode');
  final cancelFocus = FocusNode(debugLabel: 'cancel next episode');

  @override
  Widget build(BuildContext context) {
    final image = widget.episode.artwork ?? widget.artwork;
    final placeholder = ColoredBox(
      color: context.skin.raised(0xff293443),
      child: Icon(Icons.live_tv, color: context.skin.mutedText),
    );
    final buttonStyle = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? context.skin.highlight(Colors.white)
            : context.skin.raised(0xff383838),
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? (context.skin.prefs.originalColors
                  ? Colors.black
                  : context.skin.onAccent)
            : context.skin.text,
      ),
    );

    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        switch (event.logicalKey) {
          case LogicalKeyboardKey.arrowUp:
            (widget.playFocus ?? defaultPlayFocus).requestFocus();
          case LogicalKeyboardKey.arrowDown:
            cancelFocus.requestFocus();
          case LogicalKeyboardKey.arrowLeft:
          case LogicalKeyboardKey.arrowRight:
            break;
          default:
            return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Container(
        width: 280,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.skin.panel(0xf51b212b),
          borderRadius: BorderRadius.circular(context.skin.radius(12)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(context.skin.radius(8)),
              child: AspectRatio(
                aspectRatio: 2.4,
                child: image == null
                    ? placeholder
                    : SharedArtworkImage(
                        kind: ArtworkKind.episode,
                        imageUrl: image.toString(),
                        fit: BoxFit.cover,
                        errorWidget: (_, _, _) => placeholder,
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Season ${widget.episode.season} · Episode ${widget.episode.number}',
              style: TextStyle(color: context.skin.secondaryText, fontSize: 12),
            ),
            Text(
              widget.episode.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.skin.text,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              focusNode: widget.playFocus ?? defaultPlayFocus,
              style: buttonStyle,
              onPressed: play,
              child: AnimatedBuilder(
                animation: timer,
                builder: (context, _) {
                  final seconds =
                      (nextEpisodeCountdownDuration.inSeconds *
                              (1 - timer.value))
                          .ceil();
                  return Text(
                    widget.countdown
                        ? 'Next Episode (${seconds}s)'
                        : 'Next Episode',
                  );
                },
              ),
            ),
            if (widget.countdown)
              AnimatedBuilder(
                animation: timer,
                builder: (context, _) => LinearProgressIndicator(
                  key: const ValueKey('up-next-panel-progress'),
                  value: timer.value,
                  minHeight: 3,
                  color: context.skin.highlight(Colors.white),
                  backgroundColor: context.skin.subtleBorder,
                ),
              ),
            const SizedBox(height: 6),
            TextButton(
              focusNode: cancelFocus,
              style: buttonStyle,
              onPressed: () {
                activated = true;
                timer.stop();
                widget.onCancel();
              },
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}
