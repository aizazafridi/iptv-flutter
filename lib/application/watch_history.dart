import '../data/app_storage.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../domain/models.dart';
import '../domain/iptv_provider.dart';

class WatchEntry {
  final ContentItem item;
  final Episode? episode;
  final Duration position, duration;
  final DateTime updated;
  const WatchEntry(
    this.item,
    this.episode,
    this.position,
    this.duration,
    this.updated,
  );
  String get remainingLabel => duration <= Duration.zero
      ? 'Resume'
      : '${((duration - position).inSeconds / 60).ceil().clamp(0, 99999)} min left';
  String get id => '${item.type.name}:${item.id}:${episode?.id ?? ''}';
  Map<String, dynamic> toJson() => {
    'id': item.id,
    'name': item.name,
    'type': item.type.name,
    'artwork': item.artwork?.toString(),
    'extension': item.extension,
    'categoryId': item.categoryId,
    'position': position.inMilliseconds,
    'duration': duration.inMilliseconds,
    'updated': updated.toIso8601String(),
    if (episode != null)
      'episode': {
        'id': episode!.id,
        'title': episode!.title,
        'season': episode!.season,
        'number': episode!.number,
        'extension': episode!.extension,
      },
  };
  factory WatchEntry.fromJson(Map<String, dynamic> json) {
    final e = json['episode'] as Map<String, dynamic>?;
    return WatchEntry(
      ContentItem(
        id: json['id'],
        name: json['name'],
        type: ContentType.values.byName(json['type']),
        artwork: json['artwork'] == null ? null : Uri.tryParse(json['artwork']),
        extension: json['extension'],
        categoryId: json['categoryId'],
      ),
      e == null
          ? null
          : Episode(
              id: e['id'],
              title: e['title'],
              season: e['season'],
              number: e['number'],
              extension: e['extension'],
            ),
      Duration(milliseconds: json['position']),
      Duration(milliseconds: json['duration']),
      DateTime.parse(json['updated']),
    );
  }
}

/// No playback URLs or passwords are stored. History is isolated per account.
class WatchHistory extends ChangeNotifier {
  static final _providers = Expando<WatchHistory>();
  static String scopeFor(ProviderConfig config) =>
      config.profileId ??
      base64Url.encode(
        utf8.encode(
          jsonEncode([
            config.providerId,
            config.server.replaceFirst(RegExp(r'/+$'), ''),
            config.username,
          ]),
        ),
      );
  static void attach(
    IptvProvider provider,
    ProviderConfig config, {
    WatchHistory? history,
  }) {
    _providers[provider] = history ?? WatchHistory(scopeFor(config));
  }

  static WatchHistory forProvider(IptvProvider provider) =>
      _providers[provider] ??= WatchHistory('fixture-${provider.displayName}');
  final String scope;
  final FlutterSecureStorage storage;
  WatchHistory(this.scope, {this.storage = const AppStorage()});
  List<WatchEntry> _entries = [];
  List<WatchEntry> _resumeEntries = [];
  List<WatchEntry> _completed = [];
  Set<String> _hiddenEntries = {};
  String get _hiddenKey => 'continue_watching_hidden:$scope';
  Future<void> reload() async {
    await _loading;
    await _writes;
    _entries = [];
    _resumeEntries = [];
    _completed = [];
    _hiddenEntries = {};
    _revision++;
    _loading = null;
    await _load();
    notifyListeners();
  }

  Future<void>? _loading;
  Future<void> _writes = Future.value();
  List<WatchEntry> _decodeEntries(String saved) {
    final result = <WatchEntry>[];
    for (final row in jsonDecode(saved) as List) {
      try {
        result.add(WatchEntry.fromJson(row as Map<String, dynamic>));
      } catch (_) {
        // Keep valid progress when an older or damaged record cannot be read.
      }
    }
    return result;
  }

  Future<void> _load() => _loading ??= () async {
    try {
      final saved = await storage.read(key: 'watch_history:$scope');
      if (saved != null) {
        _entries = _decodeEntries(saved);
      }
    } catch (_) {
      /* History must never prevent playback. */
    }
    try {
      final saved = await storage.read(key: 'resume_positions:$scope');
      if (saved == null) {
        // Migrate existing positions before history can be cleared.
        _resumeEntries = List.of(_entries);
        await storage.write(
          key: 'resume_positions:$scope',
          value: jsonEncode(
            _resumeEntries.map((entry) => entry.toJson()).toList(),
          ),
        );
      } else {
        _resumeEntries = _decodeEntries(saved);
      }
    } catch (_) {
      _resumeEntries = List.of(_entries);
    }
    try {
      final hidden = await storage.read(key: _hiddenKey);
      if (hidden != null) {
        _hiddenEntries = (jsonDecode(hidden) as List)
            .whereType<String>()
            .toSet();
      }
      // Resume and Continue Watching share the same saved positions.
      final recovered =
          _resumeEntries
              .where((entry) => !_hiddenEntries.contains(entry.id))
              .toList()
            ..sort((a, b) => b.updated.compareTo(a.updated));
      _entries = recovered;
    } catch (_) {
      // If we cannot read removal preferences, stick to the stored list.
    }
    try {
      final saved = await storage.read(key: 'completed_episodes:$scope');
      if (saved != null) {
        _completed = _decodeEntries(saved);
      }
    } catch (_) {
      /* Older profiles have no completion records. */
    }
  }();
  Future<List<WatchEntry>> seriesProgress(ContentItem item) async {
    await _load();
    return [..._resumeEntries, ..._completed]
        .where(
          (entry) => entry.item.type == item.type && entry.item.id == item.id,
        )
        .toList();
  }

