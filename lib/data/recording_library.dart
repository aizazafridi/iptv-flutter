import 'dart:convert';
import 'recording_vault.dart';
import '../domain/models.dart';
import 'video_recordings.dart';

enum RecordingSort {
  newest('Newest recorded'),
  oldest('Oldest recorded'),
  az('Title A–Z'),
  za('Title Z–A'),
  duration('Recording duration'),
  size('File size'),
  watched('Recently watched');

  const RecordingSort(this.label);
  final String label;
}

enum RecordingGroup {
  none('No grouping'),
  title('Movie or series title'),
  channel('Channel'),
  date('Recording date');

  const RecordingGroup(this.label);
  final String label;
}

String fileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1073741824) return '${(bytes / 1048576).toStringAsFixed(1)} MB';
  return '${(bytes / 1073741824).toStringAsFixed(1)} GB';
}

String recordingTime(int ms) {
  if (ms <= 0) return 'Unknown duration';
  final t = Duration(milliseconds: ms);
  return [
    if (t.inHours > 0) '${t.inHours}h',
    if (t.inMinutes > 0) '${t.inMinutes % 60}m',
    '${t.inSeconds % 60}s',
  ].join(' ');
}

extension RecordingLabels on VideoRecording {
  String? get episodeCode {
    if (item.type != ContentType.series) return null;
    final m = RegExp(
      r'\bS(?:eason)?\s*(\d+)\s*[-·:]?\s*E(?:pisode)?\s*(\d+)\b',
      caseSensitive: false,
    ).firstMatch(title);
    return m == null
        ? null
        : 'S${m[1]!.padLeft(2, '0')} E${m[2]!.padLeft(2, '0')}';
  }

  String get original => item.name.trim().isEmpty ? title : item.name;
  String get displayTitle =>
      item.type == ContentType.live && title.isNotEmpty ? title : original;
  String get dateKey => created.toLocal().toString().split(' ').first;
  String groupKey(RecordingGroup group) => switch (group) {
    RecordingGroup.channel =>
      item.type == ContentType.live ? original : 'Other recordings',
    RecordingGroup.date => dateKey,
    RecordingGroup.title =>
      item.type == ContentType.live ? displayTitle : original,
    _ => '',
  };
}

class RecordingState {
  final String? name;
  final int position, length, lastPlayed;
  final bool watched;
  const RecordingState({
    this.name,
    this.position = 0,
    this.length = 0,
    this.lastPlayed = 0,
    this.watched = false,
  });
  factory RecordingState.fromJson(Map data) => RecordingState(
    name: data['name'],
    position: data['position'] ?? 0,
    length: data['length'] ?? 0,
    lastPlayed: data['lastPlayed'] ?? 0,
    watched: data['watched'] == true,
  );
  Map<String, dynamic> toJson() => {
    'name': name,
    'position': position,
    'length': length,
    'lastPlayed': lastPlayed,
    'watched': watched,
  };
}

/// Optional per-profile sidecar. The capture index is never rewritten by playback.
class RecordingLibrary {
  static final _instances = Expando<RecordingLibrary>();
  static RecordingLibrary of(VideoRecordings store) =>
      _instances[store] ??= RecordingLibrary(store);
  final VideoRecordings store;
  RecordingLibrary(this.store);
  final _states = <String, RecordingState>{};
  RecordingState state(String id) => _states[id] ?? const RecordingState();
  ContentType? tab;
  RecordingSort sort = RecordingSort.newest;
  Future<void>? _loading;
  Future<void> _writes = Future.value();

  Future<void> load() => _loading ??= _read().catchError((Object error) {
    _loading = null;
    throw error;
  });
  Future<void> _read() async {
    await store.load();
    try {
      final file = await store.libraryFile();
      if (file == null) return;
      if (!await file.exists()) return;
      final data =
          jsonDecode(utf8.decode(await RecordingVault.readSmall(file))) as Map;
      tab = ContentType.values.where((t) => t.name == data['tab']).firstOrNull;
      sort =
          RecordingSort.values
              .where((s) => s.name == data['sort'])
              .firstOrNull ??
          RecordingSort.newest;
      final states = data['entries'] as Map;
      for (final row in store.entries) {
        if (states[row.id] is Map) {
          _states[row.id] = RecordingState.fromJson(states[row.id]);
        }
      }
    } catch (_) {
      // An unavailable preferences file must never hide the recording index.
    }
  }

  Future<void> save() {
    final next = _writes.then((_) async {
      final file = await store.libraryFile();
      if (file == null) return;
      await RecordingVault.saveSmall(
        file,
        utf8.encode(
          jsonEncode({'tab': tab?.name, 'sort': sort.name, 'entries': _states}),
        ),
      );
    });
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> rename(String id, String name) {
    _states[id] = RecordingState.fromJson({
      ...state(id).toJson(),
      'name': name.trim(),
    });
    return save();
  }

  Future<void> mark(String id, bool watched) {
    _states[id] = RecordingState.fromJson({
      ...state(id).toJson(),
      'watched': watched,
      'position': 0,
    });
    return save();
  }

  Future<void> progress(
    String id,
    Duration position,
    Duration length,
    bool completed,
  ) {
    final old = state(id);
    final ms = length.inMilliseconds > 0 ? length.inMilliseconds : old.length;
    final done = completed || (ms > 0 && position.inMilliseconds >= ms);
    _states[id] = RecordingState(
      name: old.name,
      position: done ? 0 : position.inMilliseconds,
      length: ms,
      lastPlayed: DateTime.now().millisecondsSinceEpoch,
      watched: done,
    );
    return save();
  }

  Future<void> forget(String id) {
    _states.remove(id);
    return save();
  }

  List<VideoRecording> ordered(Iterable<VideoRecording> source, String query) {
    final term = query.trim().toLowerCase();
    final rows = source
        .where(
          (r) =>
              !store.active.contains(r.id) &&
              (term.isEmpty ||
                  [r.original, r.title, r.episodeCode, state(r.id).name]
                      .whereType<String>()
                      .any((s) => s.toLowerCase().contains(term))),
        )
        .toList();
    String label(VideoRecording r) =>
        (state(r.id).name ?? r.displayTitle).toLowerCase();
    rows.sort((a, b) {
      final order = switch (sort) {
        RecordingSort.newest => b.created.compareTo(a.created),
        RecordingSort.oldest => a.created.compareTo(b.created),
        RecordingSort.az => label(a).compareTo(label(b)),
        RecordingSort.za => label(b).compareTo(label(a)),
        RecordingSort.duration => b.durationMs.compareTo(a.durationMs),
        RecordingSort.size => b.bytes.compareTo(a.bytes),
        RecordingSort.watched => state(
          b.id,
        ).lastPlayed.compareTo(state(a.id).lastPlayed),
      };
      if (order != 0) return order;
      final date = b.created.compareTo(a.created);
      return date != 0 ? date : a.id.compareTo(b.id);
    });
    return rows;
  }

  Map<String, int> numbers(Iterable<VideoRecording> source) {
    final ordered = source.toList()
      ..sort((a, b) => a.created.compareTo(b.created));
    final counts = <Object, int>{};
    return {
      for (final r in ordered)
        r.id: counts.update(
          (
            r.item.type,
            r.item.id,
            r.episodeCode ?? (r.item.type == ContentType.series ? r.title : ''),
          ),
          (n) => n + 1,
          ifAbsent: () => 1,
        ),
    };
  }
}
