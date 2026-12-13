import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'sync_config.dart';

String syncId() => List.generate(
  16,
  (_) => Random.secure().nextInt(256),
).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
String canonical(Object? value) {
  Object? sort(Object? v) => v is Map
      ? {for (final k in v.keys.cast<String>().toList()..sort()) k: sort(v[k])}
      : v is List
      ? v.map(sort).toList()
      : v;
  return jsonEncode(sort(value));
}

/// Per-field registers plus explicit tombstones. Each immutable Drive batch
/// retains losing versions, so a conflict is never erased from cloud history.
class SyncRecord {
  final Object? value;
  final int revision;
  final String device;
  final String actionAt;
  final String createdAt;
  const SyncRecord(
    this.value,
    this.revision,
    this.device,
    this.actionAt, [
    String? created,
  ]) : createdAt = created ?? actionAt;
  Map<String, dynamic> toJson() => {
    'value': value,
    'revision': revision,
    'device': device,
    'actionAt': actionAt,
    'createdAt': createdAt,
    'deletedAt': value == null ? actionAt : null,
  };
  factory SyncRecord.fromJson(dynamic data) {
    if (data is! Map ||
        data['revision'] is! int ||
        data['revision'] < 1 ||
        data['revision'] > 9007199254740991 ||
        data['device'] is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(data['device']) ||
        (data['createdAt'] != null &&
            (data['createdAt'] is! String ||
                DateTime.tryParse(data['createdAt']) == null)) ||
        data['actionAt'] is! String ||
        DateTime.tryParse(data['actionAt']) == null) {
      throw const SyncException(
        'Invalid cloud change metadata. Nothing was restored.',
      );
    }
    return SyncRecord(
      data['value'],
      data['revision'],
      data['device'],
      data['actionAt'],
      data['createdAt'],
    );
  }
  bool newerThan(SyncRecord other, {bool playback = false}) {
    final time = DateTime.parse(
      actionAt,
    ).compareTo(DateTime.parse(other.actionAt));
    // A total order is required even for three-way merges with a deletion.
    if (playback && time != 0) return time > 0;
    if (revision != other.revision) return revision > other.revision;
    if ((value == null) != (other.value == null)) return value == null;
    if (time != 0) return time > 0;
    return device.compareTo(other.device) > 0;
  }
}

class SyncDocument {
  final Map<String, SyncRecord> records;
  late int _clock = records.values.fold(0, (a, b) => max(a, b.revision));
  SyncDocument([Map<String, SyncRecord>? records]) : records = records ?? {};
  SyncDocument.copy(SyncDocument source) : records = Map.of(source.records) {
    _clock = source.revision;
  }
  int get revision => _clock;
  int merge(SyncDocument other) {
    _clock = max(_clock, other.revision);
    var conflicts = 0;
    for (final entry in other.records.entries) {
      final old = records[entry.key];
      if (old != null &&
          old.device == entry.value.device &&
          old.revision == entry.value.revision &&
          canonical(old.toJson()) != canonical(entry.value.toJson())) {
        throw const SyncException(
          'Conflicting copies of one cloud operation were found. Nothing was overwritten.',
        );
      }
      if (old != null &&
          old.device != entry.value.device &&
          old.revision == entry.value.revision &&
          canonical(old.value) != canonical(entry.value.value)) {
        conflicts++;
      }
      final path = jsonDecode(entry.key) as List;
      final playback =
          (path.first as String).startsWith('watch_history:') ||
          (path.first as String).startsWith('resume_positions:') ||
          (path.first as String).startsWith('completed_episodes:');
      if (old == null || entry.value.newerThan(old, playback: playback)) {
        records[entry.key] = entry.value;
      }
    }
    if (records.length > 50000) {
      throw const SyncException(
        'Cloud history exceeds the supported record limit.',
      );
    }
    return conflicts;
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': 2,
    'minimumSchemaVersion': 2,
    'application': 'Streamora',
    'clock': revision,
    'records': records.map((k, v) => MapEntry(k, v.toJson())),
  };
  factory SyncDocument.fromJson(dynamic data) {
    if (data is! Map ||
        ![1, 2].contains(data['schemaVersion']) ||
        (data['minimumSchemaVersion'] ?? 1) > 2 ||
        data['application'] != 'Streamora') {
      throw const SyncException(
        'Unsupported cloud schema. Update Streamora before syncing.',
      );
    }
    final rows = data['records'];
    if (rows is! Map || rows.length > 50000) {
      throw const SyncException(
        'Cloud data exceeds the supported record limit.',
      );
    }
    final result = <String, SyncRecord>{};
    for (final entry in rows.entries) {
      if (entry.key is! String || (entry.key as String).length > 8192) {
        throw const FormatException();
      }
      final path = jsonDecode(entry.key);
      if (path is! List ||
          path.isEmpty ||
          path.length > 16 ||
          path.any((v) => v is! String)) {
        throw const FormatException();
      }
      result[entry.key] = SyncRecord.fromJson(entry.value);
    }
    final document = SyncDocument(result);
    final clock = data['clock'];
    if (clock != null) {
      if (clock is! int ||
          clock < document.revision ||
          clock > 9007199254740991) {
        throw const SyncException('Invalid cloud revision clock.');
      }
      document._clock = clock;
    }
    return document;
  }
  SyncDocument capture(
    Map<String, Object?> before,
    Map<String, Object?> after,
    String device, {
    bool usePlaybackTimestamp = true,
  }) {
    final changes = <String, SyncRecord>{};
    final next = revision + 1;
    final now = DateTime.now().toUtc().toIso8601String();
    for (final key in {...before.keys, ...after.keys}) {
      if (canonical(before[key]) == canonical(after[key])) continue;
      var action = now;
      final value = after[key];
      if (usePlaybackTimestamp &&
          value is Map &&
          value['v'] is Map &&
          value['v']['updated'] is String) {
        action = DateTime.parse(
          value['v']['updated'],
        ).toUtc().toIso8601String();
      }
      changes[key] = SyncRecord(
        value,
        next,
        device,
        action,
        records[key]?.createdAt,
      );
    }
    final delta = SyncDocument(changes);
    merge(delta);
    return delta;
  }
}