  Future<List<WatchEntry>> entries() async {
    await _load();
    return List.unmodifiable(_entries);
  }

  Future<WatchEntry?> latest(ContentItem item, {Episode? episode}) async {
    await _load();
    for (final entry in _resumeEntries) {
      if (entry.item.type == item.type &&
          entry.item.id == item.id &&
          (episode == null || entry.episode?.id == episode.id)) {
        return entry;
      }
    }
    return null;
  }

  Future<List<ContentItem>> items(ContentType type) async {
    final seen = <String>{};
    return [
      for (final entry in await entries())
        if (entry.item.type == type && seen.add(entry.item.id)) entry.item,
    ];
  }

  int _revision = 0;
  Future<void> _queue(Future<void> Function() operation) {
    final result = _writes.then((_) => operation());
    _writes = result.catchError((_) {});
    return result;
  }

  Future<void> clear({ContentType? type}) async {
    await _load();
    await _hideEntries({
      for (final entry in _entries.followedBy(_resumeEntries))
        if (type == null || entry.item.type == type) entry.id,
    });
  }

  Future<void> removeTitle(ContentItem item) async {
    await _load();
    await _hideEntries({
      for (final entry in [..._entries, ..._resumeEntries, ..._completed])
        if (entry.item.type == item.type && entry.item.id == item.id) entry.id,
    }, deleteProgress: true);
  }

  Future<void> _hideEntries(
    Set<String> ids, {
    bool deleteProgress = false,
  }) async {
    final resumeBefore = _resumeEntries;
    final completedBefore = _completed;
    final before = _entries;
    final hiddenBefore = _hiddenEntries;
    final revision = ++_revision;
    if (deleteProgress) {
      _resumeEntries = _resumeEntries
          .where((e) => !ids.contains(e.id))
          .toList();
      _completed = _completed.where((e) => !ids.contains(e.id)).toList();
      _hiddenEntries = _hiddenEntries.difference(ids);
    } else {
      _hiddenEntries = {..._hiddenEntries, ...ids};
    }
    _entries = _entries.where((entry) => !ids.contains(entry.id)).toList();
    final value = jsonEncode(_entries.map((entry) => entry.toJson()).toList());
    final hidden = jsonEncode(_hiddenEntries.toList());
    final resume = deleteProgress ? jsonEncode(_resumeEntries) : null;
    final completed = deleteProgress ? jsonEncode(_completed) : null;
    final write = _queue(() async {
      if (resume != null && completed != null) {
        await storage.write(key: 'completed_episodes:$scope', value: completed);
        await storage.write(key: 'resume_positions:$scope', value: resume);
      }
      await storage.write(key: _hiddenKey, value: hidden);
      await storage.write(key: 'watch_history:$scope', value: value);
    });
    notifyListeners();
    try {
      await write;
    } catch (_) {
      if (_revision == revision) {
        _entries = before;
        _resumeEntries = resumeBefore;
        _completed = completedBefore;
        _hiddenEntries = hiddenBefore;
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> save(WatchEntry entry) async {
    await _load();
    // Buffering, startup and shutdown can report zero/unknown values. These
    // must not remove a previously valid resume point or Continue Watching row.
    if (entry.position.inMilliseconds <= 0) {
      return;
    }
    if (entry.duration <= Duration.zero) {
      final previous = _resumeEntries
          .where((saved) => saved.id == entry.id)
          .firstOrNull;
      if (previous != null && previous.duration > Duration.zero) {
        entry = WatchEntry(
          entry.item,
          entry.episode,
          entry.position,
          previous.duration,
          entry.updated,
        );
      }
    }
    _revision++;
    _entries.removeWhere((saved) => saved.id == entry.id);
    _resumeEntries.removeWhere((saved) => saved.id == entry.id);
    _completed.removeWhere((saved) => saved.id == entry.id);
    String? hidden;
    if (entry.duration <= Duration.zero || entry.position < entry.duration) {
      if (_hiddenEntries.contains(entry.id)) {
        _hiddenEntries = {..._hiddenEntries}..remove(entry.id);
        hidden = jsonEncode(_hiddenEntries.toList());
      }
      _entries.insert(0, entry);
      _resumeEntries.insert(0, entry);
    } else if (entry.episode != null) {
      _completed.insert(0, entry);
      if (_completed.length > 500) _completed = _completed.take(500).toList();
    }
    final value = jsonEncode(_entries.map((entry) => entry.toJson()).toList());
    final resume = jsonEncode(
      _resumeEntries.map((entry) => entry.toJson()).toList(),
    );
    final completed = jsonEncode(
      _completed.map((entry) => entry.toJson()).toList(),
    );
    final write = _queue(
      () => Future.wait<void>([
        storage.write(key: 'watch_history:$scope', value: value),
        storage.write(key: 'resume_positions:$scope', value: resume),
        storage.write(key: 'completed_episodes:$scope', value: completed),
        if (hidden != null) storage.write(key: _hiddenKey, value: hidden),
      ]),
    );
    notifyListeners();
    try {
      await write;
    } catch (_) {
      /* Playback continues if storage is unavailable. */
    }
  }
}
