import 'dart:collection';
import '../domain/models.dart';

/// Bound work and memory even if the demuxer buffers ahead or playback pauses.
class CaptionTimeline {
  final _services = <String, Queue<({int time, String text})>>{};
  final _shown = <String, ({int time, String text})>{};
  int _now = 0;
  Iterable<SubtitleOption> get tracks sync* {
    for (final id in _services.keys) {
      final name = id.substring(3);
      final analog = name.startsWith('CC');
      final page = name.startsWith('Teletext');
      yield SubtitleOption(
        id,
        analog
            ? '$name (608)'
            : page
            ? name
            : '$name (708)',
        codec: analog
            ? 'eia_608'
            : page
            ? 'teletext_text'
            : 'cea_708',
      );
    }
  }

  bool add(String service, int ms, String text) {
    final id = 'ts:$service';
    final added = !_services.containsKey(id);
    if (added && (text.trim().isEmpty || _services.length >= 16)) return false;
    final queue = _services.putIfAbsent(id, Queue.new);
    if (queue.length >= 1024) queue.removeFirst();
    queue.add((time: ms, text: text));
    _advance(id, queue);
    return added;
  }

  void _advance(String id, Queue<({int time, String text})> queue) {
    while (queue.isNotEmpty && queue.first.time <= _now) {
      _shown[id] = queue.removeFirst();
    }
  }

  void advance(Duration position) {
    _now = position.inMilliseconds;
    _services.forEach(_advance);
  }

  String text(String id) {
    final cue = _shown[id];
    return cue == null || cue.time > _now || _now - cue.time > 10000
        ? ''
        : cue.text;
  }
}