/// A reversible projection of the existing local JSON. Lists merge by existing
/// item identity; the ordering register cannot discard independent additions.
abstract final class SyncProjection {
  static String identity(Object? value) {
    if (value is Map) {
      final id =
          value['id'] ??
          value['stationuuid'] ??
          value['videoId'] ??
          value['event'];
      if (id != null) {
        return canonical([
          value['type'],
          id,
          (value['episode'] as Map?)?['id'],
        ]);
      }
    }
    return sha256.convert(utf8.encode(canonical(value))).toString();
  }

  static Map<String, Object?> flatten(Map<String, Object?> data) {
    final output = <String, Object?>{};
    void visit(List<String> path, Object? value) {
      final key = jsonEncode(path);
      // A playback action, content reference or provider configuration is atomic.
      final atomic =
          value is Map &&
          (value.containsKey('position') ||
              value.containsKey('providerId') ||
              value.containsKey('streamUrl') ||
              value.containsKey('videoId') ||
              value.containsKey('snippet') ||
              (value.containsKey('type') && value.containsKey('id')));
      if (value is Map && !atomic) {
        output[key] = {'k': 'map'};
        for (final e in value.entries) {
          visit([...path, e.key as String], e.value);
        }
      } else if (value is List) {
        final ids = value.map(identity).toList();
        if (ids.toSet().length != ids.length) {
          throw const SyncException(
            'Duplicate local item identities prevent a safe backup.',
          );
        }
        output[key] = {'k': 'list', 'order': ids};
        for (var i = 0; i < value.length; i++) {
          visit([...path, ids[i]], value[i]);
        }
      } else {
        output[key] = {'k': 'value', 'v': value};
      }
    }

    for (final e in data.entries) {
      visit([e.key], e.value);
    }
    return output;
  }

  static Map<String, Object?> expand(SyncDocument document) {
    final nodes = <String, Map>{};
    final children = <String, Set<String>>{};
    for (final entry in document.records.entries) {
      if (entry.value.value == null) continue;
      final path = (jsonDecode(entry.key) as List).cast<String>();
      final value = entry.value.value;
      if (value is! Map || !['map', 'list', 'value'].contains(value['k'])) {
        throw const FormatException();
      }
      nodes[entry.key] = value;
      final parent = jsonEncode(path.sublist(0, path.length - 1));
      (children[parent] ??= {}).add(path.last);
    }
    Object? build(List<String> path) {
      final key = jsonEncode(path);
      final node = nodes[key]!;
      final names = children[key] ?? <String>{};
      switch (node['k']) {
        case 'value':
          return node['v'];
        case 'map':
          return {
            for (final name in names) name: build([...path, name]),
          };
        case 'list':
          final order = (node['order'] as List).cast<String>();
          if (order.toSet().length != order.length) {
            throw const FormatException();
          }
          final all = [
            ...order.where(names.contains),
            ...(names.difference(order.toSet()).toList()..sort()),
          ];
          return all.map((name) => build([...path, name])).toList();
        default:
          throw const FormatException();
      }
    }

    return {
      for (final name in children['[]'] ?? <String>{}) name: build([name]),
    };
  }
}
