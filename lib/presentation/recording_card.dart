import 'stremora_theme.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/recording_library.dart';
import '../data/recording_preview.dart';
import '../data/video_recordings.dart';
import '../domain/models.dart';
import 'widgets.dart';

String segmentLabel(VideoRecording row, RecordingState state, int number) {
  final custom = state.name;
  final segment = custom ?? 'Recording $number';
  return switch (row.item.type) {
    ContentType.live => row.original,
    ContentType.movies =>
      custom ??
          (row.title.isNotEmpty && row.title != row.original
              ? row.title
              : segment),
    ContentType.series => [
      if (row.episodeCode != null) row.episodeCode,
      segment,
    ].join(' · '),
  };
}

class RecordingCard extends StatefulWidget {
  final VideoRecording row;
  final RecordingState state;
  final int number;
  final Future<RecordingPreview> preview;
  final FocusNode focus;
  final VoidCallback play, menu, selected;
  final bool inRail;
  const RecordingCard({
    super.key,
    required this.row,
    required this.state,
    required this.number,
    required this.preview,
    required this.focus,
    required this.play,
    required this.menu,
    required this.selected,
    required this.inRail,
  });

  @override
  State<RecordingCard> createState() => _RecordingCardState();
}

class _RecordingCardState extends State<RecordingCard> {
  Timer? hold;
  void cancel() {
    hold?.cancel();
    hold = null;
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }

  KeyEventResult keys(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.f10) {
      if (event is KeyDownEvent) widget.menu();
      return KeyEventResult.handled;
    }
    if (![
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.numpadEnter,
    ].contains(key)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      cancel();
      hold = Timer(const Duration(milliseconds: 600), () {
        hold = null;
        if (mounted && widget.focus.hasFocus) widget.menu();
      });
    } else if (event is KeyUpEvent && hold != null) {
      cancel();
      widget.play();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final state = widget.state;
    final title = r.item.type == ContentType.live
        ? state.name ?? r.displayTitle
        : r.original;
    final date = MaterialLocalizations.of(
      context,
    ).formatMediumDate(r.created.toLocal());
    return Focus(
      canRequestFocus: false,
      onKeyEvent: keys,
      onFocusChange: (value) {
        if (value) {
          widget.selected();
        } else {
          cancel();
        }
      },
      child: GestureDetector(
        onLongPress: widget.menu,
        onSecondaryTap: widget.menu,
        child: FocusCard(
          focusNode: widget.focus,
          stableSize: true,
          revealOnFocus: !widget.inRail,
          onTap: widget.play,
          padding: EdgeInsets.zero,
          child: FutureBuilder<RecordingPreview>(
            future: widget.preview,
            builder: (context, snapshot) {
              final p = snapshot.data;
              final ms =
                  int.tryParse(p?.info['ms'] ?? '') ??
                  (state.length > 0 ? state.length : r.durationMs);
              final progress = state.watched
                  ? 1.0
                  : ms <= 0
                  ? 0.0
                  : (state.position / ms).clamp(0.0, 1.0);
              final placeholder = Center(
                child: Icon(
                  Icons.video_library_outlined,
                  size: 34,
                  color: context.skin.disabledText,
                ),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        context.skin.radius(12),
                      ),
                      child: ColoredBox(
                        color: context.skin.canvas(0xff101723),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (p?.image != null)
                              Image(
                                image: ResizeImage.resizeIfNeeded(
                                  480,
                                  null,
                                  p!.image!,
                                ),
                                fit: p.logo ? BoxFit.contain : BoxFit.cover,
                                errorBuilder: (_, _, _) => placeholder,
                              )
                            else
                              placeholder,
                            if (p?.missing == true)
                              Center(
                                child: ColoredBox(
                                  color: context.skin.base(
                                    Colors.black87,
                                    context.skin.controls,
                                  ),
                                  child: Padding(
                                    padding: EdgeInsets.all(5),
                                    child: Text(
                                      'File unavailable',
                                      style: TextStyle(
                                        color: context.skin.text,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (state.watched)
                              Positioned(
                                top: 7,
                                left: 7,
                                child: Icon(
                                  Icons.check_circle,
                                  color: context.skin.highlight(
                                    Colors.lightBlueAccent,
                                  ),
                                ),
                              ),
                            Positioned(
                              right: 7,
                              bottom: 8,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: context.skin.base(
                                    Colors.black87,
                                    context.skin.controls,
                                  ),
                                  borderRadius: BorderRadius.circular(
                                    context.skin.radius(5),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 3,
                                  ),
                                  child: Text(
                                    recordingTime(ms),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: context.skin.text,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (progress > 0)
                              Align(
                                alignment: Alignment.bottomCenter,
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 3,
                                  color: context.skin.accent,
                                  backgroundColor: context.skin.ink(
                                    Colors.white24,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: context.skin.text,
                            ),
                          ),
                          Text(
                            segmentLabel(r, state, widget.number),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: context.skin.tint(0xffcbb5ff),
                            ),
                          ),
                          Text(
                            date,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: context.skin.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class RecordingInformation extends StatelessWidget {
  final VideoRecording row;
  final RecordingState state;
  final String path;
  final Future<RecordingPreview> preview;
  const RecordingInformation({
    super.key,
    required this.row,
    required this.state,
    required this.path,
    required this.preview,
  });
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Recording Information'),
    content: SizedBox(
      width: 480,
      child: FutureBuilder<RecordingPreview>(
        future: preview,
        builder: (context, snapshot) {
          final info = snapshot.data?.info ?? const <String, String>{};
          final details = {
            'Recording name': state.name ?? row.title,
            if (state.name != null && row.title != row.original)
              'Original recording name': row.title,
            row.item.type == ContentType.live ? 'Channel' : 'Original title':
                row.original,
            'Content type': row.item.type.label,
            if (row.episodeCode != null) 'Episode': row.episodeCode!,
            'Recorded': row.created.toLocal().toString().split('.').first,
            'Duration': recordingTime(
              int.tryParse(info['ms'] ?? '') ??
                  (state.length > 0 ? state.length : row.durationMs),
            ),
            'File size': fileSize(row.bytes),
            for (final entry in info.entries)
              if (entry.key != 'ms') entry.key: entry.value,
            'File format': 'Matroska (MKV)',
            'Storage location': path,
            if (snapshot.data?.missing == true) 'Status': 'File unavailable',
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in details.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${e.key}  ',
                          style: TextStyle(
                            color: context.skin.tint(0xffcbb5ff),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TextSpan(text: e.value),
                      ],
                    ),
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
